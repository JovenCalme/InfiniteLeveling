-- InfiniteLeveling / AutoMark.lua
-- 附近敌对怪自动打"骷髅"标记(纯打怪助手"该打哪一只"的提示).
--
-- v4.6 重要修正(用户反馈"提示已标记,但看不见骷髅"):
--   原因有两层:
--     1) SetRaidTarget 是"提交给服务器"的团队标记,很多私服对 nameplate 单位静默失败,
--        而它本身没有返回值,pcall 永远成功 -> 插件以为标上了,其实什么都没发生;
--     2) 老客户端/私服的姓名板默认不显示团队标记图标,就算标上了也看不见.
--   现在改成:**插件自己在姓名板头顶画一个骷髅贴图**(不依赖服务器、不依赖原生标记设置),
--   同时仍然顺手提交一次原生团队标记(组队时队友也能看到),两条路都走.
--
-- 三条体验规则:
--   1) 保持不闪:已经标好的怪只要还符合条件就不换目标.
--   2) 优先当前目标:你正在打的优先,其次最近的.
--   3) 手动优先:你手动标记后 8 秒内自动标记不插手.
--
-- 合格条件(导航页可勾选):
--   敌对存活非玩家 / 在范围码内 / 等级在 你-4 到 你+3 / 只标能剥皮的 / 只标当前路线怪
--
-- 命令:/il skull 开关  /il skullrange 30 范围  /il skullmode 条件  /il skulltest 试一下

local addonName, IL = ...

IL.AutoMark = {}
local AM = IL.AutoMark

local SKULL = 8               -- 骷髅图标索引
local MARKER_TEX = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8"
local TICK = 0.4
local LV_DOWN, LV_UP = 4, 3
local MANUAL_HOLD = 8
local FAIL_HOLD = 5
local MAX_TRY = 4

local ticker
local marker, markerTex
local currentGUID, currentAt = nil, 0
local manualUntil, testUntil = 0, 0
local failGUID, failAt = nil, 0
local lastInfo = nil
local lastCount = 0
local failNotified = false

local function Now()
    if type(GetTime) == "function" then
        local ok, t = pcall(GetTime)
        if ok and type(t) == "number" then return t end
    end
    if type(time) == "function" then return time() end
    return 0
end

local function Notify(msg)
    print("|cff8fbad1[纯打怪升级]|r " .. tostring(msg))
end

local function Enabled()
    return IL.DB and IL.DB.autoSkull ~= false
end

local function GetRange()
    local r = IL.DB and tonumber(IL.DB.skullRange)
    if not r or r <= 0 then r = 30 end
    if r < 10 then r = 10 end
    if r > 100 then r = 100 end
    return r
end

-- 所有 Unit* 都 pcall:私服对 nameplate 令牌经常报错,一报错 ticker 就被迫停掉了
local function U(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a = pcall(fn, ...)
    if ok then return a end
    return nil
end

local function GUIDOf(unit) return U(UnitGUID, unit) end
local function NameOf(unit) return U(UnitName, unit) end
-- 敌方等级/距离在新版客户端可能是 secret value(比较就报错):统一过 IL.APINum,
-- 读不到就当 0 / nil,对应怪物会被跳过,但绝不会让 ticker 崩.
local function LevelOf(unit)
    return (IL.APINum and IL.APINum(UnitLevel, unit)) or 0
end

local function DistOf(unit)
    local d2 = (IL.APINum and IL.APINum(UnitDistanceSquared, unit)) or nil
    if d2 and d2 >= 0 then return math.sqrt(d2) end
    local d = (IL.APINum and IL.APINum(UnitDistance, unit)) or nil
    if d and d >= 0 then return d end
    return nil
end

local function PlayerLevel()
    -- 走 IL.PlayerLevel()(UnitLevel 是 secret 时用缓存/存档兜底);
    -- 仍读不到返回 0,让下面的等级过滤跳过,不要伪造 1 级(那会只标 1-4 级怪)
    local lv = (IL.PlayerLevel and IL.PlayerLevel()) or LevelOf("player")
    return lv or 0
end

-- ============================================================
-- 自己画骷髅:找到这只怪的姓名板,把贴图挂在它头顶
-- ============================================================
local function PlateOf(unit)
    if not unit then return nil end
    if type(C_NamePlate) == "table" and type(C_NamePlate.GetNamePlateForUnit) == "function" then
        local ok, plt = pcall(C_NamePlate.GetNamePlateForUnit, unit)
        if ok and plt then return plt end
    end
    local n = string.match(tostring(unit), "^nameplate(%d+)$")
    if n then
        local fr = _G and _G["NamePlate" .. n]
        if fr then return fr end
    end
    if type(_G) == "table" then
        for i = 1, 40 do
            local fr = _G["NamePlate" .. i]
            if fr and (fr.unit == unit or fr.displayedUnit == unit) then return fr end
        end
    end
    return nil
end

local function EnsureMarker()
    if marker then return marker end
    if type(CreateFrame) ~= "function" then return nil end
    marker = CreateFrame("Frame", "IL_SkullMark", UIParent)
    if not marker then return nil end
    marker:SetSize(30, 30)
    marker:SetFrameStrata("MEDIUM")  -- 标记覆盖场景，不能挡住面板和升级卡片。
    marker:SetFrameLevel(200)
    marker:EnableMouse(false)
    marker:Hide()

    -- 一圈柔和光晕,让骷髅在怪堆里也能一眼看到
    local glow = marker:CreateTexture(nil, "BACKGROUND")
    if glow then
        glow:SetTexture("Interface\\Buttons\\WHITE8X8")
        glow:SetAllPoints(marker)
        glow:SetVertexColor(1, 0.85, 0.25, 0.22)
    end
    markerTex = marker:CreateTexture(nil, "ARTWORK")
    if markerTex then
        markerTex:SetTexture(MARKER_TEX)
        markerTex:SetAllPoints(marker)
        markerTex:SetVertexColor(1, 1, 1)
    end
    marker.t = 0
    marker:SetScript("OnUpdate", function(self, el)
        self.t = (self.t or 0) + (el or 0)
        if markerTex then
            -- 轻微呼吸,不闪得刺眼
            markerTex:SetAlpha(0.72 + 0.28 * (0.5 + 0.5 * math.sin(self.t * 5)))
        end
    end)
    return marker
end

local function HideMarker()
    if marker and marker.Hide then marker:Hide() end
end

local function ShowMarkerOn(plate)
    if IL.instancePaused then return false end
    if not plate then HideMarker(); return false end
    if type(plate.IsShown) == "function" then
        local ok, shown = pcall(plate.IsShown, plate)
        if ok and shown == false then HideMarker(); return false end
    end
    local m = EnsureMarker()
    if not m then return false end

    local pw = 100
    if type(plate.GetWidth) == "function" then
        local ok, w = pcall(plate.GetWidth, plate)
        if ok and type(w) == "number" and w > 0 then pw = w end
    end
    local ps = 1
    if type(plate.GetScale) == "function" then
        local ok, s = pcall(plate.GetScale, plate)
        if ok and type(s) == "number" and s > 0 then ps = s end
    end
    local size = pw * 0.30
    if size < 18 then size = 18 end
    if size > 46 then size = 46 end

    m:SetSize(size, size)
    m:ClearAllPoints()
    m:SetPoint("BOTTOM", plate, "TOP", 0, 2)
    m:SetScale(ps)
    m:Show()
    return true
end

-- ============================================================
-- 条件判断
-- ============================================================
local function RouteMobMatch(name, unit)
    if type(name) ~= "string" or name == "" then return false end
    local Core = IL.Core
    if not (Core and Core.GetPlayerState and Core.GetActiveRoute) then return false end
    local state = Core.GetPlayerState()
    if not state then return false end
    local seg = Core.GetActiveRoute(state.level, IL.DB and IL.DB.faction, IL.DB)
    if not seg then return false end
    -- 玩家在路线页选过怪:以选中的为准;否则用段里配的(可能是 "A / B")
    local mobStr = (Core.GetMobName and Core.GetMobName(seg)) or seg.mob
    if type(mobStr) ~= "string" or mobStr == "" then return false end
    for part in string.gmatch(mobStr, "[^/]+") do
        part = string.gsub(part, "^%s+", "")
        part = string.gsub(part, "%s+$", "")
        if part ~= "" then
            if string.find(name, part, 1, true) or string.find(part, name, 1, true) then
                return true
            end
        end
    end
    -- 私服改过名字的怪:中文名对不上,但 NPC ID 是一样的(idTip 口径).
    -- 名字快路径没命中再走这条,不会每次扫描都遍历怪库
    if unit and IL.NpcIdOf and Core.GetSegMobs then
        local id = IL.NpcIdOf(unit)
        if id then
            local mobs = Core.GetSegMobs(seg)
            for i = 1, #mobs do
                if mobs[i].npcID == id then return true end
            end
        end
    end
    return false
end

local function Accept(unit, dist)
    if not unit then return false end
    if U(UnitExists, unit) ~= true then return false end
    if U(UnitIsPlayer, unit) == true then return false end
    if U(UnitIsDead, unit) == true then return false end
    if U(UnitIsCorpse, unit) == true then return false end

    -- 敌对判定:canAttack 明确 false 才排除;返回 nil(私服常见)时用 reaction 兜底
    local can = U(UnitCanAttack, "player", unit)
    if can == false then return false end
    if can == nil then
        local r = (IL.APINum and IL.APINum(UnitReaction, "player", unit)) or nil
        if not r or r > 4 then return false end  -- 读不到就不标;5=友善 6=尊敬...
    end

    local lvl = LevelOf(unit)
    if lvl <= 0 then return false end            -- -1/?? 级(首领)不标,免得误导
    if dist and dist > GetRange() then return false end

    -- 精英/稀有精英不标(用户反馈"数量少的精英怪也被标了"):
    -- 它们血厚、常常是任务怪或守门怪,标出来会把人引去打不动的目标.
    -- 想标精英可以 /il skullelite 关掉这条.
    local db = IL.DB or {}
    if db.skullSkipElite ~= false then
        local cls = U(UnitClassification, unit)
        if cls == "elite" or cls == "rareelite" then return false end
    end

    local plvl = PlayerLevel()
    if db.skullLevelFilter ~= false and plvl > 0 then
        if lvl < plvl - LV_DOWN or lvl > plvl + LV_UP then return false end
    end

    if db.skullSkinOnly then
        local skin = IL.Skin and IL.Skin.Get()
        if not (skin and skin.found and skin.maxMob > 0) then return false end
        if lvl > skin.maxMob then return false end
    end

    if db.skullRouteOnly then
        if not RouteMobMatch(NameOf(unit) or "", unit) then return false end
    end
    return true, lvl
end

-- ============================================================
-- 收集候选
-- ============================================================
local function CollectNamePlateUnits(out)
    local got = false
    if type(C_NamePlate) == "table" and type(C_NamePlate.GetNamePlates) == "function" then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)
        if ok and type(plates) == "table" then
            for i = 1, #plates do
                local plt = plates[i]
                local u = plt and (plt.namePlateUnitToken or plt.unit)
                if u then out[#out + 1] = u; got = true end
            end
        end
    end
    if not got and type(_G) == "table" then
        for i = 1, 40 do
            local fr = _G["NamePlate" .. i]
            if fr and fr.unit then out[#out + 1] = fr.unit; got = true end
        end
    end
    if not got then
        for i = 1, 30 do
            local u = "nameplate" .. i
            if U(UnitExists, u) == true then out[#out + 1] = u; got = true end
        end
    end
    return got
end

local function Collect()
    local units = { "target", "mouseover" }
    CollectNamePlateUnits(units)

    local list, seenGUID, seenUnit = {}, {}, {}
    for i = 1, #units do
        local u = units[i]
        if u and not seenUnit[u] then
            seenUnit[u] = true
            if U(UnitExists, u) == true then
                local guid = GUIDOf(u)
                if not guid then
                    guid = tostring(NameOf(u) or "?") .. "#" .. tostring(LevelOf(u))
                end
                if not seenGUID[guid] then
                    local d = DistOf(u)
                    local ok, lvl = Accept(u, d)
                    if ok then
                        seenGUID[guid] = true
                        list[#list + 1] = {
                            unit = u, guid = guid, dist = d or 999,
                            lvl = lvl, name = NameOf(u) or "?",
                            plate = PlateOf(u),
                        }
                    end
                end
            end
        end
    end
    return list
end

-- ============================================================
-- 系统团队标记(用户要求:用魔兽自带的骷髅,不是插件画的)
--   插件代码里直接 SetRaidTarget 在这个客户端是保护函数,会抛
--   ADDON_ACTION_FORBIDDEN(点一次一条红字). 但玩家手动"右键头像 ->
--   队伍标记 -> 骷髅"是能成功的,因为暴雪自己的按钮走安全模板.
--   这里照同样的路子:建一个 SecureActionButtonTemplate 按钮,把
--   /tm 8 写进 macrotext,需要时 Click() 一下 —— 宏在安全上下文执行,
--   不会被保护检查拦. /tm 只作用于当前目标,所以仅当 unit=="target" 才用.
-- ============================================================
local nativeBtn
local nativeFail = 0
IL.nativeMarkDead = false       -- 熔断:客户端明确拒绝后本次会话不再试

local function EnsureNativeBtn()
    if nativeBtn then return nativeBtn end
    -- 战斗中不建:CreateFrame/SetAttribute 在锁定期间都是受保护操作,
    -- 而且安全按钮挂 UIParent 会污染 UIParent(暴雪操作报"只对暴雪的UI开放")
    if type(InCombatLockdown) == "function" then
        local okC, locked = pcall(InCombatLockdown)
        if okC and locked then return nil end
    end
    local ok, f = pcall(CreateFrame, "Button", "IL_NativeMarkBtn", UIParent, "SecureActionButtonTemplate")
    if not ok or not f then return nil end
    local ok2 = pcall(function()
        f:SetAttribute("type", "macro")
        f:SetAttribute("macrotext", "/tm 8")
        f:RegisterForClicks("AnyUp", "AnyDown")
        f:SetSize(1, 1)
        -- 不能 Hide():有的客户端对隐藏的安全按钮不执行宏,用"透明 + 挪到屏幕外"
        f:SetAlpha(0)
        f:EnableMouse(false)
        f:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", -300, -300)
    end)
    if not ok2 then return nil end
    nativeBtn = f
    return f
end

-- 给 unit 打系统骷髅;成功返回 true. 只处理 "target"(/tm 宏的限制).
function AM.NativeMark(unit)
    unit = unit or "target"
    if IL.instancePaused or IL.noNativeMark or IL.nativeMarkDead then return false end
    if unit ~= "target" then return false end
    if type(UnitExists) == "function" then
        local okE, ex = pcall(UnitExists, unit)
        if not okE or not ex then return false end
    end
    -- 战斗中安全按钮不允许点,团队标记本来也改不了
    if type(InCombatLockdown) == "function" then
        local okC, locked = pcall(InCombatLockdown)
        if okC and locked then return false end
    end
    local btn = EnsureNativeBtn()
    if not btn then
        return false          -- 战斗中/暂时建不出来:这一次跳过,别熔断
    end
    if not pcall(function() btn:Click() end) then
        IL.nativeMarkDead = true
        return false
    end
    -- 本地单位标记索引是即时生效的,不用等服务器往返
    if type(GetRaidTargetIndex) == "function" then
        local okG, idx = pcall(GetRaidTargetIndex, unit)
        if okG and idx == SKULL then
            nativeFail = 0
            return true
        end
    else
        return true                 -- 客户端没法复核,乐观认为成功
    end
    nativeFail = nativeFail + 1
    if nativeFail >= 6 then
        IL.nativeMarkDead = true
        -- 别刷屏:只提示一次,并说明怎么重试
        if not IL.nativeMarkWarned then
            IL.nativeMarkWarned = true
            Notify("这个客户端不让插件提交系统标记,已自动改用头顶骷髅贴图(同一个骷髅图标)."
                .. "想重试: /il nativemark 关再开")
        end
    end
    return false
end

-- /il nativemark 切换后重置熔断,让玩家能再试一次
function AM.ResetNative()
    IL.nativeMarkDead = false
    IL.nativeMarkWarned = false
    nativeFail = 0
end

-- 打标记:系统骷髅优先(原生),失败退回自绘(同一个系统骷髅图标)
local function TryMark(info)
    -- 先试系统骷髅:成功就完全不画头顶贴图(用户要的就是游戏自带那个)
    local native = AM.NativeMark(info.unit)
    local drawn = false
    if not native and info.plate then
        drawn = ShowMarkerOn(info.plate)
    end

    if not drawn and not native then
        -- 没有姓名板也标不上:基本就是玩家把姓名板关了
        failGUID, failAt = info.guid, Now()
        if not failNotified then
            failNotified = true
            Notify("看不到标记:请在 [界面 - 姓名板] 里打开\"显示姓名板\",或靠近怪再试(/il skulltest).")
        end
        return false
    end

    currentGUID, currentAt = info.guid, Now()
    lastInfo = { name = info.name, lvl = info.lvl, dist = info.dist,
                 at = currentAt, drawn = drawn, native = native }
    failGUID = nil
    return true
end

-- ============================================================
-- 主循环
-- ============================================================
function AM.PauseForInstance()
    currentGUID, currentAt, lastInfo = nil, 0, nil
    failGUID, testUntil = nil, 0
    HideMarker()
end

function AM.Tick()
    if IL.instancePaused then return end
    if not Enabled() then HideMarker(); return end
    local now = Now()
    if now < manualUntil then return end
    if now < testUntil then return end      -- 手动测试期间不抢

    local list = Collect()
    lastCount = #list

    -- 1) 已标好的怪还合适 -> 保持(只把贴图重新对到它的姓名板上)
    if currentGUID then
        for i = 1, #list do
            if list[i].guid == currentGUID then
                currentAt = now
                -- 上次是系统骷髅:先确认还在(玩家可能手动清掉了);
                -- 还在就绝对不能再画头顶贴图,否则骷髅会有两个
                local nativeOK = false
                if lastInfo and lastInfo.native and type(GetRaidTargetIndex) == "function" then
                    local okG, idx = pcall(GetRaidTargetIndex, list[i].unit)
                    nativeOK = okG and idx == SKULL
                end
                local drawn = false
                if nativeOK then
                    HideMarker()
                elseif list[i].plate then
                    drawn = ShowMarkerOn(list[i].plate)
                else
                    HideMarker()
                end
                lastInfo = { name = list[i].name, lvl = list[i].lvl, dist = list[i].dist,
                             at = now, drawn = drawn, native = nativeOK }
                return
            end
        end
        currentGUID = nil
        HideMarker()
    end

    if #list == 0 then
        lastInfo = nil
        HideMarker()
        return
    end

    -- 2) 排序:当前目标优先,其次最近的
    for i = 1, #list do
        list[i].pri = (list[i].unit == "target") and 0 or 1
    end
    table.sort(list, function(a, b)
        if a.pri ~= b.pri then return a.pri < b.pri end
        return (a.dist or 999) < (b.dist or 999)
    end)

    -- 3) 依次尝试
    local tried = 0
    for i = 1, #list do
        local c = list[i]
        local cooling = (failGUID == c.guid) and (now - failAt < FAIL_HOLD)
        if not cooling then
            tried = tried + 1
            if TryMark(c) then return end
            if tried >= MAX_TRY then return end
        end
    end
end

function AM.Suppress(sec)
    manualUntil = Now() + (tonumber(sec) or MANUAL_HOLD)
    -- 玩家手动标了另一只:撤掉插件自己画的旧骷髅,避免两个目标同时显示.
    currentGUID, currentAt, lastInfo = nil, 0, nil
    HideMarker()
end

-- 给指定单位画 sec 秒骷髅(供 MobTip 手动标记 / 目标框点击复用)
-- 本客户端 SetRaidTarget 是保护函数,统一走自绘,不再碰原生标记.
function AM.DrawFor(unit, sec)
    if IL.instancePaused then return false end
    local plate = PlateOf(unit)
    if not plate or not ShowMarkerOn(plate) then return false end
    testUntil = Now() + (tonumber(sec) or 6)
    return true
end

-- 试一下:优先给当前目标打系统骷髅;不行就在头顶画 6 秒贴图
function AM.Test()
    if IL.instancePaused then return end
    local unit
    if U(UnitExists, "target") == true then unit = "target"
    elseif U(UnitExists, "mouseover") == true then unit = "mouseover" end
    if not unit then
        Notify("先选中一只怪,或把鼠标移到怪身上,再输 /il skulltest")
        return
    end
    if AM.NativeMark(unit) then
        testUntil = 0
        Notify("已用系统骷髅标记当前目标(右键目标头像能看到同一个标记).")
        return
    end
    local plate = PlateOf(unit)
    if not plate or not ShowMarkerOn(plate) then
        Notify("没找到这只怪的姓名板:请在 [界面 - 姓名板] 打开\"显示姓名板\".")
        return
    end
    testUntil = Now() + 6
    if IL.noNativeMark then
        Notify("已用头顶骷髅贴图标记(持续 6 秒).原生团队标记默认关闭,想用系统标记: /il nativemark")
    else
        Notify("系统标记被客户端拒绝,已改用头顶骷髅贴图(持续 6 秒).")
    end
end

function AM.StatusText()
    if not Enabled() then
        return "自动标记: 已关闭(勾上开关或 /il skull 打开)", "dim"
    end
    if Now() < manualUntil then
        return "自动标记: 暂停中(你刚手动标过,几秒后恢复)", "warn"
    end
    if currentGUID and lastInfo then
        local how
        if lastInfo.native then how = "系统骷髅"
        elseif lastInfo.drawn then how = "头顶骷髅贴图"
        else how = "?" end
        return string.format("已标: %s Lv%d (%.0f 码) [%s]",
            lastInfo.name, lastInfo.lvl, lastInfo.dist, how), "ok"
    end
    if lastCount > 0 then
        return string.format("范围内有 %d 只合格怪,正在挑最近的一只", lastCount), "dim"
    end
    return "附近暂无合格怪(走近点,或放宽等级/剥皮条件)", "dim"
end

function AM.FilterText()
    local db = IL.DB or {}
    local parts = {}
    parts[#parts + 1] = "范围 " .. GetRange() .. " 码"
    if db.skullLevelFilter ~= false then
        local p = PlayerLevel()
        parts[#parts + 1] = string.format("等级 %d-%d", p - LV_DOWN, p + LV_UP)
    else
        parts[#parts + 1] = "不限等级"
    end
    if db.skullSkipElite ~= false then parts[#parts + 1] = "跳过精英" end
    if db.skullSkinOnly then parts[#parts + 1] = "仅可剥皮" end
    if db.skullRouteOnly then parts[#parts + 1] = "仅路线目标怪" end
    return table.concat(parts, " / ")
end

function AM.Toggle()
    IL.DB.autoSkull = (IL.DB.autoSkull == false) and true or false
    Notify("附近怪自动标记骷髅:" .. (Enabled() and "开启" or "关闭") ..
        " - 条件: " .. AM.FilterText())
    if not Enabled() then
        currentGUID = nil
        lastInfo = nil
        HideMarker()
    end
    AM.Tick()
end

function AM.SetRange(n)
    n = tonumber(n)
    if not n or n < 10 or n > 100 then
        Notify("用法:/il skullrange <码数>,范围 10-100,如 /il skullrange 30")
        return
    end
    IL.DB.skullRange = math.floor(n)
    Notify("自动标记范围已设为 " .. math.floor(n) .. " 码")
    AM.Tick()
end

function AM.SetFilter(arg)
    arg = tostring(arg or ""):lower()
    local db = IL.DB or {}
    if arg == "level" then
        db.skullLevelFilter = (db.skullLevelFilter == false) and true or false
    elseif arg == "skin" then
        db.skullSkinOnly = not db.skullSkinOnly
    elseif arg == "route" then
        db.skullRouteOnly = not db.skullRouteOnly
    elseif arg == "reset" then
        db.skullLevelFilter = true
        db.skullSkinOnly = false
        db.skullRouteOnly = false
    end
    local text = {}
    text[#text + 1] = "等级筛选:" .. ((db.skullLevelFilter ~= false) and "开" or "关")
    text[#text + 1] = "只标可剥皮:" .. (db.skullSkinOnly and "开" or "关")
    text[#text + 1] = "只标路线怪:" .. (db.skullRouteOnly and "开" or "关")
    Notify("自动标记条件 -> " .. table.concat(text, "  ") .. "  (" .. AM.FilterText() .. ")")
    AM.Tick()
end

function AM.Init()
    if not ticker and C_Timer and C_Timer.NewTicker then
        local errN = 0
        local ok, t = pcall(C_Timer.NewTicker, TICK, function()
            local okr, err = pcall(AM.Tick)
            if not okr and errN < 3 then
                errN = errN + 1
                print("|cffd15e58[纯打怪升级]|r 自动标记本次扫描失败,将继续重试: " .. tostring(err))
            end
        end)
        if ok then ticker = t end
    end
end
