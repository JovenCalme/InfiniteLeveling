-- InfiniteLeveling / 主入口:初始化,事件,命令.

local addonName, IL = ...

-- 加载耗时记录(诊断用):/il loadtime
IL.loadT0 = (GetTime and GetTime()) or 0
IL.loadMark = {}
local function MarkLoad(tag)
    if GetTime then IL.loadMark[tag] = GetTime() - IL.loadT0 end
end

local f = CreateFrame("Frame", "IL_EventFrame")

-- ============================================================
-- 事件注册(v4.6.3 加固)
--   以前是一长串直接 f:RegisterEvent(...):只要客户端把注册锁住
--   (最典型是角色还在战斗状态时加载/重载插件),第一行就抛
--   "ADDON_ACTION_FORBIDDEN ... Frame:RegisterEvent()",主 chunk 当场中断,
--   后面的事件处理/命令/初始化全都不执行 —— 插件等于没加载,还刷 12 条报错.
--   现在:① 战斗中先不碰,每 0.5 秒重试等脱战;
--        ② 每个事件 pcall + IsEventRegistered 复核,单个失败不影响其它;
--        ③ 重试成功但错过了 ADDON_LOADED/PLAYER_LOGIN 时,手动补一次初始化.
-- ============================================================
IL.regFailed = IL.regFailed or {}   -- [事件名] = true:本客户端禁用,不再尝试
-- 本客户端明确禁用的事件:默认不注册,避免 ADDON_ACTION_FORBIDDEN 刷屏.
-- 战斗日志私服通常禁用(防自动化/防 DPS 统计),计时改用"进入战斗"起计;
-- 想要精确到"造成伤害才计时"可以 /il combatlog 手动试一次.
IL.skipEvents = { ["COMBAT_LOG_EVENT_UNFILTERED"] = true }
-- 团队标记走"系统默认骷髅"(用户要求):用安全模板按钮执行 /tm 8,
-- 不直接调 SetRaidTarget(本客户端那是保护函数,插件代码里调会报 ADDON_ACTION_FORBIDDEN).
-- 原生成功就不画头顶贴图;万一客户端仍拒绝,自动退回自绘(同一个系统骷髅图标).
IL.noNativeMark = true      -- 默认只用自绘头顶骷髅:安全按钮会污染 UIParent,引发弹窗

local EVENTS = {
    "ADDON_LOADED",
    "PLAYER_LOGIN",
    "PLAYER_ENTERING_WORLD",
    "PLAYER_XP_UPDATE",
    "PLAYER_LEVEL_UP",
    "CHAT_MSG_COMBAT_XP_GAIN",
    "PLAYER_REGEN_DISABLED",       -- 进入战斗(只记状态,还没有伤害就不计时)
    "PLAYER_REGEN_ENABLED",        -- 离开战斗:没打死怪的那段时间直接作废
    "PLAYER_LOGOUT",               -- 退出前收尾
    "COMBAT_LOG_EVENT_UNFILTERED", -- 只有"造成伤害"才开始计本只怪的用时
    "UI_SCALE_CHANGED",            -- 分辨率/UI缩放变化:重排面板
    "BAG_UPDATE_DELAYED",          -- 背包变动:自动销毁名单上的垃圾
    "PLAYER_TARGET_CHANGED",       -- 目标变了:顺手记住怪物类型(统计用)
    "NAME_PLATE_UNIT_ADDED",       -- 姓名板出现:寻怪采集立刻记一只(客户端不支持就自动跳过)
    "ZONE_CHANGED_NEW_AREA",       -- 换地图:更新寻怪页的地图标题
    "PLAYER_MONEY",                -- 金币变化(v4.48):记拾取/卖货收益
}
-- 技能变化/金币来源信号:事件名在极老客户端可能没有,缺了只是不刷新,不影响注册
local OPTIONAL_EVENTS = {
    "SKILL_LINES_CHANGED", "PLAYER_SKILL_CHANGED", "CHAT_MSG_SKILL",
    "LOOT_OPENED", "CHAT_MSG_LOOT", "MERCHANT_SHOW", "MERCHANT_CLOSED",
}

local HandleEvent          -- 前向声明(定义在下面)
local DoRegister           -- 前向声明(重试函数要用)
local RegisterRest         -- 前向声明(注册除 ADDON_LOADED 之外的其余事件)
local gotAddonLoaded = false
local gotPlayerLogin = false
local retryCount = 0
local registerWarned = false
local restDone = false

-- 本服的 InCombatLockdown 可能返回 1 / "1" / secret:
--   以前写 v == true,返回 1 时判成"不在战斗",于是战斗里批量 RegisterEvent
--   -> ADDON_ACTION_FORBIDDEN("只对暴雪的UI开放"). 读不到一律按战斗中处理,
--   代价只是把注册延后到脱战,比弹窗禁插件划算得多.
local function InCombat()
    if type(InCombatLockdown) ~= "function" then return false end
    local ok, v = pcall(InCombatLockdown)
    if not ok then return true end
    if IL.IsSecret and IL.IsSecret(v) then return true end
    local t = type(v)
    if t == "boolean" then return v end
    if t == "number" then return v ~= 0 end
    if t == "string" then return v == "1" or string.lower(v) == "true" end
    return false
end

IL.InCombat = InCombat

-- 等待脱战不消耗注册失败次数，任意时刻只挂一个重试定时器。
local retryPending = false
local function ScheduleRegisterRetry(failed)
    if retryPending or not (C_Timer and C_Timer.After) then return end
    if failed then
        retryCount = retryCount + 1
        if retryCount > 3 then
            if not registerWarned then
                registerWarned = true
                print("|cffd15e58[纯打怪升级]|r 事件注册失败，请脱战后 /reload")
            end
            return
        end
    end
    retryPending = true
    C_Timer.After(1, function()
        retryPending = false
        DoRegister()
    end)
end

local function Reg(e)
    if IL.skipEvents and IL.skipEvents[e] then return false end
    local ok, registered = pcall(function()
        if not f.IsEventRegistered or not f:IsEventRegistered(e) then f:RegisterEvent(e) end
        return not f.IsEventRegistered or f:IsEventRegistered(e)
    end)
    if ok and registered then
        IL.regFailed[e] = nil
        return true
    end
    IL.regFailed[e] = true
    return false
end

local required = {
    PLAYER_XP_UPDATE=true, PLAYER_LEVEL_UP=true,
    PLAYER_REGEN_DISABLED=true, PLAYER_REGEN_ENABLED=true,
    PLAYER_ENTERING_WORLD=true, ZONE_CHANGED_NEW_AREA=true,
}

RegisterRest = function()
    if restDone then return end
    if InCombat() then ScheduleRegisterRetry(); return end
    local complete = true
    for _, e in ipairs(EVENTS) do
        if e ~= "ADDON_LOADED" and e ~= "PLAYER_LOGIN" and not (IL.skipEvents and IL.skipEvents[e]) then
            if required[e] then
                if not Reg(e) then complete = false end
            elseif not IL.regFailed[e] then
                Reg(e)
            end
        end
    end
    for _, e in ipairs(OPTIONAL_EVENTS) do
        if not IL.regFailed[e] then Reg(e) end
    end
    restDone = complete
    if not complete then ScheduleRegisterRetry(true) end
end

DoRegister = function()
    if gotPlayerLogin then
        -- 已经登录完:直接补齐其余事件(幂等)
        RegisterRest()
        return
    end
    if InCombat() then ScheduleRegisterRetry(); return end
    if gotAddonLoaded then
        -- 加载完了但还没登录:只补 PLAYER_LOGIN,其余等登录后再注册
        Reg("PLAYER_LOGIN")
        return
    end

    -- 加载阶段只碰这一个事件,失败最多 1 条,绝不中断主 chunk
    if not Reg("ADDON_LOADED") then
        ScheduleRegisterRetry(true)
        return
    end

    -- 兜底:ADDON_LOADED 可能已经错过(延迟重试场景),1 秒后手动补一次
    if C_Timer and C_Timer.After then
        C_Timer.After(1.0, function()
            if gotAddonLoaded then return end
            HandleEvent("ADDON_LOADED", addonName)
            if not gotPlayerLogin and IsLoggedIn and IsLoggedIn() then HandleEvent("PLAYER_LOGIN") end
        end)
    end
end

local lastXP, lastXPMax, lastRest, lastLevel = nil, nil, nil, nil
local pendingLevelUp = nil

-- ============================================================
-- 伤害事件:只有你(或宠物)真的打到怪,才开始计这一只的用时.
-- 只在"造成伤害"时开始,击杀时由 XP 事件结算;没打死就脱战 -> 直接丢弃,
-- 因此挂机/被偷袭/拉怪跑路都不会让"打怪用时"虚高.
-- ============================================================
local DAMAGE_EVENTS = {
    SWING_DAMAGE = true, RANGE_DAMAGE = true, SPELL_DAMAGE = true,
    SPELL_PERIODIC_DAMAGE = true, DAMAGE_SHIELD = true, DAMAGE_SPLIT = true,
    SPELL_BUILDING_DAMAGE = true,
}

local function OnCombatLog(...)
    local ts, sub, hideCaster, sGUID, sName, sFlags, sRaidFlags,
          dGUID, dName, dFlags
    if CombatLogGetCurrentEventInfo then
        ts, sub, hideCaster, sGUID, sName, sFlags, sRaidFlags,
            dGUID, dName, dFlags = CombatLogGetCurrentEventInfo()
    else
        ts, sub, hideCaster, sGUID, sName, sFlags, sRaidFlags,
            dGUID, dName, dFlags = ...
    end

    if IL.IsSecret(sub) or IL.IsSecret(sGUID) or IL.IsSecret(sName)
        or IL.IsSecret(dGUID) or IL.IsSecret(dName) then return end
    -- 击杀统计(v4.6):PARTY_KILL = 自己(或宠物/队友)打死了一只怪.
    -- 放在最前面,不依赖计时模块是否加载.
    if sub == "PARTY_KILL" then
        -- 只累计自己或宠物确认击杀;队友的 PARTY_KILL 不算本插件战绩.
        local pGUID = IL.PublicValue(UnitGUID, "player")
        local petGUID = IL.PublicValue(UnitGUID, "pet")
        local mine = (pGUID and sGUID == pGUID) or (petGUID and sGUID == petGUID)
        if not mine and not pGUID and sName then
            local myName = IL.PublicValue(UnitName, "player")
            local petName = IL.PublicValue(UnitName, "pet")
            mine = (myName and sName == myName) or (petName and sName == petName)
        end
        if mine and IL.Efficiency then IL.Efficiency.ObserveDeath(dGUID, dName) end
        if mine and IL.Stats and IL.Stats.OnKill then IL.Stats.OnKill(dGUID, dName) end
        return
    end

    if not sub or not DAMAGE_EVENTS[sub] then return end
    if not IL.Leveling then return end
    if not sGUID or not dGUID then return end

    local pGUID = IL.PublicValue(UnitGUID, "player")
    local petGUID = IL.PublicValue(UnitGUID, "pet")

    if not pGUID then
        -- 极老的客户端没有 UnitGUID:退回用名字比对,保证计时逻辑照样能用
        local myName = IL.PublicValue(UnitName, "player")
        local petName = IL.PublicValue(UnitName, "pet")
        if sName ~= myName and (not petName or sName ~= petName) then return end
        if dName == myName then return end
        IL.Leveling.OnDamage(nil, dName)
        return
    end

    if sGUID ~= pGUID and (not petGUID or sGUID ~= petGUID) then return end
    if dGUID == pGUID or (petGUID and dGUID == petGUID) then return end

    -- 只对敌对目标计时(没有 flags 的客户端就默认放行)
    if dFlags and COMBATLOG_OBJECT_REACTION_HOSTILE and bit and bit.band then
        if bit.band(dFlags, COMBATLOG_OBJECT_REACTION_HOSTILE) == 0 then return end
    end
    IL.Leveling.OnDamage(dGUID, dName)
end

local DEFAULTS = {
    mode = "learn",        -- learn | manual | estimate
    manualXP = 0,
    faction = nil,         -- 首次进入游戏时按角色阵营自动检测
    routeMode = "optimal", -- optimal=默认最优路线(1-60 链路) / manual=手动选定
    navFollow = true,      -- 跟随路线自动导航(默认开):不用点[自动导航],换段自动挂上
    routeKey = nil,        -- 手动选中的路线键,如 "Horde:3"
    mobLevel = nil,
    isElite = false,
    hudShow = true,        -- 常驻信息框默认开启
    hudZoom = 1.0,         -- 常驻框整体缩放系数(唯一真值:窗口尺寸与内容同比缩放)
    hudW = 258,            -- 由 hudZoom 推导(存档兼容保留)
    hudH = 404,            -- 由 hudZoom 推导(存档兼容保留)
    hudPalette = "nv",
    hudOpacity = 1,
    hudFontScale = 1.0,    -- 兼容保留:现在等同整体缩放(/il hudfont)
    hudTextScale = 1.0,    -- 常驻框"文字字号"系数(0.8-1.6):只放大字,色块自动加高,不出框
    uiFontScale = 1.0,     -- 后台面板"字号"系数(0.9-1.5):整块等比放大,色卡永不出框
    uiScaleAuto = true,    -- 面板/常驻框按屏幕分辨率自动缩放(默认开)
    noNativeMark = true,   -- true=只画头顶贴图(默认);false=试系统标记(安全按钮,可能触发客户端弹窗)
    autoSkull = true,      -- 附近敌对怪自动标记骷髅(默认开)
    skullRange = 30,       -- 自动标记范围(码)
    skullLevelFilter = true, -- 自动标记只看适合当前等级的怪(你 -4 到 +3 级)
    skullSkinOnly = false,   -- 自动标记只标"你能剥皮"的怪(联动剥皮技能)
    skullRouteOnly = false,  -- 自动标记只标当前路线的目标怪(按名字匹配)
    restAlert = true,      -- 帐篷冷却就绪且无精力充沛/强化休息时,弹框提醒休息(默认开)
    dragonAlert = true,    -- 没有龙头 BUFF(屠龙者的咆哮 22888)时提醒回主城,每轮最多 3 次(默认开)
    killAlert = true,      -- 每杀一只怪在屏幕中央弹透明进度框(默认开)
    killAlertSecs = 2,     -- 击杀进度框显示秒数后自动隐藏(默认2秒)
    killCount = 0,         -- 本级已杀怪数(升级清零,用于击杀进度 1/N)
    killAlertPos = nil,    -- 击杀进度框位置 {rel,x,y}
    targetShow = true,     -- 当前目标独立窗口默认显示
    targetPos = nil,       -- 目标窗口位置 {rel,x,y}
    targetScale = 1.0,     -- 目标窗口整体大小(0.6-2.5)
    targetFontScale = 1.0, -- 目标窗口文字大小(0.6-2.5)
    arrowScale = 1.0,      -- RXP 导航箭头大小(0.5-2.5)
    arrowFontScale = 1.0,  -- 导航箭头文字大小(0.6-2.5)
    autoMapFocus = true,   -- 打开M大地图自动切到当前刷怪点所在地图并醒目标记(默认开)
    autoJunk = false,      -- 自动销毁背包垃圾(默认关,安全第一:名单为空时不动作)
    scanOn = true,         -- 寻怪采集:自动记录遇到的怪(ID/名字/等级/坐标),默认开
}

-- 从 4.52.13 的 TOC 路线到 4.61.0 的同图、同等级段。
-- 每项为 {新版段号, 原目标怪集合是否相同(1/0), 每个旧步骤对应的新版步骤号...}。
-- 36–40 级旧营地只对应沿用原目标怪的 36–38 级段。0 表示旧步骤的地图和怪名
-- 在新版中无法唯一对应，坐标留在旧设置归档，避免导航串到另一只怪。
local ROUTE_V4_TO_V5 = {
    HordeDurotar = {
        {1,1,1,2,3,4}, {2,0,0}, {3,1,1}, {4,0,0}, {5,0,0},
        {6,1,1}, {7,0,0}, {8,1,1}, {9,1,1}, {10,1,3},
        {11,1,1}, {12,1,1}, {14,1,1}, {15,0,1}, {16,1,1},
        {17,1,1}, {18,0,0},
    },
    HordeMulgore = {
        {1,1,1,2,3,4}, {2,1,1,0,0}, {3,1,1}, {4,0,0}, {5,0,0},
        {6,1,1}, {7,0,0}, {8,1,1}, {9,1,1}, {10,1,3},
        {11,1,1}, {12,1,1}, {14,1,1}, {15,0,1}, {16,1,1},
        {17,1,1}, {18,0,0},
    },
    HordeTirisfal = {
        {1,1,1,2,3,4}, {2,1,1,2,3}, {3,1,1,0,0}, {4,1,1}, {5,1,1,2},
        {6,1,1}, {7,1,1}, {8,1,1,2,3},
    },
    AllianceElwynn = {
        {1,1,1,2,3,4}, {2,1,1,2}, {3,1,1}, {4,1,2}, {5,1,0},
        {6,1,3}, {7,1,1}, {8,1,1}, {10,1,1}, {11,0,1},
        {12,1,1}, {13,1,1}, {14,0,0},
    },
    AllianceLoch = {
        {1,1,1,2,3,4}, {2,1}, {3,1,1}, {4,1,2}, {5,1,0},
        {6,1,3}, {7,1,1}, {8,1,1}, {10,1,1}, {11,0,1},
        {12,1,1}, {13,1,1}, {14,0,0},
    },
    AllianceTeldrassil = {
        {1,1,1,2,3,4}, {2,1,1,0,0}, {3,1,1}, {4,1,2}, {5,1,0},
        {6,1,3}, {7,1,1}, {8,1,1}, {10,1,1}, {11,0,1},
        {12,1,1}, {13,1,1}, {14,0,0},
    },
    Shared = {
        {1,1,1,2}, {2,1,1,2,3}, {3,1,1,2,3}, {4,1,1,2,3}, {5,1,1,2,3},
        {6,1,1,2,3}, {7,1,0,0,3}, {8,1,1,2,3}, {9,1,0,2,0},
    },
}

local ALLIANCE_ROUTE_V3 = { AllianceElwynn = true, AllianceLoch = true, AllianceTeldrassil = true }
local ROUTE_EDIT_FIELDS = { "campLv", "customPoints", "mobPick", "mobPickMap", "mobPickID" }

local function IsPositiveInteger(value)
    return type(value) == "number" and value > 0 and value < math.huge and value % 1 == 0
end

local function ValidRouteEdit(field, value)
    if field == "mobPick" then return type(value) == "string" and value ~= "" end
    if field == "mobPickMap" or field == "mobPickID" then return IsPositiveInteger(value) end
    if type(value) ~= "table" then return false end
    if field == "campLv" then
        return IsPositiveInteger(value.lo) and IsPositiveInteger(value.hi) and value.lo <= value.hi
            and IsPositiveInteger(value.n)
    end
    local x, y = value.x, value.y
    return IsPositiveInteger(value.mapID) and type(x) == "number" and x >= 0 and x <= 100
        and type(y) == "number" and y >= 0 and y <= 100
        and (value.name == nil or type(value.name) == "string")
        and (value.mapName == nil or type(value.mapName) == "string")
end

local function MigrateRouteKey(version, field, key)
    if type(key) ~= "string" then return nil end
    local line, index, step
    if field == "customPoints" then
        line, index, step = key:match("^([%w_]+):([1-9]%d*)%-([1-9]%d*)$")
    else
        line, index = key:match("^([%w_]+):([1-9]%d*)$")
    end
    if not line then return nil end
    if line == "manual" or version == 5 then return key end
    local route = ROUTE_V4_TO_V5[line]
    if version < 3 or not route then return nil end
    if version < 4 and ALLIANCE_ROUTE_V3[line] then return nil end

    local target = route[tonumber(index)]
    if not target then return nil end
    local migratedKey = line .. ":" .. target[1]
    if field == "customPoints" then
        local newStep = target[2 + tonumber(step)]
        if newStep and newStep > 0 then return migratedKey .. "-" .. newStep end
        return nil
    end
    if field == "campLv" and target[2] == 0 then return nil end
    return migratedKey
end

local function MigrateRouteEdits(db)
    local version = tonumber(db.routeSegVer) or 0
    if version < 0 or version == math.huge or version % 1 ~= 0 then version = 0 end
    if version > 5 then return end

    local function Archive(field, key, value)
        local backups = db.routeEditsBeforeMerge
        if type(backups) ~= "table" then backups = {}; db.routeEditsBeforeMerge = backups end
        local backup = backups[version]
        if type(backup) ~= "table" then backup = {}; backups[version] = backup end
        if key ~= nil then
            if type(backup[field]) ~= "table" then backup[field] = {} end
            if backup[field][key] == nil then backup[field][key] = value end
        elseif backup[field] == nil then
            backup[field] = value
        end
    end

    -- 重建键表，避免旧段和新版相邻段的键相同而相互覆盖。
    for _, field in ipairs(ROUTE_EDIT_FIELDS) do
        local edits = db[field]
        if type(edits) == "table" then
            local migrated = {}
            local changed = version < 5
            for key, value in pairs(edits) do
                local newKey = ValidRouteEdit(field, value) and MigrateRouteKey(version, field, key)
                if newKey then
                    migrated[newKey] = value
                else
                    Archive(field, key, value)
                    changed = true
                end
            end
            if changed then db[field] = next(migrated) and migrated or nil end
        elseif edits ~= nil then
            Archive(field, nil, edits)
            db[field] = nil
        end
    end
    if db.routeKey ~= nil then
        local newKey = MigrateRouteKey(version, "routeKey", db.routeKey)
        if newKey == nil then Archive("routeKey", nil, db.routeKey) end
        db.routeKey = newKey
    end
    if db.routeMode == "manual" and not db.routeKey then db.routeMode = "optimal" end
    db.routeSegVer = 5
end

local function InitDB()
    if type(ILDB) ~= "table" then ILDB = {} end
    -- 老存档迁移:以前只存宽高,现在统一用 hudZoom(等比缩放唯一真值)
    if ILDB.hudZoom == nil and tonumber(ILDB.hudW) then
        local z = tonumber(ILDB.hudW) / 258
        if z < 0.5 then z = 0.5 end
        if z > 3.2 then z = 3.2 end
        ILDB.hudZoom = z
    end
    IL.UpdateClassPalette()
    if not IL.Palettes[ILDB.hudPalette] then ILDB.hudPalette = DEFAULTS.hudPalette end
    for k, v in pairs(DEFAULTS) do
        if ILDB[k] == nil then ILDB[k] = v end
    end
    IL.DB = ILDB
    -- v4.23.0:老存档的 routeMode="auto"(按等级重新挑段)会绕过 5 天计划,
    -- 屏幕端/导航/大地图就可能各显示一段;现在统一按种族自动选 5 天路线
    if ILDB.routeMode == "auto" then
        ILDB.routeMode = "optimal"
        ILDB.routeKey = nil
    end
    -- v4.45.0:移除「屏幕中央透明路线图」(体验差已下架).该功能开启时会强制关掉
    -- 固定路线跟随 navFollow,删掉模块后要把跟随恢复,否则箭头不再自动引导.
    -- 同时清掉旧存档里的两个残留键,避免面板/测试误读.
    if ILDB.liveRoute ~= nil or ILDB.liveRoutePoints ~= nil then
        if ILDB.liveRoute == true then ILDB.navFollow = true end
        ILDB.liveRoute = nil
        ILDB.liveRoutePoints = nil
    end
    -- v4.9.7:老版本把 noNativeMark 的默认值写成过 true(留在存档里),
    -- 这里强制迁移一次,让老用户也切到"系统骷髅";之后手动切换的选择照样保留.
    -- v4.26.1:安全按钮(SecureActionButtonTemplate)会让 UIParent 沾上 taint,
    --   客户端弹"InfiniteLeveling 已被禁用,因为该功能只对暴雪的UI开放".
    --   默认改回自绘头顶骷髅(同一张系统骷髅图标);想用真团队标记的玩家
    --   自己 /il nativemark 打开.
    if ILDB.nativeMarkVer ~= 3 then
        ILDB.noNativeMark = true
        ILDB.nativeMarkVer = 3
    end
    MigrateRouteEdits(ILDB)
    -- v4.9.7 起默认用系统骷髅:存档里没有这个字段就是 false(开启原生)
    IL.noNativeMark = (ILDB.noNativeMark == true)
    -- 登录时读一次等级落进缓存(之后升级靠 PLAYER_LEVEL_UP 更新)
    if IL.PlayerLevel then pcall(IL.PlayerLevel) end
end

-- ===== 分辨率自适应:按屏幕尺寸算出全局 UI 缩放系数 =====
-- 以 1080p 为基准(系数1.0),屏幕越小系数越小,越大越大,clamp 在 0.7-1.6.
-- 主面板/常驻框/路线窗口整体套用该系数,保证不同分辨率下都完整可见且比例一致.
local function AutoUIScale()
    local screenH = (UIParent and UIParent.GetHeight and UIParent:GetHeight()) or 768
    local screenW = (UIParent and UIParent.GetWidth and UIParent:GetWidth()) or 1366
    if not screenH or screenH <= 0 then screenH = 768 end
    if not screenW or screenW <= 0 then screenW = 1366 end
    local s = math.min(screenH / 1080, screenW / 1920)
    -- 接口号较老客户端可用 GetScreenHeight 兜底
    if GetScreenHeight and GetScreenWidth and screenH == 768 then
        local rh, rw = GetScreenHeight(), GetScreenWidth()
        if rh and rw and rh > 0 and rw > 0 then
            s = math.min(rh / 1080, rw / 1920)
        end
    end
    if s < 0.7 then s = 0.7 end
    if s > 1.6 then s = 1.6 end
    return s
end

function IL.GetUIScale()
    if IL.DB and IL.DB.uiScaleAuto == false and tonumber(IL.DB.uiScale) then
        return IL.DB.uiScale
    end
    return AutoUIScale()
end

local function ApplyUIScale()
    local s = IL.GetUIScale()
    if IL.UI and IL.UI.ApplyScale then IL.UI.ApplyScale(s) end
    if IL.HUD and IL.HUD.ApplyScale then IL.HUD.ApplyScale(s) end
    if IL.UI and IL.UI.ApplyRoutePickerScale then IL.UI.ApplyRoutePickerScale(s) end
    if IL.TargetFrame and IL.TargetFrame.ApplyScale then IL.TargetFrame.ApplyScale(s) end
    if IL.Nav and IL.Nav.ApplyArrowScale then IL.Nav.ApplyArrowScale() end
end
IL.ApplyUIScale = ApplyUIScale

local function ReadXPState()
    if not IL.APINum then return nil end
    -- 等级走 IL.PlayerLevel()(UnitLevel 被标 secret 时退回缓存/存档),
    -- 否则读不到等级会整段 return nil,经验学习/击杀结算/荣誉记录全停
    local level = (IL.PlayerLevel and IL.PlayerLevel()) or IL.APINum(UnitLevel, "player")
    local curXP = IL.APINum(UnitXP, "player")
    local maxXP = IL.APINum(UnitXPMax, "player")
    if not (level and curXP and maxXP) then return nil end
    return level, curXP, maxXP, IL.APINum(GetXPExhaustion) or 0
end

local function FinalizeLevelUp(newLevel)
    IL._levelTransition = true
    if IL.Leveling then IL.Leveling.OnLevelUp(newLevel) end
    if IL.KillAlert then IL.KillAlert.OnLevelUp() end
    IL._levelTransition = false
    if IL.Efficiency then
        IL.Efficiency.OnLevelUp(newLevel)
    elseif IL.Nav and IL.Nav.SetFocusStep and IL.UI and IL.UI.CurrentSeg then
        local seg = IL.UI.CurrentSeg()
        if seg then IL.Nav.SetFocusStep(seg, 1, IL.DB.faction) end
    end
end

-- 只有战斗计时上下文存在才把 XP 增量视为击杀,任务/探索经验不进入打怪统计.
local function RecordXPKill(dXP, dRest, forLevel)
    local base = IL.Core.XPDeltaToBase(dXP, dRest)
    if not base then return false end

    -- 只要吃到经验就算(不再限定"必须有战斗计时"):任务/探索经验也会弹击杀框.
    -- timing 只用来决定"要不要结算用时/击杀统计",不影响弹框.
    local timing = (IL.Leveling and IL.Leveling.IsTiming and IL.Leveling.IsTiming()) and true or false
    local secs, guid, name
    if timing then
        secs, guid, name = IL.Leveling.OnKill()
        IL.Core.RecordSample(base, secs, forLevel)
        if IL.Efficiency then IL.Efficiency.ObserveKill(guid, name, base, secs, forLevel, dXP) end
    end
    if IL.IsSecret(guid) then guid=nil end
    if IL.IsSecret(name) then name=nil end
    if (not guid or not name) and IL.PublicValue(UnitExists,"target") then
        guid=guid or IL.PublicValue(UnitGUID,"target")
        name=name or IL.PublicValue(UnitName,"target")
    end
    if IL.KillAlert then
        -- 弹框出错绝不能中断经验更新(否则 lastXP 不前进,后续击杀全丢)
        local okKA, errKA = pcall(function()
            if IL.KillAlert.OnXP then
                IL.KillAlert.OnXP(dXP, timing, base, secs)
            else
                IL.KillAlert.OnKill(base, secs)
            end
        end)
        if not okKA and not IL._kaWarned then
            IL._kaWarned = true
            print("|cffd15e58[纯打怪升级]|r 击杀弹窗出错：" .. tostring(errKA))
        end
    end
    IL.lastKillInfo = { dXP = dXP, base = base, timing = timing,
                        secs = secs, name = name,
                        alertOn = (IL.DB and IL.DB.killAlert ~= false),
                        shown = (IL.KillAlert and IL.KillAlert.IsShown and IL.KillAlert.IsShown()) or false }

    -- 击杀统计/荣耀记录只在"有战斗计时"时算,避免任务经验污染击杀数据
    if timing then
        if IL.Core.AddKillStat then IL.Core.AddKillStat(dXP, base, forLevel, secs) end
        if IL.Records then IL.Records.OnKill(base, dXP, secs, name, forLevel) end
        -- 默认客户端禁用 CLEU:在吃经验的击杀确认点补记自建统计;开启时由 PARTY_KILL 负责.
        if IL.Stats and IL.Stats.OnKill and IL.skipEvents
            and IL.skipEvents["COMBAT_LOG_EVENT_UNFILTERED"] then
            IL.Stats.OnKill(guid, name)
        end
    end
    return true
end

-- 用 XP 增量学习怪物经验;跨级增量按 旧级剩余+新级当前 计算.
local function OnXPUpdate()
    local level, curXP, maxXP, curRest = ReadXPState()
    if not level then
        lastXP, lastXPMax, lastRest, lastLevel = nil, nil, nil, nil
        return
    end

    local p = pendingLevelUp
    local oldXP, oldMax, oldRest, oldLevel = lastXP, lastXPMax, lastRest, lastLevel
    if p and p.newLevel == level then
        oldXP, oldMax, oldRest, oldLevel = p.oldXP, p.oldMax, p.oldRest, p.oldLevel
    end

    local dXP = nil
    if oldXP and oldLevel == level and curXP > oldXP then
        dXP = curXP - oldXP
    elseif oldXP and oldMax and oldLevel == level - 1 then
        dXP = (oldMax - oldXP) + curXP
    end
    local crossed = oldLevel and oldLevel ~= level
    if crossed then IL._levelTransition = true end
    if dXP and dXP > 0 then
        local dRest = (oldRest or curRest) - curRest
        if dRest < 0 then dRest = 0 end
        IL.lastXPInfo = { level = level, curXP = curXP, maxXP = maxXP,
                          dXP = dXP, dRest = dRest,
                          at = (GetTime and GetTime()) or 0 }
        RecordXPKill(dXP, dRest, crossed and oldLevel or nil)
    end
    if crossed and not p then
        -- XP 先到而 LEVEL_UP 未到时,防止界面刷新永久锁住上一级记录.
        C_Timer.After(0.5, function()
            if IL._levelTransition then IL._levelTransition = false end
        end)
    end

    lastXP, lastXPMax, lastRest, lastLevel = curXP, maxXP, curRest, level
    if p and p.newLevel == level then
        pendingLevelUp = nil
        FinalizeLevelUp(level)
    end
    if IL.UI and IL.UI.IsShown and IL.UI.IsShown() then IL.UI.Refresh() end
    if IL.HUD and IL.HUD.Refresh then IL.HUD.Refresh() end
end

local modInited = false

-- 模块初始化(全局只做一次)
--   ADDON_LOADED / PLAYER_LOGIN / 延迟补初始化 都可能走到这里,
--   必须幂等:重复执行会重复创建 ticker/frame,越积越多.
-- 单模块初始化失败不应中断后续,也不该让错误累积到被客户端禁用插件
local function SafeCall(name, fn)
    if type(fn) ~= "function" then return end
    local ok, err = pcall(fn)
    if not ok then
        print(string.format("|cffd15e58[纯打怪升级]|r %s 初始化失败：%s",
            name, tostring(err)))
    end
end

-- 延后一批初始化:登录瞬间只做最轻的事,把画面先让出来.
--   (内置字体 9MB 不是插件加载时读的,而是第一次建 HUD、第一次
--    套字体时才同步读盘 —— 所以 HUD 一建就卡住,这就是"进游戏后半天才出来"的原因)
-- 副本状态集中在世界切换事件处理。未知结果沿用上次状态，避免加载时误恢复。
local function InsideInstance()
    local function read(fn)
        if type(fn) ~= "function" then return end
        local ok,flag,kind=pcall(fn)
        if not ok then return end
        if not IL.IsSecret(kind) and type(kind)=="string" and kind~="" then
            return kind~="none"
        end
        if fn==IsInInstance and not IL.IsSecret(flag) then
            if flag==true or flag==1 or flag=="1" then return true end
            if flag==false or flag==0 or flag=="0" then return false end
        end
    end
    local inside=read(IsInInstance)
    if inside==nil then inside=read(GetInstanceInfo) end
    return inside
end

local awakeTasks, pausedAt, reopenPanel = {}, nil, false
local function PauseInstance()
    IL.instancePaused=true
    pausedAt=time()
    IL.DB.outdoorLevel=IL.DB.outdoorLevel or lastLevel or IL.PlayerLevel()
    pendingLevelUp,IL._levelTransition=nil,false
    lastLevel,lastXP,lastXPMax,lastRest=nil,nil,nil,nil
    reopenPanel=IL.UI and IL.UI.IsShown and IL.UI.IsShown()
    for _,key in ipairs({"IL_MainFrame","IL_RoutePicker","IL_ShareFrame","IL_ShotFrame"}) do
        local window=_G[key]
        if window then window:Hide() end
    end
    for _,key in ipairs({"HUD","TargetFrame","Leveling","Efficiency","Nav","WorldMap",
        "AutoMark","Deleter","Scan","KillAlert","RestAlert"}) do
        local module=IL[key]
        SafeCall(key,module and module.PauseForInstance)
    end
    if IL.Pace then IL.Pace.Reset() end
end

local function ResumeInstance()
    IL.instancePaused=false
    local st=IL.KillStat
    if pausedAt and st and st.start then st.start=st.start+math.max(0,time()-pausedAt) end
    pausedAt=nil
    local level=IL.PlayerLevel()
    local previous=IL.DB.outdoorLevel
    SafeCall("野外计时",function() IL.Leveling.ResumeAfterInstance(level,previous) end)
    IL.DB.outdoorLevel=nil
    lastLevel,lastXP,lastXPMax,lastRest=ReadXPState()
    SafeCall("金币基准",IL.Stats and IL.Stats.RebaseMoney)
    SafeCall("怪物缓存",IL.Core.ClearMobCache)
    SafeCall("采集专业",IL.Skin and IL.Skin.Invalidate)
    for i=1,#awakeTasks do awakeTasks[i]() end
    awakeTasks={}
    SafeCall("推荐",function() IL.Efficiency.Refresh(level,"route") end)
    if IL.Nav and IL.Nav.ResumeAfterInstance then
        SafeCall("导航",function()
            local seg=level and IL.Core.GetActiveRoute(level,IL.DB.faction,IL.DB)
            IL.Nav.ResumeAfterInstance(seg,IL.DB.faction)
        end)
    end
    SafeCall("地图",IL.WorldMap and IL.WorldMap.ResumeAfterInstance)
    SafeCall("目标窗口",IL.TargetFrame and IL.TargetFrame.Apply)
    if IL.DB.hudShow~=false then SafeCall("升级追踪",IL.HUD and IL.HUD.Show) end
    if reopenPanel then SafeCall("主面板",IL.UI and IL.UI.Show) end
    reopenPanel=false
end

local function SyncInstance()
    local inside=InsideInstance()
    if inside and not IL.instancePaused then
        PauseInstance()
    elseif inside==false and (IL.instancePaused or IL.DB.outdoorLevel) then
        if InCombat() then IL.instancePaused=true;return end
        ResumeInstance()
    end
end

local function Later(delay, tag, fn)
    local function run()
        if IL.instancePaused then awakeTasks[#awakeTasks+1]=run;return end
        SafeCall(tag, fn)
        MarkLoad(tag)
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(delay, run)
    else
        run()
    end
end

local function InitModulesOnce()
    if modInited then return end
    modInited = true
    MarkLoad("login")
    IL._levelTransition = false
    InitDB()

    -- ---- 加载完整性自检 ----
    -- 客户端里某个 .lua 加载出错时,那个文件的代码就不存在了,表现往往是
    -- "面板打不开 / 某页空白",但玩家看不到原因。这里把缺失的模块直接红字点出来。
    do
        -- 每个模块抽查一个"必然存在"的函数:文件头都会先建空表,
        -- 所以只看 type(IL.X)=="table" 抓不到"表建了、函数没来得及建"(文件中途报错)
        local want = {
            { "Core",        "GetPlayerState", "Core.lua" },
            { "Leveling",    "OnLogin",        "Leveling.lua" },
            { "Nav",         "Init",           "Nav.lua" },
            { "WorldMap",    "Init",           "WorldMap.lua" },
            { "Stats",       "Init",           "Stats.lua" },
            { "Deleter",     "Init",           "Deleter.lua" },
            { "MobTip",      "Init",           "MobTip.lua" },
            { "Records",     "OnLogin",        "Records.lua" },
            { "TargetFrame", "Apply",          "TargetFrame.lua" },
            { "Scan",        "Init",           "Scanner.lua" },
            { "UI",          "Toggle",         "UI.lua" },
            { "HUD",         "Show",           "HUD.lua" },
        }
        local miss = {}
        for _, w in ipairs(want) do
            local m = IL[w[1]]
            if type(m) ~= "table" or type(m[w[2]]) ~= "function" then
                miss[#miss + 1] = w[3]
            end
        end
        if #miss > 0 then
            print("|cffd15e58[纯打怪升级]|r 模块未加载：" .. table.concat(miss, " / "))
        end
    end

    -- ---- 第 0 批(立刻):只做必须的,几十毫秒内完成 ----
    SafeCall("身份识别", function() IL.Core.SyncIdentity() end)
    SyncInstance()
    if not IL.instancePaused then SafeCall("Leveling", IL.Leveling and IL.Leveling.OnLogin) end
    -- 升级后等级变了:可打怪列表的颜色/排序都要重算
    if IL.Core and IL.Core.ClearMobCache then pcall(IL.Core.ClearMobCache) end
    if not IL.instancePaused then
        lastLevel, lastXP, lastXPMax, lastRest = ReadXPState()
    end
    Later(0, "KillAlert", IL.KillAlert and IL.KillAlert.Apply)

    -- ---- 第 0 批(立刻):字体预热 ----
    --   Media\zh.ttf 有 2MB,首次 SetFont 会同步读盘,谁先用到谁卡一下.
    --   这里在登录阶段就把它读进内存(屏幕外的隐藏文字),HUD/面板建的时候就不用再等.
    do
        local ok = pcall(function()
            local warm = UIParent:CreateFontString(nil, "BACKGROUND", "GameFontNormal")
            IL.SetFont(warm, 12)
            warm:SetText("预热")
            warm:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -4000, 0)
            if C_Timer and C_Timer.After then
                C_Timer.After(3, function() pcall(function() warm:Hide() end) end)
            end
        end)
        if not ok then print("[纯打怪升级] 字体预热失败") end
    end

    -- ---- 第 1 批(0.2s):HUD + 面板缩放 ----
    Later(0.20, "HUD", function()
        if IL.DB.hudShow ~= false then
            SafeCall("HUD", IL.HUD and IL.HUD.Show)
        end
        SafeCall("UI缩放", ApplyUIScale)
        -- 跟随路线的心跳(常驻框隐藏也生效):按种族自动选段 + 自动导航,不用手点
        SafeCall("导航跟随", IL.Nav and IL.Nav.Init)
        SafeCall("动态推荐", IL.Efficiency and IL.Efficiency.Tick)
    end)

    -- ---- 第 2 批(0.9s):交互类(提示/标记/目标窗/记录/剥皮) ----
    Later(0.90, "交互模块", function()
        SafeCall("Records", IL.Records and IL.Records.OnLogin)
        SafeCall("TargetFrame", IL.TargetFrame and IL.TargetFrame.Apply)
        SafeCall("MobTip", IL.MobTip and IL.MobTip.Init)
        SafeCall("采集专业", IL.Skin and IL.Skin.Init)
        SafeCall("自动标记", IL.AutoMark and IL.AutoMark.Init)
    end)

    -- ---- 第 3 批(1.8s):后台类(地图/统计/销毁/休息提醒/怪级学习) ----
    Later(1.80, "后台模块", function()
        SafeCall("WorldMap", IL.WorldMap and IL.WorldMap.Init)
        SafeCall("击杀统计", IL.Stats and IL.Stats.Init)
        SafeCall("自动销毁", IL.Deleter and IL.Deleter.Init)
        SafeCall("RestAlert", IL.RestAlert and IL.RestAlert.Init)
        SafeCall("BuffAlert", IL.BuffAlert and IL.BuffAlert.Init)
        SafeCall("MobLevels", IL.MobLevels and IL.MobLevels.Init)
        SafeCall("寻怪采集", IL.Scan and IL.Scan.Init)
    end)

    print("|cff8fbad1[纯打怪升级]|r 已加载 · /il 面板 · /il help 帮助")
end

HandleEvent = function(event, ...)
    local arg1 = ...
    if modInited and (event=="PLAYER_ENTERING_WORLD" or event=="ZONE_CHANGED_NEW_AREA"
        or event=="PLAYER_REGEN_ENABLED") then
        SyncInstance()
    end
    if IL.instancePaused and event~="PLAYER_LOGIN" and event~="ADDON_LOADED" and event~="PLAYER_LOGOUT" then
        -- 只同步等级，不结算副本经验。出本时重新读取经验基准。
        if event=="PLAYER_LEVEL_UP" and not IL.IsSecret(arg1) then IL.SetPlayerLevel(arg1,true) end
        return
    end
    if event == "ADDON_LOADED" and arg1 == addonName then
        gotAddonLoaded = true
        InitDB()
        -- 只注册 PLAYER_LOGIN:这个客户端在加载阶段批量注册事件会被保护拒掉,
        -- 等登录完成(PLAYER_LOGIN)后再注册其余,和 Dejunk 的时机一致.
        if not InCombat() then Reg("PLAYER_LOGIN") end
        -- 兜底:PLAYER_LOGIN 如果已经错过(插件在登录后加载),5 秒后走完整登录流程.
        -- 不能只 RegisterRest:否则 modInited 一直为 false,各模块和 XP 基准都不会初始化.
        if C_Timer and C_Timer.After then
            C_Timer.After(5.0, function()
                if not gotPlayerLogin then HandleEvent("PLAYER_LOGIN") end
            end)
        end
    elseif event == "COMBAT_LOG_EVENT_UNFILTERED" then
        OnCombatLog(...)
    elseif event == "PLAYER_LOGIN" then
        gotPlayerLogin = true
        -- 核心事件独立于界面初始化，避免界面初始化失败时连带停掉经验与计时。
        RegisterRest()
        InitModulesOnce()
        -- 关一次 Mob Level Map 的地图热力图(红绿色块).
        -- 只关一次:之后你在 /moblvl 里自己打开就不再管,不会反复覆盖你的选择.
        if IL.DB and IL.DB.mobLvlOffVer ~= 1 then
            local apply = function()
                if IL.instancePaused then return end
                IL.DB.mobLvlOffVer = 1
                local cfg = _G.MobLevelsConfig
                if type(cfg) == "table" and cfg.mapOverlay == true then
                    cfg.mapOverlay = false
                    local map = _G.MobLevels_Map
                    if type(map) == "table" and type(map.Update) == "function" then
                        pcall(function() map:Update() end)
                    end
                    print("|cff8fbad1[纯打怪升级]|r 怪物热力图已关闭 · /il moblvl 恢复")
                end
            end
            if C_Timer and C_Timer.After then C_Timer.After(2, apply) else apply() end
        end
    elseif event == "CHAT_MSG_COMBAT_XP_GAIN" then
        if IL.Efficiency then IL.Efficiency.ObserveXPMessage(arg1) end
    elseif event == "PLAYER_XP_UPDATE" then
        OnXPUpdate()
    elseif event == "PLAYER_LEVEL_UP" then
        local newLevel = tonumber(arg1) or IL.APINum(UnitLevel, "player")
        if not newLevel then return end
        -- 事件参数一定可读(不走 secret 通道),拿它当等级缓存的主来源;
        -- 判色/计算都走 IL.PlayerLevel(),UnitLevel 读不到时也不会算错基准
        if IL.SetPlayerLevel then IL.SetPlayerLevel(newLevel, true) end
        if IL.Core and IL.Core.ClearMobCache then pcall(IL.Core.ClearMobCache) end
        if lastXP and lastXPMax and lastLevel == newLevel - 1 then
            -- 等紧随其后的 XP_UPDATE 结算最后一击;若事件没来,0.2 秒后仍完成归档.
            IL._levelTransition = true
            local p = { newLevel = newLevel, oldXP = lastXP, oldMax = lastXPMax,
                        oldRest = lastRest, oldLevel = lastLevel }
            pendingLevelUp = p
            if C_Timer and C_Timer.After then
                C_Timer.After(0.2, function()
                    if pendingLevelUp ~= p then return end
                    pendingLevelUp = nil
                    -- 必须先归档再刷新 UI:刷新会读 Records,在新的 UnitLevel 下重置当前级.
                    FinalizeLevelUp(newLevel)
                    lastXP, lastXPMax, lastRest, lastLevel = nil, nil, nil, nil
                    OnXPUpdate()
                end)
            else
                FinalizeLevelUp(newLevel)
            end
        else
            -- XP_UPDATE 已先到时,这里直接归档,最后一击已在 OnXPUpdate 结算.
            FinalizeLevelUp(newLevel)
        end
    elseif event == "PLAYER_REGEN_DISABLED" then
        if IL.Leveling then IL.Leveling.OnCombatEnter() end
        if IL.Efficiency then IL.Efficiency.ObserveTarget() end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if IL.Leveling then IL.Leveling.OnCombatLeave() end
        if IL.Efficiency then IL.Efficiency.Tick() end
        -- 战斗中不让动背包(受保护操作),攒下的自动清理在这里补一次
        if IL.Deleter and IL.Deleter.OnCombatEnd then pcall(IL.Deleter.OnCombatEnd) end
        -- 战斗中 SetBinding 被跳过(受保护),脱战补设截图键
        if IL.Records and IL.Records.ShotBindPending and IL.Records.ShotBindPending() then
            pcall(IL.Records.EnsureShotBinding)
        end
    elseif event == "PLAYER_LOGOUT" then
        if IL.Leveling then IL.Leveling.OnLogout() end
    elseif event == "UI_SCALE_CHANGED" then
        -- 分辨率/缩放变化后重排;面板用 C_Timer 延后一帧确保 UIParent 尺寸已更新
        if ApplyUIScale then C_Timer.After(0, ApplyUIScale) end
    elseif event == "BAG_UPDATE_DELAYED" then
        -- 背包变动:等背包稳定后清一次名单上的垃圾(总开关关着时什么也不做)
        if IL.Deleter then IL.Deleter.OnBagUpdate() end
    elseif event == "PLAYER_TARGET_CHANGED" then
        if IL.Efficiency then IL.Efficiency.ObserveTarget() end
        -- 换目标时记下这只怪的类型/ID,打死时统计才能对上类型
        if IL.Stats and IL.Stats.Scan then IL.Stats.Scan() end
        -- 寻怪采集:选中一只就顺手记一条(ID + 名字 + 等级 + 坐标)
        if IL.Scan and IL.Scan.OnTargetChanged then pcall(IL.Scan.OnTargetChanged) end
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        if IL.Scan and IL.Scan.OnNamePlate then pcall(IL.Scan.OnNamePlate, arg1) end
    elseif event == "ZONE_CHANGED_NEW_AREA" or event == "PLAYER_ENTERING_WORLD" then
        if event == "ZONE_CHANGED_NEW_AREA" and IL.Scan and IL.Scan.OnZoneChanged then pcall(IL.Scan.OnZoneChanged) end
        if modInited and IL.Gather then
            IL.Gather.Invalidate()
            if IL.HUD then IL.HUD.Refresh() end
            if IL.UI and IL.UI.IsShown() then IL.UI.Refresh() end
        end
    elseif event == "PLAYER_MONEY" then
        if IL.Stats and IL.Stats.OnMoney then pcall(IL.Stats.OnMoney) end
        -- 屏幕端金币行节流刷新(1 秒最多 1 次,打怪连拾不会刷屏)
        local now = (GetTime and GetTime()) or 0
        if not IL._goldHudAt or (now - IL._goldHudAt) >= 1 then
            IL._goldHudAt = now
            if IL.HUD and IL.HUD.Refresh then pcall(IL.HUD.Refresh) end
        end
    elseif event == "LOOT_OPENED" or event == "CHAT_MSG_LOOT" then
        if IL.Stats and IL.Stats.OnLootHint then pcall(IL.Stats.OnLootHint) end
    elseif event == "MERCHANT_SHOW" then
        if IL.Stats and IL.Stats.OnMerchant then pcall(IL.Stats.OnMerchant, true) end
    elseif event == "MERCHANT_CLOSED" then
        if IL.Stats and IL.Stats.OnMerchant then pcall(IL.Stats.OnMerchant, false) end
    elseif event == "SKILL_LINES_CHANGED" or event == "PLAYER_SKILL_CHANGED"
        or event == "CHAT_MSG_SKILL" then
        -- 学习、遗忘和涨点后，重新读取采集专业。
        if IL.Skin then
            IL.Skin.Invalidate()
            if IL.HUD and IL.HUD.Refresh then IL.HUD.Refresh() end
            if IL.UI and IL.UI.IsShown and IL.UI.IsShown() then IL.UI.Refresh() end
        end
    end
end

-- 真正的 OnEvent 入口:HandleEvent 是前向声明的 local,这里做一次空值保护
f:SetScript("OnEvent", function(_, event, ...)
    if HandleEvent then HandleEvent(event, ...) end
end)

-- Slash 命令
SLASH_INFINITELEVELING1 = "/il"
SLASH_INFINITELEVELING2 = "/ill"

local HELP = {
    "|cff8fbad1[纯打怪升级] 常用命令|r",
    "  /il 面板    /il hud 常驻框",
    "  /il run 开始导航    /il stop 停止导航",
    "  /il optimal 推荐路线    /il routes 选路线",
    "  /il stats 击杀    /il gold 收益    /il record 记录",
    "  /il skin 剥皮    /il scan 寻怪    /il junk 销毁名单",
    "  /il help all 查看全部命令",
}

local HELP_ALL = {
    "|cff8fbad1[纯打怪升级] 命令|r",
    "  /il                 打开/关闭面板",
    "  /il hud             显示/隐藏屏幕常驻框(面板内也有开关复选框)",
    "  /il hudsize <宽> <高>  调整常驻框尺寸,也可直接拖常驻框右下角缩放",
    "  /il hudtext <系数>    常驻框\"文字\"大小,色块自动跟随,如 /il hudtext 1.2",
    "  /il uifont <系数>     后台面板字号,如 /il uifont 1.15(范围 0.9-1.5)",
    "  /il hudfont <系数>    常驻框整体等比缩放,如 /il hudfont 1.3(默认1.0)",
    "  /il hudreset         常驻框尺寸/字体恢复默认",
    "  /il uiscale [数值|auto]  面板按分辨率自动缩放,如 /il uiscale 1.2 或 /il uiscale auto",
    "  /il run             开始导航，到点切换",
    "  /il stop            停止自动导航并隐藏 RXP 箭头",
    "  /il bl | /il lm      查看当前阵营路线",
    "  /il learn            自动学习怪物经验(推荐)",
    "  /il manual           手动输入怪物经验模式",
    "  /il estimate         用经典公式估算怪物经验",
    "  /il mob <经验>       直接设置手输经验并切到手动模式,如 /il mob 150",
    "  /il lvl <等级>       设置估算用怪物等级,如 /il lvl 34",
    "  /il elite            切换 精英怪经验x2",
    "  /il optimal          一键切到默认最优路线(1-60 完整链路),推荐用这个",
    "  /il plan             打印 1-60 最优路线全表",
    "  /il route            当前路线及备选点",
    "  /il line [线路key]   查看/切换起手线路,如 /il line HordeMulgore",
    "  /il racereset        按当前种族重新认领起手线路",
    "  /il alt <1|2>        导航到当前段第 1/2 个备选营地",
    "  /il routes           打开路线选择窗口(先选线路,再选等级段)",
    "  /il routesel <编号>  手动选定路线,如 /il routesel HordeDurotar:3(见 /il routelist)",
    "  /il routelist        聊天框列出所有可选等级段路线及编号",
    "  /il routeauto        恢复 5 天满级路线(自动按等级取段)",
    "  /il best             = /il optimal(一键默认最优1-60路线)",
    "  /il printbest        按真实怪级列出当前等级附近 5 条候选(含备选营地)",
    "  /il moblv [关键字]   查看游戏内实测到的怪物等级(clear 清空)",
    "  /il calc             升级计算详情",
    "  /il times            查看 1-60 每级打怪用时(仅战斗时间,不含挂机)",
    "  /il skills [等级]    查看该等级必学技能/升 Rank/宠物提醒",
    "  /il announce         切换升级弹窗",
    "  /il nav [步号]        RXP 箭头导航到当前路线怪点,如 /il nav 1(默认第1步)",
    "  /il mark             把当前路线 1/2/3 步标记到地图上",
    "  /il here [步号]       把当前位置存为该步精确坐标(自校准)",
    "  /il go <地图ID> <x> <y>  自定义导航,如 /il go 7 51 30",
    "  /il clearmark        清除地图标记",
    "  /il skull            开/关 附近敌对怪自动标记骷髅(默认开)",
    "  /il skullrange <码>  设置自动标记范围,如 /il skullrange 30",
    "  /il skullmode [条件]  标记条件:level 等级筛选 / skin 只标可剥皮 / route 只标路线怪 / reset",
    "  /il skulltest        在当前目标头顶试画骷髅 6 秒(确认能看见标记)",
    "  /il skin             剥皮技能:当前技能/能剥几级怪/还差多少点(并打开专业页)",
    "  /il skin <技能点>    查某个技能点能剥几级怪,如 /il skin 150",
    "  /il stats             击杀统计:官方消灭总数/世界总数 + 本插件累计(并打开统计页)",
    "  /il statsreset       清空本次与累计击杀统计",
    "  /il gold             查看金币收益 | /il goldreset 清零金币收益",
    "  /il junk              打开[销毁]页:名单/开关/批量清理(默认关闭)",
    "  /il junktoggle        开/关 自动销毁背包垃圾",
    "  /il junkadd <名字>    按名字加入销毁名单(完全一致),如 /il junkadd 破损的箱子",
    "  /il junklist          聊天框打印销毁名单",
    "  /il junkdebug         诊断销毁:扫描/名字匹配/品质判断,看为什么没删",
    "  /il regdebug          诊断事件注册:哪些事件被本客户端禁用(相关功能已降级)",
    "  /il combatlog         尝试开启战斗日志(默认跳过):想精确计时才用",
    "  /il nativemark        开/关 原生团队标记(默认关,用自绘头顶骷髅;组队有队长权限才需要开)",
    "  /il junkclear         清空销毁名单(背包里的东西不会再被自动删)",
    "  /il sweep             立刻按名单清一次背包",
    "  /il record            打开[记录]页:1-60 每级打多少只怪/用时/截图",
    "  /il share             分享升级记录(可全选复制,或发队伍/公会)",
    "  /il shots             查看每级升级截图(点一行复制文件名)",
    "  /il shot              现在手动截一张图(PRINTSCREEN 也行)",
    "  /il recall <等级>     重看那一级的升级弹框,如 /il recall 20",
    "  /il zones             打开全部地图总览(怪级/推荐等级/营地数)",
    "  /il camps             开/关 地图上的全部怪营圆点",
    "  /il mapzones         查看适合当前等级的刷怪区域(全地图)",
    "  /il mapinfo <地图名或ID>  查某地图的推荐等级与怪点数",
    "  /il mapmobs          开/关 大地图怪物点标记",
    "  /il mapcheck         核对大地图标记比例是否正确(需先按 M 打开地图)",
    "  /il uicheck         检查面板布局",
    "  /il mapfocus         开/关 打开M大地图自动定位到当前刷怪点(默认开)",
    "  /il mapfind          立即切到大地图并定位当前刷怪点(醒目标记)",
    "  /il rest             开/关 帐篷休息提醒(副本/满级不弹,同一轮最多10分钟一次)",
    "  /il buff             开/关 城市祝福提醒(40-59 级:BL 酋长的祝福 / LM 暴风城的力量)",
    "  /il dragon           开/关 龙头 BUFF 提醒(40-59 级没「屠龙者的咆哮」22888 就催回主城,每轮最多 3 次)",
    "  /il dragontest       立刻检查一次龙头 BUFF(测试用,不占次数)",
    "  /il resttest         测试帐篷提醒弹框",
    "  /il restcheck        诊断帐篷冷却/光环读取(排查\"一直提醒\"\"读不到冷却\"时用)",
    "  /il restpause [分钟] 手动静默帐篷提醒(默认 120 分钟;0=取消) —— 身上有强化休息吃不了时用",
    "  /il killalert        开/关 HUD 隐藏时的击杀进度弹窗",
    "  /il katest           立刻弹一次击杀框,确认框本身能显示",
    "  /il kadebug          诊断击杀框:开关/计数/框对象/位置",
    "  /il xpdebug          诊断经验/弹框链路:事件注册/上次经验变化/上次结算",
    "  /il mobskip 怪名     不想打的怪加进跳过名单(推荐里不再出现);clear 清空",
    "  /il mobhere          选中一只怪后输这个:把它的位置记下来(补 QuestieDB 缺的刷点)",
    "  /il mobtype          自检怪物类型表:收录数量 + 当前地图有没有漏标类型的怪",
    "  /il lvdebug          自检等级颜色:玩家等级读数 + 前 8 个怪的等级差和颜色",
    "  /il mobid            选中一只怪后对账:NPC ID / 库里名字等级 / 客户端名字是否一致",
    "  /il resetpoint [N]  撤销第 N 步的[存这里],恢复插件预设坐标(不带 N 就重置当前步)",
    "  /il resetsamples     清空自动学习的经验样本(学歪了才用)",
    "  /il risk [on|off]   允许去争夺/敌对地图(默认关;关了优先推荐自己阵营的图)",
    "  /il resetpoints     撤销本段所有改过的点;加 all 撤销全部段",
    "  /il moblvl          开/关 Mob Level Map 的大地图热力图(红绿黄等级色块,默认已关)",
    "  /il loadtime         看加载各阶段耗时(主文件/登录/常驻框/交互/后台)",
    "  /il kareset          把击杀框位置重置回屏幕中央",
    "  /il killsecs <秒>    设置击杀提示显示时长,如 /il killsecs 2(默认2秒,范围1-30)",
    "  /il killpos          重置击杀进度框位置到屏幕中央(也可直接鼠标拖动)",
    "  /il killtest         测试击杀进度框",
    "  /il targetwin        打开/关闭当前目标独立窗口(可拖动/点击打标记)",
    "  /il target           当前目标与坐标",
    "  /il targetsize <倍>  调整目标窗口大小,如 /il targetsize 1.2(0.6-2.5)",
    "  /il targetfont <倍>  调整目标窗口文字大小,如 /il targetfont 1.2(0.6-2.5)",
    "  /il arrowsize <倍>   调整RXP导航箭头大小,如 /il arrowsize 1.2(0.5-2.5)",
    "  /il arrowfont <倍>   调整导航箭头文字大小,如 /il arrowfont 1.2(0.6-2.5)",
    "  /il clear            清空自动学习样本",
    "  /il scan             打开寻怪页",
    "  /il scanton          开/关 自动寻怪采集(默认开)",
    "  /il scanexport       生成导出文件并打开分享窗口(可全选复制)",
    "  /il scanlist         聊天框打印本图采集清单(含新增/改名标记)",
    "  /il scanpath         显示采集存档文件的绝对位置",
    "  /il help             常用帮助 · 加 all 查看全部",
}

local function ApplyCommandRoute()
    if IL.UI and IL.UI.ApplyCurrentRoute then
        IL.UI.ApplyCurrentRoute(true)
    elseif IL.HUD then
        IL.HUD.Refresh()
    end
end

SlashCmdList["INFINITELEVELING"] = function(msg)
    if not IL.DB then InitDB() end
    local cmd, rest = msg:match("^(%S+)%s*(.*)$")
    cmd = (cmd or ""):lower()
    rest = rest or ""
    local arg = rest:match("^%S+") or ""

    if IL.instancePaused and cmd~="help" then
        print("|cff8fbad1[纯打怪升级]|r 副本内已暂停，离开后自动恢复")
        return
    end
    if cmd == "" or cmd == "open" then
        -- UI.lua 没加载成功时(客户端报错),别只丢一句 "attempt to index nil",
        -- 直接说清是哪块坏了 + 怎么继续用命令
        if type(IL.UI) ~= "table" or type(IL.UI.Toggle) ~= "function" then
            print("|cffd15e58[纯打怪升级]|r UI.lua 未加载 · /il help 可用")
            return
        end
        IL.UI.Toggle()
    elseif cmd == "hud" then
        IL.HUD.Toggle()
        print("[纯打怪升级] 常驻框：" .. (IL.HUD.IsShown() and "显示" or "隐藏"))
    elseif cmd == "hudsize" then
        local w, h = msg:match("^%S+%s+(%d+)%s+(%d+)")
        if not w then
            local cw, ch = IL.HUD.GetLayout()
            print("[纯打怪升级] 用法:/il hudsize 宽 高,如 /il hudsize 300 460(当前 " ..
                math.floor(cw) .. " x " .. math.floor(ch) .. ")")
        else
            IL.HUD.SetSize(tonumber(w), tonumber(h))
            local cw, ch = IL.HUD.GetLayout()
            print("[纯打怪升级] 常驻框尺寸已设为 " .. math.floor(cw) .. " x " .. math.floor(ch))
        end
    elseif cmd == "hudfont" then
        local s = tonumber(arg)
        if not s then
            local _, _, cs = IL.HUD.GetLayout()
            print("[纯打怪升级] 用法:/il hudfont 系数,如 /il hudfont 1.3(当前 " ..
                tostring(cs) .. ",范围 0.6-2.5)")
        else
            IL.HUD.SetFontScale(s)
            local _, _, cs = IL.HUD.GetLayout()
            print("[纯打怪升级] 常驻框字体缩放已设为 " .. tostring(cs))
        end
    elseif cmd == "hudtext" then
        local s2 = tonumber(arg)
        if not s2 then
            print(string.format("[纯打怪升级] 用法:/il hudtext 系数,如 /il hudtext 1.2(当前 %.2f,范围 0.8-1.6)",
                IL.HUD.GetTextScale and IL.HUD.GetTextScale() or 1))
        else
            IL.HUD.SetTextScale(s2)
        end
    elseif cmd == "uifont" then
        local v = tonumber(arg)
        if not v or v < 0.9 or v > 1.5 then
            print("[纯打怪升级] 用法:/il uifont 1.2(范围 0.9-1.5,面板与文字同比例)")
        else
            IL.DB.uiFontScale = v
            ApplyUIScale()
            print(string.format("[纯打怪升级] 面板字号系数已设为 %.2f(面板/色卡/文字同比)", v))
        end
    elseif cmd == "hudreset" then
        IL.HUD.ResetLayout(); print("[纯打怪升级] 常驻框已恢复默认")
    elseif cmd == "uiscale" then
        if arg == "auto" or arg == "" then
            IL.DB.uiScaleAuto = true
            ApplyUIScale()
            print(string.format("[纯打怪升级] 面板/常驻框已按分辨率自动缩放(当前系数 %.2f)", IL.GetUIScale()))
        else
            local v = tonumber(arg)
            if not v or v < 0.6 or v > 2 then
                print("[纯打怪升级] 用法:/il uiscale 1.2(范围 0.6-2)或 /il uiscale auto")
            else
                IL.DB.uiScaleAuto = false; IL.DB.uiScale = v
                ApplyUIScale()
                print(string.format("[纯打怪升级] 面板/常驻框缩放已设为 %.2f", v))
            end
        end
    elseif cmd == "run" then
        local seg = IL.UI.CurrentSeg and IL.UI.CurrentSeg() or nil
        if IL.Nav.SetFollow then IL.Nav.SetFollow(true) end
        if seg then IL.Nav.StartAuto(seg, IL.DB.faction)
        else print("[纯打怪升级] 当前路线不可用") end
    elseif cmd == "stop" then
        if IL.Nav.SetFollow then IL.Nav.SetFollow(false) end
        IL.Nav.StopAuto(); print("[纯打怪升级] 导航已停止 · /il run 重启")
    elseif cmd == "bl" or cmd == "horde" or cmd == "lm" or cmd == "alliance" then
        -- 阵营/种族/路线全部自动识别,不再支持手动切换
        local fac, raceN, lineN = IL.Core.SyncIdentity(true)
        print(string.format(
            "[纯打怪升级] 阵营与路线由角色自动决定(不用手选). 当前: %s / %s / %s",
            fac == "Alliance" and "联盟" or "部落", raceN or "?", lineN or "?"))
        IL.UI.Refresh()
        if IL.HUD and IL.HUD.Refresh then IL.HUD.Refresh() end
    elseif cmd == "learn" or cmd == "auto" then
        IL.DB.mode = "learn"; print("[纯打怪升级] 经验来源：自动学习"); IL.UI.Refresh()
    elseif cmd == "manual" then
        IL.DB.mode = "manual"; print("[纯打怪升级] 经验来源：手动输入"); IL.UI.Refresh()
    elseif cmd == "estimate" or cmd == "est" then
        IL.DB.mode = "estimate"; print("[纯打怪升级] 经验来源：公式估算"); IL.UI.Refresh()
    elseif cmd == "mob" then
        local n = tonumber(arg)
        if not n or n <= 0 then print("[纯打怪升级] 用法:/il mob 150") return end
        IL.DB.manualXP = floor(n); IL.DB.mode = "manual"
        print("[纯打怪升级] 手输怪物经验 = " .. IL.DB.manualXP); IL.UI.Refresh()
    elseif cmd == "lvl" then
        local n = tonumber(arg)
        if not n or n <= 0 then print("[纯打怪升级] 用法:/il lvl 34") return end
        IL.DB.mobLevel = floor(n); IL.DB.mode = "estimate"
        print("[纯打怪升级] 估算怪物等级 = " .. IL.DB.mobLevel); IL.UI.Refresh()
    elseif cmd == "elite" then
        IL.DB.isElite = not IL.DB.isElite
        print("[纯打怪升级] 精英怪经验x2:" .. (IL.DB.isElite and "开" or "关")); IL.UI.Refresh()
    elseif cmd == "route" then
        local state = IL.Core.GetPlayerState()
        local seg = state and IL.Core.GetActiveRoute(state.level, IL.DB.faction, IL.DB)
        if seg then
            local modeTag = (IL.DB.routeMode == "manual") and "手动选定"
                or (IL.Core.RouteModeName and IL.Core.RouteModeName(IL.DB) or "BL5天满级")
            local line = IL.Core.GetSegLine and IL.Core.GetSegLine(seg) or nil
            print(string.format("|cffadd6e6[纯打怪升级] [%s] %s %d-%d 级 - %s|r",
                modeTag, line and (line.name .. (line.main and "(主线)" or "")) or "", seg.minL, seg.maxL, seg.map))
            print("  主要目标: " .. seg.mob .. "   坐标: " .. seg.spots)
            print("  备选地图: " .. (seg.alt or "无"))
            if type(seg.alts) == "table" then
                for i, a in ipairs(seg.alts) do
                    print(string.format("  备选点%d: %s(%s) %.0f,%.0f  (/il alt %d 直接导航)",
                        i, a.map, a.mob, a.x, a.y, i))
                end
            end
            print("  要点: " .. (seg.note or ""))
        end
    elseif cmd == "line" then
        if not arg or arg == "" then
            local _, raceName, key, name = IL.Core.GetRaceInfo()
            print(string.format("[纯打怪升级] 种族: %s  起手线: %s (%s)",
                raceName or "?", name or "未识别", key or "-"))
            for _, l in ipairs(IL.RouteLines or {}) do
                print(string.format("  %-16s %-7s %s", l.key, l.faction, l.name))
            end
            print("  用法: /il line HordeMulgore  (或 /il racereset 按种族自动重设)")
        else
            local def = IL.Core.GetLineDef(arg)
            if not def then print("[纯打怪升级] 没有这条线路: " .. arg) return end
            if def.hardcore then
                if not IL.DB.faction then IL.Core.SyncIdentity() end
                if def.faction ~= IL.DB.faction or not IL.Core.SetHardcore(true) then
                    print("[纯打怪升级] 当前阵营无法选择这条一命路线")
                    return
                end
            elseif IL.Core.IsSpecialLine(def.key) then
                if def.faction ~= "All" and def.faction ~= IL.DB.faction then
                    print("[纯打怪升级] 当前阵营无法选择" .. def.name)
                    return
                end
                if not IL.Core.SetSpecialLine(def.key) then
                    print("[纯打怪升级] " .. def.name .. "数据未加载")
                    return
                end
            else
                IL.DB.startLine = def.key
                if def.faction ~= "All" then IL.DB.faction = def.faction end
                IL.Core.UseOptimalRoute()
            end
            ApplyCommandRoute()
            print(string.format("[纯打怪升级] 起手线已设为: %s", def.name))
        end
    elseif cmd == "beam" or cmd == "beamflip" then
        print("[纯打怪升级] 请跟随导航箭头 · /il run")
    elseif cmd == "optimal" or cmd == "best" then
        IL.Core.UseOptimalRoute()
        ApplyCommandRoute()
        IL.Core.PrintPlan(IL.DB.faction)
    elseif cmd == "plan" then
        IL.Core.PrintPlan(IL.DB.faction)
    elseif cmd == "racereset" then
        local key, name = IL.Core.DetectRaceLine(true)
        IL.Core.UseOptimalRoute()
        ApplyCommandRoute()
        print(string.format("[纯打怪升级] 已按种族重设起手线: %s", name or key or "未识别"))
    elseif cmd == "alt" then
        local seg = IL.UI.CurrentSeg and IL.UI.CurrentSeg() or nil
        local i = tonumber(arg) or 1
        if seg then IL.Nav.GoToAlt(seg, i) else print("[纯打怪升级] 当前路线不可用") end
    elseif cmd == "routes" then
        if IL.UI.ShowRoutePicker then IL.UI.ShowRoutePicker()
        else print("[纯打怪升级] 路线选择窗口未加载") end
    elseif cmd == "routelist" then
        local list = IL.Core.ListRoutes(IL.DB.faction)
        print("|cff8fbad1[纯打怪升级]|r ==== 可选路线(/il routesel <编号>)====")
        for _, item in ipairs(list) do
            local mark = (IL.DB.routeMode == "manual" and IL.DB.routeKey == item.key) and "*" or " "
            print(string.format("  %s%-12s %2d-%2d 级  %s  %s",
                mark, item.key, item.minL, item.maxL, item.map or "?", item.mob or ""))
        end
        print("  当前:" .. ((IL.DB.routeMode == "manual" and tostring(IL.DB.routeKey))
            or (IL.Core.RouteModeName and IL.Core.RouteModeName(IL.DB) or "BL5天满级")))
    elseif cmd == "routesel" then
        if not arg or arg == "" then
            print("[纯打怪升级] 用法:/il routesel Horde:3  先用 /il routelist 看编号")
        else
            if IL.UI.SetRouteKey then IL.UI.SetRouteKey(arg)
            else print("[纯打怪升级] 路线选择模块未加载") end
        end
    elseif cmd == "routeauto" then
        if IL.UI and IL.UI.SetRouteAuto then IL.UI.SetRouteAuto()
        else
            IL.Core.UseOptimalRoute()
            print("[纯打怪升级] 已恢复 5 天满级路线")
        end
        print("[纯打怪升级] 路线:" .. (IL.Core.RouteModeName and IL.Core.RouteModeName(IL.DB) or "BL5天满级"))
    elseif cmd == "printbest" then
        if IL.UI and IL.UI.PrintBest then IL.UI.PrintBest()
        else print("[纯打怪升级] 面板模块未加载") end
    elseif cmd == "moblv" or cmd == "moblevel" then
        if not IL.MobLevels then print("[纯打怪升级] 怪级模块未加载"); return end
        if arg == "clear" then
            IL.MobLevels.Clear()
        else
            IL.MobLevels.Print(arg)
        end
    elseif cmd == "calc" then
        local state = IL.Core.GetPlayerState()
        local seg = state and IL.Core.GetActiveRoute(state.level, IL.DB.faction, IL.DB)
        local calc = state and IL.Core.KillEstimate(state, IL.DB, seg)
        IL.Core.PrintSummary(state, calc, seg, calc and calc.base, calc and calc.source or IL.DB.mode)
    elseif cmd == "nav" then
        local seg = IL.UI.CurrentSeg and IL.UI.CurrentSeg() or nil
        local step = tonumber(arg) or 1
        if seg then IL.Nav.GoToStep(seg, step) else print("[纯打怪升级] 当前路线不可用") end
    elseif cmd == "mark" then
        local seg = IL.UI.CurrentSeg and IL.UI.CurrentSeg() or nil
        if seg then IL.Nav.MarkSteps(seg) else print("[纯打怪升级] 当前路线不可用") end
    elseif cmd == "here" then
        local seg = IL.UI.CurrentSeg and IL.UI.CurrentSeg() or nil
        local step = tonumber(arg) or 1
        if seg then IL.Nav.SaveHere(seg, step, IL.DB.faction); IL.UI.Refresh()
        else print("[纯打怪升级] 当前路线不可用") end
    elseif cmd == "resetpoint" then
        local seg = IL.UI.CurrentSeg and IL.UI.CurrentSeg() or nil
        if not seg then
            print("[纯打怪升级] 当前路线不可用")
        else
            local step
            if arg == "" then
                step = (IL.Nav.GetAutoStep and IL.Nav.GetAutoStep()) or 1
            else
                step = tonumber(arg)
            end
            if not step then
                print("[纯打怪升级] 用法: /il resetpoint [步号]  不带步号就重置当前步")
            else
                IL.Nav.ResetPoint(seg, step)
                if IL.UI.Refresh then IL.UI.Refresh() end
            end
        end
    elseif cmd == "resetpoints" then
        local seg = IL.UI.CurrentSeg and IL.UI.CurrentSeg() or nil
        if arg == "all" then
            IL.Nav.ResetAllPoints(false)
        else
            IL.Nav.ResetAllPoints(true, seg)
        end
        if IL.UI.Refresh then IL.UI.Refresh() end
    elseif cmd == "go" then
        local id, x, y = msg:match("^%S+%s+(%d+)%s+(%d+%.?%d*)%s+(%d+%.?%d*)")
        if not id then print("[纯打怪升级] 用法:/il go 地图ID x y,如 /il go 7 51 30") return end
        local wx, wy = tonumber(x), tonumber(y)
        if not (IL.Nav.RestedGoTo and IL.Nav.RestedGoTo({
            name = "自定义怪点", mapID = tonumber(id), x = wx, y = wy
        })) then
            IL.Nav.GoTo({ name = "自定义怪点", mapID = tonumber(id), x = wx, y = wy })
        else
            print("[纯打怪升级] RXP 箭头已指向自定义怪点")
        end
    elseif cmd == "clearmark" then
        IL.Nav.ClearMarks()
    elseif cmd == "junkdebug" then
        local D = IL.Deleter
        if not D then
            print("[纯打怪升级] 销毁模块未加载")
        else
            print("|cff8fbad1[纯打怪升级]|r 销毁诊断:")
            local parts = {}
            for _, bag in ipairs(D.Bags()) do
                parts[#parts + 1] = string.format("%d(%d格)", bag, D.NumSlots(bag))
            end
            print("  扫描的背包: " .. (#parts > 0 and table.concat(parts, " ") or "读不到(异常)"))
            print(string.format("  名单 %d 条   光标 %s   上次清理删了 %s 件",
                D.Count(),
                D.CursorBusy() and "拿着东西" or "空",
                tostring(D.lastDeleted or 0)))
            local hit = D.ScanDetail()
            if #hit == 0 then
                print("  背包里没有名单上的东西(名字要和游戏里完全一致,方括号会自动忽略)")
            else
                print("  背包里命中 " .. #hit .. " 件:")
                for i = 1, math.min(#hit, 12) do
                    local h = hit[i]
                    print(string.format("    [背%d/%d] %s x%d  id=%s  -> %s",
                        h.bag, h.slot, tostring(h.name), h.count or 1, tostring(h.id),
                        h.can and "可删" or ("删不掉:" .. tostring(h.why or "未知"))))
                end
                local okN = 0
                for i = 1, #hit do if hit[i].can then okN = okN + 1 end end
                if okN > 0 then
                    print("  其中 " .. okN .. " 件可删.若点[立即清理背包]没反应,把这段发给我")
                    -- 当场试删第一件可删的,把每一步结果打出来
                    for i = 1, #hit do
                        if hit[i].can then
                            print("  试删: " .. D.TestDelete(hit[i].bag, hit[i].slot))
                            break
                        end
                    end
                else
                    print("|cffcca154  全部删不掉(已锁定/任务物品).按 Alt+左键 可解锁已锁定物品|r")
                end
            end
        end
    elseif cmd == "resetsamples" then
        if IL.Core and IL.Core.ResetSamples then
            IL.Core.ResetSamples()
            print("[纯打怪升级] 经验样本已清空")
            if IL.UI and IL.UI.Refresh then pcall(IL.UI.Refresh) end
        end
    elseif cmd == "risk" then
        -- "默认安全优先/允许争夺地图"整套已按用户要求移除,路线固定走最优等级效率
        local seg = IL.Core.GetActiveRoute(IL.PlayerLevel(), IL.DB.faction, IL.DB)
        local r = (IL.Core.SegRisk and seg) and IL.Core.SegRisk(seg, IL.DB.faction) or "?"
        print("[纯打怪升级] 路线按等级匹配")
        if seg then
            print("  当前段: " .. tostring(seg.map) .. "  风险标记: " .. tostring(r))
        end
    elseif cmd == "skullelite" then
        IL.DB.skullSkipElite = not (IL.DB.skullSkipElite ~= false)
        if IL.AutoMark then IL.AutoMark.Tick() end
        print("[纯打怪升级] 自动标记跳过精英: "
            .. (IL.DB.skullSkipElite ~= false and "开启(精英/稀有精英不标)" or "关闭(精英也标)"))
    elseif cmd == "skull" then
        if IL.AutoMark then IL.AutoMark.Toggle()
        elseif IL.MobTip then IL.MobTip.Toggle()
        else print("[纯打怪升级] 标记模块未加载") end
    elseif cmd == "skullrange" then
        if IL.AutoMark then IL.AutoMark.SetRange(arg)
        elseif IL.MobTip then IL.MobTip.SetRange(arg)
        else print("[纯打怪升级] 标记模块未加载") end
    elseif cmd == "skullmode" then
        if IL.AutoMark then
            IL.AutoMark.SetFilter(arg)
            if IL.AutoMark.StatusText then
                local t = IL.AutoMark.StatusText()
                print("[纯打怪升级] " .. tostring(t))
            end
        else
            print("[纯打怪升级] 标记模块未加载")
        end
    elseif cmd == "skulltest" then
        if IL.AutoMark and IL.AutoMark.Test then IL.AutoMark.Test()
        else print("[纯打怪升级] 标记模块未加载") end
    elseif cmd == "skin" or cmd == "skinning" then
        if arg ~= "" and tonumber(arg) then
            if IL.Skin then IL.Skin.CheckSkill(arg) end
        else
            if IL.Skin then IL.Skin.Print() end
            if IL.UI then
                IL.UI.Show()
                if IL.UI.SelectTab then IL.UI.SelectTab(6) end
            end
        end
    elseif cmd == "mapzones" then
        if IL.WorldMap then IL.WorldMap.PrintRecommend()
        else print("[纯打怪升级] 大地图模块未加载") end
    elseif cmd == "mapinfo" then
        local target = arg
        if not target or target == "" then
            local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
            if mapID then
                if IL.WorldMap then IL.WorldMap.PrintZone(tostring(mapID)) end
            else
                print("[纯打怪升级] 用法:/il mapinfo <地图名或ID>,如 /il mapinfo 荆棘谷")
            end
        elseif IL.WorldMap then
            IL.WorldMap.PrintZone(target)
        end
    elseif cmd == "zones" or cmd == "maps" then
        if IL.WorldMap and IL.WorldMap.ShowZoneList then IL.WorldMap.ShowZoneList()
        else print("[纯打怪升级] 大地图模块未加载") end
    elseif cmd == "moblvl" then
        local cfg = _G.MobLevelsConfig
        if type(cfg) ~= "table" then
            print("[纯打怪升级] 没检测到 Mob Level Map 插件(没有 MobLevelsConfig).")
        else
            cfg.mapOverlay = not (cfg.mapOverlay == true)
            local map = _G.MobLevels_Map
            if type(map) == "table" and type(map.Update) == "function" then
                pcall(function() map:Update() end)
            end
            print("[纯打怪升级] Mob Level Map 大地图热力图: "
                .. (cfg.mapOverlay and "已开启(红绿黄等级色块)" or "已关闭"))
        end
    elseif cmd == "camps" then
        if IL.WorldMap and IL.WorldMap.ToggleCamps then IL.WorldMap.ToggleCamps()
        else print("[纯打怪升级] 大地图模块未加载") end
    elseif cmd == "mapmobs" then
        if IL.WorldMap then IL.WorldMap.ToggleMobs()
        else print("[纯打怪升级] 大地图模块未加载") end
    elseif cmd == "mapcheck" then
        if IL.WorldMap and IL.WorldMap.CheckScale then IL.WorldMap.CheckScale()
        else print("[纯打怪升级] 大地图模块未加载") end
    elseif cmd == "uicheck" then
        if IL.UI and IL.UI.LayoutCheck then
            local bad, n, limit, checked = IL.UI.LayoutCheck()
            if #bad == 0 then
                print(string.format("[纯打怪升级] 布局自检通过:%d 张卡片都在 %.0f 宽度内,%d 行文字都在卡片里。",
                    n, limit, checked or 0))
            else
                print(string.format("[纯打怪升级] 布局自检发现 %d 处问题:", #bad))
                for _, s in ipairs(bad) do print("  " .. s) end
            end
            if IL.HUD and IL.HUD.LayoutCheck then
                local hbad, hw = IL.HUD.LayoutCheck()
                if #hbad == 0 then
                    print(string.format("[纯打怪升级] 常驻框自检通过:所有色卡都在 %.0f 宽度内。", hw))
                else
                    for _, s in ipairs(hbad) do print("  " .. s) end
                end
            end
        else
            print("[纯打怪升级] 界面模块未加载")
        end
    elseif cmd == "mapfocus" then
        if IL.WorldMap and IL.WorldMap.ToggleAutoFocus then IL.WorldMap.ToggleAutoFocus()
        else print("[纯打怪升级] 大地图模块未加载") end
    elseif cmd == "mapfind" then
        if IL.WorldMap and IL.WorldMap.OpenFocus then IL.WorldMap.OpenFocus()
        else print("[纯打怪升级] 大地图模块未加载") end
    elseif cmd == "rest" then
        if IL.RestAlert then IL.RestAlert.Toggle()
        else print("[纯打怪升级] 休息提醒模块未加载") end
    elseif cmd == "resttest" then
        if IL.RestAlert then IL.RestAlert.Test()
        else print("[纯打怪升级] 休息提醒模块未加载") end
    elseif cmd == "restcheck" then
        if IL.RestAlert and IL.RestAlert.Diag then IL.RestAlert.Diag()
        else print("[纯打怪升级] 休息提醒模块未加载") end
    elseif cmd == "restpause" then
        if IL.RestAlert and IL.RestAlert.Pause then
            local min = IL.RestAlert.Pause(tonumber(arg))
            if min == 0 then
                print("[纯打怪升级] 帐篷提醒:已取消手动静默")
            else
                print(string.format("[纯打怪升级] 帐篷提醒:%d 分钟内不再提醒(/il restpause 0 取消)", min))
            end
        else
            print("[纯打怪升级] 休息提醒模块未加载")
        end
    elseif cmd == "buff" then
        if IL.BuffAlert then
            IL.BuffAlert.Toggle()
            print("[纯打怪升级] " .. select(1, IL.BuffAlert.Status()))
        else print("[纯打怪升级] 祝福提醒模块未加载") end
    elseif cmd == "bufftest" then
        if IL.BuffAlert then
            print("[纯打怪升级] " .. select(1, IL.BuffAlert.Status()))
            if not IL.BuffAlert.Check(true) then
                print("[纯打怪升级] 这次没提示: 开关关着 / 阵营未识别 / 不到 40 级 / 已满级 / 身上有 buff / 在副本里")
            end
        else print("[纯打怪升级] 祝福提醒模块未加载") end
    elseif cmd == "dragon" then
        if IL.BuffAlert and IL.BuffAlert.DragonToggle then
            IL.BuffAlert.DragonToggle()
            print("[纯打怪升级] " .. IL.BuffAlert.DragonStatus())
        else print("[纯打怪升级] 祝福提醒模块未加载") end
    elseif cmd == "dragontest" then
        if IL.BuffAlert and IL.BuffAlert.DragonCheck then
            print("[纯打怪升级] " .. IL.BuffAlert.DragonStatus())
            if not IL.BuffAlert.DragonCheck(true) then
                print("[纯打怪升级] 这次没提示: 开关关着 / 不到 40 级 / 已满级 / 身上已经有龙头 buff / 在副本里")
            end
        else print("[纯打怪升级] 祝福提醒模块未加载") end
    elseif cmd == "stats" then
        local nk, kxp, kbase, ksecs, kph = IL.Core.GetKillStat()
        local hh = math.floor(ksecs / 3600)
        local mm = math.floor((ksecs % 3600) / 60)
        print(string.format("[纯打怪升级] 本次 %d 只 · %d XP · %d XP/只 · %d 小时 %d 分 · %d XP/小时",
            nk, kxp, nk > 0 and math.floor(kxp / nk) or 0, hh, mm, kph))
        if IL.Stats then IL.Stats.Print() end
        if IL.UI then
            IL.UI.Show()
            if IL.UI.SelectTab then IL.UI.SelectTab(5) end
        end
    elseif cmd == "statsreset" then
        IL.Core.ResetKillStat()
        if IL.Stats then IL.Stats.Reset() end
        print("|cff8fbad1[纯打怪升级]|r 本次和累计击杀已清零")
    elseif cmd == "gold" or cmd == "goldreset" then
        if not IL.Stats then return end
        if cmd == "goldreset" then
            IL.Stats.ResetGold()
            print("|cff8fbad1[纯打怪升级]|r 金币收益已清零.")
        else
            local loot, sell, last = IL.Stats.Gold()
            local GT = IL.Stats.GoldText
            print(string.format("|cff8fbad1[纯打怪升级]|r 本次拾取 %s · 累计拾取 %s · 卖货 %s",
                GT(last), GT(loot), GT(sell)))
        end
        if IL.HUD and IL.HUD.Refresh then pcall(IL.HUD.Refresh) end
    elseif cmd == "junk" or cmd == "destroy" then
        if IL.UI then
            IL.UI.Show()
            if IL.UI.SelectTab then IL.UI.SelectTab(7) end
        end
        if IL.Deleter then IL.Deleter.Print() end
    elseif cmd == "junktoggle" then
        if IL.Deleter then IL.Deleter.Toggle()
        else print("[纯打怪升级] 销毁模块未加载") end
    elseif cmd == "junkadd" then
        if not IL.Deleter then print("[纯打怪升级] 销毁模块未加载")
        elseif arg == "" then
            print("[纯打怪升级] /il junkadd 物品全名 · Shift+左键 可直接选背包物品")
        else
            local ok, nm = IL.Deleter.AddName(arg)
            print(ok and ("[纯打怪升级] 已加入销毁名单: " .. tostring(nm))
                or ("[纯打怪升级] 添加失败: " .. tostring(nm)))
            if IL.UI and IL.UI.IsShown and IL.UI.IsShown() then IL.UI.Refresh() end
        end
    elseif cmd == "junklist" then
        if IL.Deleter then IL.Deleter.Print() end
    elseif cmd == "lvdebug" then
        -- 等级颜色自检:确认判色基准(玩家等级)读到的到底是多少.
        -- 颜色 = 怪最低等级 - 玩家等级: >=5红 >=3橙 >=-2黄 >=-4绿 其余灰
        local raw
        if type(UnitLevel) == "function" then
            local okv, v = pcall(UnitLevel, "player")
            if okv then raw = v end
        end
        print("[纯打怪升级] 怪物等级颜色诊断:")
        print(string.format("  UnitLevel('player') = %s  (type=%s, secret=%s)",
            tostring(raw), type(raw), tostring(IL.IsSecret and IL.IsSecret(raw))))
        print("  IL.PlayerLevel() = " .. tostring(IL.PlayerLevel and IL.PlayerLevel()))
        print("  IL.DB.playerLv   = " .. tostring(IL.DB and IL.DB.playerLv))
        local seg = IL.UI and IL.UI.CurrentSeg and IL.UI.CurrentSeg() or nil
        if seg then
            print(string.format("  当前段 %s  段等级 %s-%s",
                tostring(seg.mapName or seg.map), tostring(seg.minL), tostring(seg.maxL)))
            local mobs = (IL.Core and IL.Core.GetSegMobs) and IL.Core.GetSegMobs(seg, "map") or {}
            print(string.format("  可打怪 %d 种,列前 8 个(差值=怪最低等级-你):", #mobs))
            for i = 1, math.min(#mobs, 8) do
                local m = mobs[i]
                print(string.format("    %-16s Lv%d-%d  差%+d  颜色=%s",
                    tostring(m.name), m.lo or 0, m.hi or 0,
                    m.lvDiff or 0, tostring(m.lvColorName)))
            end
        else
            print("  当前没有路线段(先打开面板选一条路线).")
        end
    elseif cmd == "mobid" then
        -- 和 idTip 对账:选中一只怪,看它的 NPC ID / 我们库里的名字等级 / 客户端给的名字
        local has = false
        if type(UnitExists) == "function" then
            local okE, ex = pcall(UnitExists, "target")
            has = okE and ex == true
        end
        if not has then
            print("[纯打怪升级] 先选中一只怪,再输 /il mobid")
        else
            local uname = "?"
            if type(UnitName) == "function" then
                local okN, n = pcall(UnitName, "target")
                if okN and not IL.IsSecret(n) and n then uname = n end
            end
            local id = IL.NpcIdOf and IL.NpcIdOf("target") or nil
            print("|cff8fbad1[纯打怪升级]|r NPC 对账(和 idTip 同一个 ID):")
            print("  目标: " .. tostring(uname))
            print("  NPC ID: " .. (id and tostring(id) or "解析失败(GUID 格式不同)"))
            if id then
                local cn = IL.NpcName and IL.NpcName(id) or nil
                print("  客户端名: " .. tostring(cn or "客户端未返回名称"))
                local mapID
                if C_Map and C_Map.GetBestMapForUnit then
                    local okMap, map = pcall(C_Map.GetBestMapForUnit, "player")
                    if okMap and not IL.IsSecret(map) and type(map) == "number" and map > 0 then mapID = map end
                end
                local hit, hitMap = IL.Data.NPC(id, mapID)
                if hit then
                    local mname = (IL.Nav and IL.Nav.GetMapNameByID and IL.Nav.GetMapNameByID(hitMap))
                        or tostring(hitMap)
                    print(string.format("  库里有: %s  Lv%s-%s  [%s]  类型=%s",
                        tostring(hit[3]), tostring(hit[1]), tostring(hit[2]), mname,
                        tostring((IL.MobType and IL.MobType.Label and IL.MobType.Label(hit[3])) or "?")))
                    if cn and cn ~= hit[3] then
                        print("|cffcca154  名字不一致:库里是「" .. tostring(hit[3])
                            .. "」,客户端是「" .. cn .. "」|r")
                    end
                else
                    print("|cffd15e58  内置库未收录此 NPC ID|r")
                end
            end
        end
    elseif cmd == "regdebug" then
        if IL.RegDebug then IL.RegDebug() else print("[纯打怪升级] 诊断未加载") end
    elseif cmd == "nativemark" then
        IL.DB.noNativeMark = not (IL.DB.noNativeMark == true)
        IL.noNativeMark = (IL.DB.noNativeMark == true)
        if IL.AutoMark and IL.AutoMark.ResetNative then IL.AutoMark.ResetNative() end
        print("[纯打怪升级] 系统团队标记:" ..
            (IL.noNativeMark and "关闭(只画头顶贴图)" or "开启(系统骷髅;客户端拒绝时自动退回头顶贴图)"))
    elseif cmd == "combatlog" then
        -- 手动尝试开启战斗日志:默认是跳过的,想精确计时才用
        IL.skipEvents["COMBAT_LOG_EVENT_UNFILTERED"] = nil
        IL.regFailed["COMBAT_LOG_EVENT_UNFILTERED"] = nil
        if Reg("COMBAT_LOG_EVENT_UNFILTERED") then
            print("[纯打怪升级] 战斗日志已注册，按首次伤害计时")
        else
            IL.skipEvents["COMBAT_LOG_EVENT_UNFILTERED"] = true
            IL.regFailed["COMBAT_LOG_EVENT_UNFILTERED"] = true
            print("[纯打怪升级] 本客户端禁用战斗日志,计时继续用\"进入战斗\"起计.")
        end
    elseif cmd == "junkclear" then
        if IL.Deleter then
            IL.Deleter.ClearList()
            print("[纯打怪升级] 销毁名单已清空")
        end
    elseif cmd == "sweep" then
        if IL.Deleter then IL.Deleter.Sweep(true) end
    elseif cmd == "record" or cmd == "records" then
        if IL.UI then
            IL.UI.Show()
            if IL.UI.SelectTab then IL.UI.SelectTab(4) end
        end
    elseif cmd == "share" then
        if IL.Records then IL.Records.ShowShare()
        else print("[纯打怪升级] 记录模块未加载") end
    elseif cmd == "shots" then
        if IL.Records then IL.Records.ShowShots()
        else print("[纯打怪升级] 记录模块未加载") end
    elseif cmd == "shot" then
        if IL.Records then
            local n = IL.Records.TakeShot()
            if n then
                print("[纯打怪升级] 已截图 · " .. n .. " · /il shotpath")
            else
                print("[纯打怪升级] 截图失败，请检查截图按键")
            end
        end
    elseif cmd == "shotpath" then
        if IL.Records then IL.Records.PrintShotPath() end
    elseif cmd == "recall" then
        local lv = tonumber(arg)
        if not lv then
            print("[纯打怪升级] /il recall 20 · 回顾完成 20 级")
        elseif IL.Leveling then
            IL.Leveling.Recall(lv)
        end
    elseif cmd == "killalert" then
        if IL.KillAlert then IL.KillAlert.Toggle()
        else print("[纯打怪升级] 击杀进度模块未加载") end
    elseif cmd == "katest" then
        if IL.KillAlert and IL.KillAlert.Test then IL.KillAlert.Test()
        else print("[纯打怪升级] 击杀进度模块未加载") end
    elseif cmd == "loadtime" or cmd == "load" then
        local m = IL.loadMark or {}
        print("|cff8fbad1[纯打怪升级]|r 加载耗时(秒,从插件开始执行算起):")
        local order = { "main", "login", "HUD", "交互模块", "后台模块" }
        local names = { main = "主文件解析", login = "登录事件", HUD = "常驻框(含字体)",
                        ["交互模块"] = "交互模块", ["后台模块"] = "后台模块" }
        for i = 1, #order do
            local k = order[i]
            if m[k] then
                print(string.format("  %-14s %.2f s", names[k] or k, m[k]))
            end
        end
        print("  字体:" .. tostring(IL.GetFontPath and IL.GetFontPath() or "?"))
    elseif cmd == "mobtype" then
        -- 自检:类型表有没有漏掉当前地图的怪(用户报"电角蜥蜴没标类型"就是这类问题)
        local MT = IL.MobType
        if MT and MT.Count then
            print(string.format("[纯打怪升级] 怪物类型表已收录 %d 种.", MT.Count()))
            if MT.Missing then
                local seg = IL.UI and IL.UI.CurrentSeg and IL.UI.CurrentSeg() or nil
                local miss = MT.Missing(seg)
                if #miss == 0 then
                    print("  当前地图全部怪都有类型,没有漏标.")
                else
                    print(string.format("|cffcca154  漏标 %d 种(请反馈补表):|r", #miss))
                    for i = 1, math.min(#miss, 25) do
                        print("  - " .. tostring(IL.Clean and IL.Clean(miss[i]) or miss[i]))
                    end
                end
            end
        end
    elseif cmd == "scan" or cmd == "findmob" then
        if IL.UI then
            IL.UI.Show()
            if IL.UI.SelectTab then IL.UI.SelectTab(8) end
        end
    elseif cmd == "scanton" or cmd == "scantoggle" then
        if IL.Scan then
            local on = IL.Scan.Toggle()
            print("[纯打怪升级] 自动寻怪采集:" .. (on and "开启" or "关闭"))
            if IL.UI and IL.UI.IsShown and IL.UI.IsShown() then IL.UI.RefreshScanPage() end
        else
            print("[纯打怪升级] 寻怪模块未加载")
        end
    elseif cmd == "scanexport" then
        if IL.Scan then
            IL.Scan.ShowShare(true)
        else
            print("[纯打怪升级] 寻怪模块未加载")
        end
    elseif cmd == "scanlist" then
        if IL.Scan then IL.Scan.Print() else print("[纯打怪升级] 寻怪模块未加载") end
    elseif cmd == "scanpath" then
        if IL.Scan then
            print("[纯打怪升级] 采集存档：" .. IL.Scan.SavePath())
        end
    elseif cmd == "scanclear" then
        -- 采集记录是合并怪物库的原始资产,用户明确要求"不给删除"
        print("[纯打怪升级] 采集记录用于合并怪物库，无法清空"
            .. "要备份请用 /il scanexport")
    elseif cmd == "mobhere" then
        if IL.Core and IL.Core.MarkMobHere then
            local ok, msg = IL.Core.MarkMobHere()
            if ok then
                print("|cff8fbad1[纯打怪升级]|r " .. tostring(msg))
                if IL.HUD and IL.HUD.Refresh then pcall(IL.HUD.Refresh) end
                if IL.UI and IL.UI.RefreshMobPick then pcall(IL.UI.RefreshMobPick) end
            else
                print("|cffd15e58[纯打怪升级]|r 记录失败: " .. tostring(msg))
            end
        end
    elseif cmd == "mobskip" or cmd == "skipmob" then
        if IL.Core and IL.Core.SkipMob then
            if arg == "" or arg == "list" then
                local list = IL.Core.ListSkipped()
                if #list == 0 then
                    print("[纯打怪升级] 跳过名单为空")
                else
                    print(string.format("[纯打怪升级] 已跳过 %d 种怪", #list))
                    for i = 1, #list do print("  " .. i .. ". " .. IL.Clean(list[i])) end
                end
                print("  用法: /il mobskip 怪名  加入或取消  |  /il mobskip clear  全部清空")
            elseif arg == "clear" then
                IL.DB.mobSkip = {}
                IL.Core.ClearMobCache()
                print("[纯打怪升级] 跳过名单已清空.")
            else
                local nm = IL.Clean(arg)
                local on = not IL.Core.IsMobSkipped(nm)
                IL.Core.SkipMob(nm, on)
                if IL.HUD and IL.HUD.Refresh then pcall(IL.HUD.Refresh) end
                if IL.UI and IL.UI.RefreshMobPick then pcall(IL.UI.RefreshMobPick) end
                print(string.format("[纯打怪升级] %s %s", IL.Clean(nm),
                    on and "已加入跳过名单(推荐列表不再出现)" or "已从跳过名单移除"))
            end
        else
            print("[纯打怪升级] 路线模块未加载")
        end
    elseif cmd == "xpdebug" then
        print("|cff8fbad1[纯打怪升级]|r 经验/弹框链路诊断:")
        local reg = "未知"
        if type(f.IsEventRegistered) == "function" then
            local okR, r = pcall(function() return f:IsEventRegistered("PLAYER_XP_UPDATE") end)
            reg = okR and tostring(r == true) or "读取失败"
        end
        print("  PLAYER_XP_UPDATE 已注册: " .. reg)
        print("  击杀框开关 killAlert = " .. tostring(IL.DB and IL.DB.killAlert))
        local xi = IL.lastXPInfo
        if xi then
            print(string.format("  上次经验变化: %d 级 %d/%d, +%d(其中双倍 %d)",
                xi.level or 0, xi.curXP or 0, xi.maxXP or 0, xi.dXP or 0, xi.dRest or 0))
        else
            print("  尚未收到经验更新事件")
        end
        local ki = IL.lastKillInfo
        if ki then
            print(string.format("  上次结算: +%d -> 基础 %d, 计时=%s, 弹框开关=%s, 框可见=%s",
                ki.dXP or 0, ki.base or 0, tostring(ki.timing),
                tostring(ki.alertOn), tostring(ki.shown)))
        else
            print("  尚无经验结算")
        end
        if IL.KillAlert and IL.KillAlert.Debug then IL.KillAlert.Debug() end
    elseif cmd == "kadebug" then
        if IL.KillAlert and IL.KillAlert.Debug then IL.KillAlert.Debug()
        else print("[纯打怪升级] 击杀进度模块未加载") end
    elseif cmd == "kareset" then
        if IL.KillAlert and IL.KillAlert.ResetPos then IL.KillAlert.ResetPos() end
    elseif cmd == "killsecs" then
        local v = tonumber(arg)
        if not v then
            print("[纯打怪升级] 用法:/il killsecs 2(默认2秒,范围1-30;当前 " ..
                (IL.KillAlert and IL.KillAlert.GetDisplaySecs() or 2) .. " 秒)")
        else
            if IL.KillAlert then IL.KillAlert.SetDisplaySecs(v)
            else IL.DB.killAlertSecs = v end
        end
    elseif cmd == "killpos" then
        if IL.KillAlert then IL.KillAlert.ResetPos()
        else print("[纯打怪升级] 击杀进度模块未加载") end
    elseif cmd == "killtest" then
        if IL.KillAlert then
            IL.KillAlert.Apply(); IL.KillAlert.OnKill(150, 4.2)
            print("[纯打怪升级] 击杀弹窗测试 · 1 只 · 4.2 秒")
        else print("[纯打怪升级] 击杀进度模块未加载") end
    elseif cmd == "targetwin" then
        if IL.TargetFrame then IL.TargetFrame.Toggle()
        else print("[纯打怪升级] 目标窗口模块未加载") end
    elseif cmd == "targetsize" then
        local v = tonumber(arg)
        if not v then
            print("[纯打怪升级] 用法:/il targetsize 1.2(0.6-2.5;当前 " ..
                tostring(IL.DB.targetScale) .. ")")
        elseif IL.TargetFrame then
            IL.TargetFrame.SetScale(v)
        end
    elseif cmd == "targetfont" then
        local v = tonumber(arg)
        if not v then
            print("[纯打怪升级] 用法:/il targetfont 1.2(0.6-2.5;当前 " ..
                tostring(IL.DB.targetFontScale) .. ")")
        elseif IL.TargetFrame then
            IL.TargetFrame.SetFontScale(v)
        end
    elseif cmd == "arrowsize" then
        local v = tonumber(arg)
        if not v then
            print("[纯打怪升级] 用法:/il arrowsize 1.2(0.5-2.5;当前 " ..
                tostring(IL.DB.arrowScale) .. ")")
        elseif IL.Nav then
            IL.Nav.SetArrowScale(v)
        end
    elseif cmd == "arrowfont" then
        local v = tonumber(arg)
        if not v then
            print("[纯打怪升级] 用法:/il arrowfont 1.2(0.6-2.5;当前 " ..
                tostring(IL.DB.arrowFontScale) .. ")")
        elseif IL.Nav then
            IL.Nav.SetArrowFontScale(v)
        end
    elseif cmd == "target" then
        local state = IL.Core.GetPlayerState()
        local seg = state and IL.Core.GetActiveRoute(state.level, IL.DB.faction, IL.DB)
        if seg then
            local step = IL.Nav and IL.Nav.GetAutoStep and IL.Nav.GetAutoStep() or 1
            local p = IL.Nav.GetPoint(seg, step, IL.DB.faction)
            print(string.format("|cffadd6e6[纯打怪升级] 当前目标|r:区域 %s | %d-%d 级 | 目标怪 %s | 坐标 %.1f,%.1f",
                seg.map or "?", seg.minL, seg.maxL, seg.mob or "?",
                p and p.x or 0, p and p.y or 0))
        else
            print("[纯打怪升级] 当前等级暂无路线目标")
        end
    elseif cmd == "clear" then
        IL.Core.ResetSamples(); print("[纯打怪升级] 已清空自动学习样本"); IL.UI.Refresh()
    elseif cmd == "times" or cmd == "time" then
        if IL.Leveling then IL.Leveling.PrintTimes()
        else print("[纯打怪升级] 计时模块未加载") end
    elseif cmd == "skills" or cmd == "skill" then
        if IL.Leveling then IL.Leveling.PrintSkills(tonumber(arg))
        else print("[纯打怪升级] 技能提醒模块未加载") end
    elseif cmd == "announce" then
        if IL.Leveling then IL.Leveling.ToggleAnnounce()
        else print("[纯打怪升级] 通报模块未加载") end
    elseif cmd == "help" then
        local lines = arg == "all" and HELP_ALL or HELP
        for _, line in ipairs(lines) do print(line) end
    else
        print("[纯打怪升级] 未知命令 · /il help")
    end
end

-- ============================================================
-- 最后一步:启动事件注册
--   放在文件末尾,确保 HandleEvent / 命令 / 各模块都已就绪;
--   战斗中加载会定时重试,成功后自动补 ADDON_LOADED / PLAYER_LOGIN.
-- ============================================================
-- 延迟一点点再启动:主 chunk 执行期间客户端可能锁死 RegisterEvent,
-- 让出一帧后加载限制通常已解除,能再少一次无谓的报错.
if C_Timer and C_Timer.After then
    C_Timer.After(0.1, DoRegister)
else
    DoRegister()
end

-- 诊断:打印每个事件的注册状态(哪些被本客户端禁用了)
function IL.RegDebug()
    print("|cff8fbad1[纯打怪升级]|r 事件注册状态(本客户端):")
    local all = {}
    for i = 1, #EVENTS do all[#all + 1] = EVENTS[i] end
    for i = 1, #OPTIONAL_EVENTS do all[#all + 1] = OPTIONAL_EVENTS[i] end
    for i = 1, #all do
        local e = all[i]
        local txt
        if IL.regFailed[e] then
            txt = "|cffd15e58被客户端禁用|r"
        elseif type(f.IsEventRegistered) == "function" then
            local ok, r = pcall(function() return f:IsEventRegistered(e) end)
            txt = (ok and r == true) and "已注册" or "未注册"
        else
            txt = "已注册(假定)"
        end
        print(string.format("  %-32s %s", e, txt))
    end
    local n = 0
    for _ in pairs(IL.regFailed) do n = n + 1 end
    print(string.format("  注册失败 %d 个%s", n,
        n > 0 and " —— 相关功能会自动降级" or ""))
end

-- 调试入口:自动化测试 / 排查"注册被锁"时用
IL._DoRegister = DoRegister
IL._HandleEvent = HandleEvent
IL._RegisterRest = RegisterRest
MarkLoad("main")
IL._ResetRegister = function(resetModules)
    restDone = false
    gotAddonLoaded = false
    gotPlayerLogin = false
    retryCount = 0
    registerWarned = false
    if resetModules then modInited = false end
end
IL._IsModuleInited = function() return modInited end
IL._EventFrame = f
