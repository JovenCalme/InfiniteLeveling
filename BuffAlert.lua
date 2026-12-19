-- ============================================================
-- BuffAlert.lua —— 「城市祝福」提醒(40-59 级)
--
--   为什么要有:40 级以后每小时回主城吃一次祝福,加 10% 伤害/治疗,持续 1 小时。
--   忘了吃就等于白打,但玩家常常在野外想不起来。
--
--   两个阵营各一个 buff(本服 ID):
--     部落 → 酋长的祝福   16609   回奥格瑞玛
--     联盟 → 暴风城的力量 460939  回暴风城
--
--   规则:
--     * 40 级以下不提醒;60 级满级不用练级了,也不提醒
--     * 身上有 buff 时不提醒;buff 掉了/到期了,最多每小时提示一次
--     * 副本里不提醒(出不去,提示只会烦人)
--     * 可以用 /il buff 关掉(存 IL.DB.buffAlert),/il bufftest 立刻检查一次
--
--   另外还管「龙头 BUFF」:屠龙者的咆哮 22888(主城门口挂龙头,靠近就拿到,
--   2 小时 +140 攻强 / +10% 法术暴击). 规则:40-59 级、不在副本、没有 buff 时
--   提醒回主城,**每轮最多 3 次**(间隔 20 分钟);吃上 buff 后计数清零,
--   掉了还能再提醒 3 次. 开关 /il dragon(存 IL.DB.dragonAlert).
-- ============================================================
local addonName, IL = ...

local B = {}
IL.BuffAlert = B

local BUFFS = {
    Horde    = { id = 16609,  icon = 135759, name = "酋长的祝福",   city = "奥格瑞玛" },
    Alliance = { id = 460939, icon = 135763, name = "暴风城的力量", city = "暴风城" },
}
local CHECK_SEC = 60             -- 每 60 秒看一眼(很便宜,只有 buff 缺失才会计算间隔)
local REMIND_GAP = 3600          -- 同一轮最多每小时提示一次
local MIN_LEVEL = 40             -- 40 级起
local MAX_LEVEL = 59             -- 60 满级不用练级了,不再提醒

-- 龙头 BUFF:屠龙者的咆哮(主城门口挂龙头后靠近获得)
local DRAGON_ID = 22888
local DRAGON_NAME = "屠龙者的咆哮"
local DRAGON = {id=DRAGON_ID, name=DRAGON_NAME, icon=134153}
local DRAGON_GAP = 1200          -- 两次提醒间隔 20 分钟
local DRAGON_MAX = 3             -- 每轮最多提醒 3 次(用户要求)

local ticker
local lastAt          -- 上次提示的时间
local warnedOnce = false
local dragonCount = 0            -- 本轮已提醒次数(吃上 buff 后清零)
local dragonLastAt = nil         -- 上次提醒的时间

local function Notify(msg)
    print("|cff8fbad1[纯打怪升级]|r " .. tostring(msg))
end

local function Now()
    if type(GetTime) == "function" then
        local ok, t = pcall(GetTime)
        if ok then
            -- 本服可能把返回值标成 secret(type 仍是 number,但一比较就抛错),
            -- 必须过 IL.Num:否则 now <= 0 抛错被 pcall 吞掉 -> 提醒永久静默
            local n = IL.Num and IL.Num(t) or nil
            if n then return n end
            if type(t) == "number" and not (IL.IsSecret and IL.IsSecret(t)) then return t end
        end
    end
    if type(time) == "function" then
        local ok, t = pcall(time)
        if ok and type(t) == "number" then return t end
    end
    return 0
end

function B.Enabled()
    return not (IL.DB and IL.DB.buffAlert == false)
end

-- 当前阵营(优先用插件自己识别出来的,没识别到再问客户端)
local function Faction()
    local f = IL.DB and IL.DB.faction
    if f == "Horde" or f == "Alliance" then return f end
    if type(UnitFactionGroup) == "function" then
        local ok, g = pcall(UnitFactionGroup, "player")
        if ok and not IL.IsSecret(g) and (g == "Horde" or g == "Alliance") then return g end
    end
    return nil
end

-- 当前阵营该吃的那个祝福(nil = 阵营判不出来,不提醒)
local function MyBuff()
    return BUFFS[Faction() or ""]
end

local function PlayerLv()
    if IL.PlayerLevel then
        local ok, v = pcall(IL.PlayerLevel)
        if ok and tonumber(v) then return tonumber(v) end
    end
    if type(UnitLevel) == "function" then
        local ok, v = pcall(UnitLevel, "player")
        if ok and tonumber(v) then return tonumber(v) end
    end
    return nil
end

-- 副本/战场里不提醒:出不去,提示没意义
local function InInstance()
    if type(IsInInstance) == "function" then
        local ok, inside = pcall(IsInInstance)
        -- 有的客户端返回 1/"1" 而不是布尔:这三种都当"在副本",判不出来再走下面的兜底
        if ok and (inside == true or inside == 1 or inside == "1") then return true end
    end
    if type(GetInstanceInfo) == "function" then
        local ok, _, itype = pcall(GetInstanceInfo)
        if ok and type(itype) == "string" and itype ~= "none" and itype ~= "world" then
            return true
        end
    end
    return false
end

-- 提醒和 HUD 共用同一次查询的状态、图标和截止时间。受保护的字段不参与比较。
local function HasBuff(def)
    if not def then return false end
    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        local aura = IL.PublicValue(C_UnitAuras.GetPlayerAuraBySpellID, def.id)
        if type(aura) == "table" then
            return true, IL.Num(aura.icon), IL.Num(aura.expirationTime)
        end
        if aura == true then return true end
    end
    -- 旧客户端可能只有 UnitBuff，或只支持两个参数。
    for _, key in ipairs({"UnitAura", "UnitBuff"}) do
        local fn = _G[key]
        if type(fn) == "function" then
            for pass = 1, 2 do
                local found = false
                for i = 1, 40 do
                    local ok, name, icon, _, _, _, expires, _, _, _, id
                    if pass == 1 then
                        ok, name, icon, _, _, _, expires, _, _, _, id = pcall(fn, "player", i, "HELPFUL")
                    else
                        ok, name, icon, _, _, _, expires, _, _, _, id = pcall(fn, "player", i)
                    end
                    if not ok then break end
                    local hidden = IL.IsSecret(name)
                    if not hidden and not name and not IL.IsSecret(id) and not id then break end
                    found = true
                    if IL.Num(id) == def.id or (not hidden and name == def.name) then
                        return true, IL.Num(icon), IL.Num(expires)
                    end
                end
                if found then break end
            end
        end
    end
    return false
end

-- 展示与 40–59 级的回城提醒相互独立。图标来自无限服法术数据。
function B.HUDAura(index)
    local def
    if index == 1 then def = MyBuff() else def = DRAGON end
    if not def then return end
    local active, icon, expires = HasBuff(def)
    local remaining
    if active and expires and expires > 0 then
        local now = IL.APINum(GetTime)
        if now then
            remaining = math.ceil(expires - now)
            if remaining <= 0 then active, remaining = false, nil end
        end
    end
    return icon or def.icon, active, remaining
end

-- 检查一次;force=true 时忽略"每小时一次"的节流(给 /il bufftest 用)
function B.Check(force)
    if IL.instancePaused or not B.Enabled() or InInstance() then return false end
    local def = MyBuff()
    if not def then return false end
    local lv = PlayerLv()
    if not lv or lv < MIN_LEVEL or lv > MAX_LEVEL then return false end
    if HasBuff(def) then
        lastAt = nil                                    -- 吃上了就重置,下次掉了能立刻提示
        return false
    end
    local now = Now()
    -- 拿不到时间(GetTime/time 都被封)就别提示、也别记账:
    -- 否则 lastAt 恒为 0,节流整段失效,变成每 60 秒催一次
    if now <= 0 then return false end
    if lastAt and now < lastAt then lastAt = nil end        -- 时钟口径变了/回绕:丢掉旧值
    if not force and lastAt and (now - lastAt) < REMIND_GAP then
        return false
    end
    lastAt = now
    Notify(string.format("该回%s补「%s」了(40-59 级每小时一次,加 10%% 伤害)。"
        .. "不想被提醒: /il buff", def.city, def.name))
    return true
end

-- ============================================================
-- 龙头 BUFF「屠龙者的咆哮」22888
-- ============================================================
function B.DragonEnabled()
    return not (IL.DB and IL.DB.dragonAlert == false)
end

-- force=true 只给 /il dragontest 用:跳过次数/间隔,而且不计数
function B.DragonCheck(force)
    if IL.instancePaused or not B.DragonEnabled() or InInstance() then return false end
    local lv = PlayerLv()
    if not lv or lv < MIN_LEVEL or lv > MAX_LEVEL then return false end
    if HasBuff(DRAGON) then
        -- 吃上了:计数清零,下次掉了重新可以提醒 3 次
        dragonCount, dragonLastAt = 0, nil
        return false
    end
    local now = Now()
    if now <= 0 then return false end

    if force then
        local fac = Faction()
        local city = (fac == "Alliance") and "暴风城" or ((fac == "Horde") and "奥格瑞玛" or "主城")
        Notify(string.format("龙头 BUFF 测试:没有「%s」(%d),正式提醒会喊你回%s挂龙头的地方(每轮最多 %d 次)。",
            DRAGON_NAME, DRAGON_ID, city, DRAGON_MAX))
        return true
    end

    if dragonLastAt and now < dragonLastAt then dragonLastAt = nil end   -- 同上,防负差值
    if dragonCount >= DRAGON_MAX then return false end
    if dragonCount > 0 and dragonLastAt and (now - dragonLastAt) < DRAGON_GAP then
        return false
    end
    dragonCount = dragonCount + 1
    dragonLastAt = now
    local fac = Faction()
    local city = (fac == "Alliance") and "暴风城" or ((fac == "Horde") and "奥格瑞玛" or "主城")
    Notify(string.format("没有「%s」(龙头 BUFF %d):回%s挂龙头的地方站一下就有了(第 %d/%d 次提醒)。"
        .. "不想被提醒: /il dragon", DRAGON_NAME, DRAGON_ID, city, dragonCount, DRAGON_MAX))
    return true
end

function B.DragonToggle(v)
    IL.DB = IL.DB or {}
    if v == nil then v = not B.DragonEnabled() end
    IL.DB.dragonAlert = v and true or false
    if v then
        dragonCount, dragonLastAt = 0, nil
        Notify(string.format("龙头 BUFF 提醒:已开启(40-59 级,每轮最多 %d 次,间隔 %d 分钟;重载/重登后重置)",
            DRAGON_MAX, math.floor(DRAGON_GAP / 60)))
    else
        Notify("龙头 BUFF 提醒:已关闭(再开: /il dragon)")
    end
    return IL.DB.dragonAlert
end

function B.DragonStatus()
    local lv = PlayerLv() or 0
    local has = HasBuff(DRAGON)
    local why = ""
    if lv < MIN_LEVEL then why = "(未到 40 级,不提醒)"
    elseif lv > MAX_LEVEL then why = "(已满级,不提醒)" end
    return string.format("龙头 BUFF 提醒:%s  |  等级 %d%s  |  当前%s该 buff  |  本轮已提醒 %d/%d",
        B.DragonEnabled() and "开" or "关", lv, why, has and "有" or "没有",
        math.min(dragonCount, DRAGON_MAX), DRAGON_MAX)
end

function B.Toggle(v)
    IL.DB = IL.DB or {}
    if v == nil then v = not B.Enabled() end
    IL.DB.buffAlert = v and true or false
    if v then
        lastAt = nil
        Notify("城市祝福提醒:已开启(40-59 级,每小时最多提示一次)")
    else
        Notify("城市祝福提醒:已关闭(再开: /il buff)")
    end
    return IL.DB.buffAlert
end

function B.Status()
    local lv = PlayerLv() or 0
    local on = B.Enabled()
    local def = MyBuff()
    local has = HasBuff(def)
    local why = ""
    if lv < MIN_LEVEL then why = "(未到 40 级,不提醒)"
    elseif lv > MAX_LEVEL then why = "(已满级,不提醒)" end
    return string.format("城市祝福提醒:%s  |  %s  |  等级 %d%s  |  当前%s该 buff",
        on and "开" or "关", (def and def.name) or "阵营未识别", lv, why,
        has and "有" or "没有"), on
end

-- 由 PLAYER_LOGIN 调(不在加载阶段建 ticker)
function B.Init()
    if ticker then return end
    if not (C_Timer and C_Timer.NewTicker) then
        -- 没有 C_Timer 就整个功能哑掉,但 /il bufftest 还能用,容易让人以为"已开启"
        if not warnedOnce then
            warnedOnce = true
            Notify("本客户端没有 C_Timer,城市祝福提醒不可用(其他功能不受影响)")
        end
        return
    end
    ticker = C_Timer.NewTicker(CHECK_SEC, function()
        pcall(B.Check)
        pcall(B.DragonCheck)
    end)
end

function B.Stop()
    if ticker and ticker.Cancel then pcall(ticker.Cancel, ticker) end
    ticker = nil
    lastAt = nil
end
