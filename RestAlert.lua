-- InfiniteLeveling / RestAlert.lua
-- 帐篷休息提醒:当[资深冒险者的探险帐篷]冷却就绪(时间到),且角色身上
-- 既没有"精力充沛"也没有"强化休息"光环时,弹出屏幕大字框提醒 5 秒.
-- 数据(帐篷ID/buff ID)来自本服 DungeonsForever/CampWatch.lua 的实测值,
-- 已内嵌到本插件,运行时不依赖任何第三方插件.
-- 字体用客户端模板字体 + 缩放,避免方框乱码.

local addonName, IL = ...

IL.RestAlert = {}
local RA = IL.RestAlert

-- ===== 实测常量(无限服)=====
local TENT_ITEM   = 288185    -- 资深冒险者的探险帐篷(物品/玩具ID,用于检测CD)
local AURA_NEAR   = 1283391   -- 精力充沛/附近营地光环(HELPFUL)
local AURA_BOOST  = 1229451   -- 强化休息光环(HARMFUL 或 HELPFUL)
local CHECK_INTERVAL = 5      -- 每 5 秒检查一次
local SHOW_SECONDS   = 5      -- 弹框显示 5 秒

-- ===== 客户端兼容工具 =====
local Num               -- 前向声明:RestedLeft 在 Num 定义之前就要用
local nearName, boostName   -- 光环名缓存:HasBoostAura 里要读,必须声明在使用之前
-- 休息相关关键词 + 强化休息候选名 + 名字判定函数,都要在 HasBoostAura(l.82) 之前声明,
-- 否则 l.126 的 local 在它后面,HasBoostAura 读到的是全局 nil(踩过:整条判定静默失效)
-- 注意别放"疲劳/疲惫":原版深水有「疲劳」debuff,打怪时常驻,放进来会永久不提醒.
local REST_WORDS = { "休息", "精力", "帐篷", "筋疲力尽" }
local BOOST_NAMES = { "强化休息", "强化休息中", "强化休息效果", "休息强化" }
local RestNameHit
local function Sealed(v)
    if type(issecretvalue) ~= "function" then return false end
    local ok, s = pcall(issecretvalue, v)
    return ok and s == true
end

-- 取法术名(用于按名字兜底判定光环)
local function SpellName(id)
    local f = C_Spell and C_Spell.GetSpellInfo
    if f then
        local ok, si = pcall(f, id)
        if ok and type(si) == "table" and si.name and not Sealed(si.name) then
            return si.name
        end
    end
    if type(GetSpellInfo) == "function" then
        local ok, nm = pcall(GetSpellInfo, id)
        if ok and type(nm) == "string" then return nm end
    end
    return nil
end

-- 检测玩家是否有某光环(ID 或名字),同时查 HELPFUL / HARMFUL
local function HasAura(unit, id, name)
    -- 优先 C_UnitAuras(此客户端可用)
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        for _, bucket in ipairs({ "HELPFUL", "HARMFUL" }) do
            for i = 1, 40 do
                local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, bucket)
                if not ok or not a then break end
                local idHit = (not Sealed(a.spellId)) and a.spellId == id
                local nameHit = name and (not Sealed(a.name)) and a.name == name
                if idHit or nameHit then return true end
            end
        end
    end
    -- 老 API 兜底:UnitAura(unit, index, filter)
    --   坑:spellId 是第 **10** 个返回值,以前多写了一个下划线(读到第 11 个),
    --   所以按 ID 判定从来没生效过,只能靠名字;名字读不到时就不提醒 -> 玩家以为"没生效"
    if type(UnitAura) == "function" then
        for _, filter in ipairs({ "HELPFUL", "HARMFUL" }) do
            for i = 1, 40 do
                local ok, nm, _, _, _, _, _, _, _, _, sid = pcall(UnitAura, unit, i, filter)
                -- 名字和 spellId 都读不到才算到头(有的客户端名字是 secret/nil)
                if not ok or (not nm and not sid) then break end
                local sidN = Num(sid)
                if (sidN and sidN == id) or (name and not Sealed(nm) and nm == name) then
                    return true
                end
            end
        end
    end
    return false
end

-- 「强化休息」这条 debuff 的 ID 固定是 **1229451**(AURA_BOOST):
--   ID 是唯一权威,名字只作兜底(本服可能读不到名字,或者叫法和客户端不一样).
--   把能用的接口都试一遍:
--   ① C_UnitAuras.GetPlayerAuraBySpellID(按 ID 直查,最稳)
--   ② C_UnitAuras.GetAuraDataBySpellID(新 API,按 ID 取光环数据)
--   ③ C_UnitAuras.GetAuraDataByIndex(HELPFUL/HARMFUL 两个桶里比 spellId)
--   ④ UnitAura / UnitDebuff / UnitBuff(第 10 个返回值才是 spellId)
local function HasBoostAura()
    local id = AURA_BOOST
    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        local ok, a = pcall(C_UnitAuras.GetPlayerAuraBySpellID, id)
        -- 只认 table/true:本服 shim 可能返回 false,把它当"有"会让提醒永久失效
        if ok and (type(a) == "table" or a == true) then return true end
    end
    if C_UnitAuras and C_UnitAuras.GetAuraDataBySpellID then
        -- 这个函数不在暴雪正式 API 里(按 ID 取光环是 GetPlayerAuraBySpellID),
        -- 私服自己实现时参数顺序不统一:两种顺序都试.
        -- 关键:必须校验 spellId —— 有的 shim 对"没命中"返回空表 {},
        -- 光看 type(a)=="table" 会把"没有"当成"有",提醒就永久静默了.
        local ok, a = pcall(C_UnitAuras.GetAuraDataBySpellID, "player", id)
        if not (ok and type(a) == "table") then
            ok, a = pcall(C_UnitAuras.GetAuraDataBySpellID, id, "player")
        end
        if ok and type(a) == "table" then
            local sidA = Num(a.spellId)
            if sidA == id then return true end
            -- 个别实现只给 name 不给 spellId:名字对上也算
            if sidA == nil and type(a.name) == "string" and not Sealed(a.name)
                and (a.name == boostName or RestNameHit(a.name)) then
                return true
            end
        end
    end
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        for _, bucket in ipairs({ "HELPFUL", "HARMFUL" }) do
            for i = 1, 40 do
                local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, bucket)
                if not ok or not a then break end
                local sid = Num(a.spellId)
                if (sid and sid == id) or (type(a.name) == "string" and not Sealed(a.name)
                    and (a.name == boostName or RestNameHit(a.name))) then
                    return true
                end
            end
        end
    end
    for _, gname in ipairs({ "UnitAura", "UnitDebuff", "UnitBuff" }) do
        local fn = _G[gname]
        if type(fn) == "function" then
            for _, filter in ipairs({ "HARMFUL", "HELPFUL" }) do
                for i = 1, 40 do
                    local ok, nm, _, _, _, _, _, _, _, _, sidd = pcall(fn, "player", i, filter)
                    if not ok then break end
                    -- 名字和 spellId 都读不到才算遍历到头:
                    --   有的客户端把名字标成 secret/nil,但 spellId 还能读 ——
                    --   只看名字会提前 break,把后面的 1229451 漏掉
                    if not nm and not sidd then break end
                    local sid = Num(sidd)
                    if (sid and sid == id)
                        or (type(nm) == "string" and not Sealed(nm)
                            and (nm == boostName or RestNameHit(nm))) then
                        return true
                    end
                end
            end
        end
    end
    return false
end
RA._HasBoostAura = HasBoostAura

-- 兜底:玩家身上有"休息/精力/帐篷"相关光环(不管 ID 对不对)就不提醒.
--   本服帐篷相关的 buff/debuff 不止一个 ID(用户反馈"有 debuff 的时候还在一直提示"),
--   靠名字关键词判断比死认 ID 稳.
local function RestNameHitImpl(nm)
    if type(nm) ~= "string" or Sealed(nm) then return false end
    for i = 1, #REST_WORDS do
        if string.find(nm, REST_WORDS[i], 1, true) then return true end
    end
    return false
end
RestNameHit = RestNameHitImpl
RA._RestNameHit = RestNameHit

local function HasAnyRestAura()
    local read = false
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        read = true
        for _, bucket in ipairs({ "HELPFUL", "HARMFUL" }) do
            for i = 1, 40 do
                local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, bucket)
                if not ok or not a then break end
                if RestNameHit(a.name) then return true end
            end
        end
    end
    if type(UnitAura) == "function" then
        for _, filter in ipairs({ "HELPFUL", "HARMFUL" }) do
            for i = 1, 40 do
                local ok, nm = pcall(UnitAura, "player", i, filter)
                if not ok or not nm then break end
                if RestNameHit(nm) then return true end
            end
        end
    end
    return false, read
end

-- 经验条上有没有"精力充沛"(rested)的蓝条.
--   这是**角色属性**不是光环:帐篷/旅店休息攒的就是它,读 GetXPExhaustion 才准.
--   用户要求:已经有精力充沛时不要再提醒开帐篷.
local function RestedLeft()
    if type(GetXPExhaustion) ~= "function" then return nil end
    local ok, v = pcall(GetXPExhaustion)
    if not ok then return nil end
    return Num(v)
end

-- 帐篷冷却剩余秒数;0 表示就绪.无法判定时返回 nil
-- v4.6.1:新版客户端把冷却数值标成 secret value(type 仍是 number,但一比较就报错
-- "attempt to compare ... a secret number value"). 处理原则:
--   1) 布尔字段 isActive/isEnabled 不是 secret -> 优先用 isActive 判断在不在冷却;
--   2) 所有数值先过 Num(),secret 一律丢弃,绝不进入比较/算术;
--   3) 全都判不了就返回 nil,Check 里直接跳过,宁可少提醒也不报错.
Num = function(v)
    if type(v) ~= "number" then return nil end
    if Sealed(v) then return nil end
    return v
end

local function NowSec()
    local t = (type(GetTime) == "function") and GetTime() or 0
    return Num(t) or 0
end

-- 把冷却表统一成"剩余秒数":0=就绪 / >0=还在冷却 / nil=判定不了
local function LeftFromInfo(cd)
    if type(cd) ~= "table" then return nil end
    if cd.isEnabled == false then return nil end
    -- 1) isActive 是普通布尔:false 直接就是"不在冷却"
    local act = cd.isActive
    if type(act) == "boolean" and not Sealed(act) then
        if act == false then return 0 end
        -- 在冷却中:能算出秒数就算,算不出给个 >0 的占位(只要不为 0 就不会误提醒)
        local st, du = Num(cd.startTime or cd.start), Num(cd.duration)
        if st and du and du > 0 then
            local left = st + du - NowSec()
            if left < 0 then left = 0 end
            return left
        end
        return 1
    end
    -- 2) 没有 isActive:退回数值,secret 就判定不了
    local st, du = Num(cd.startTime or cd.start), Num(cd.duration)
    if not st or not du then return nil end
    if du > 0 then
        local left = st + du - NowSec()
        if left < 0 then left = 0 end
        return left
    end
    return 0
end

local function TentCooldownLeft()
    -- 1) C_Item.GetItemCooldown:有"表"和"多返回值"两种形态
    if C_Item and C_Item.GetItemCooldown then
        local ok, a, b, enabled = pcall(C_Item.GetItemCooldown, TENT_ITEM)
        -- enable=0 通常表示"这件物品不在身上/没有冷却数据",只是这一支不可用,
        -- 不能 return:后面第 3/4 支(物品法术 CD / GetSpellCooldown)往往才是能用的那条
        if ok and not (enabled == 0 or enabled == false) then
            if type(a) == "table" then
                local r = LeftFromInfo(a)
                if r ~= nil then return r end
            else
                -- a=startTime, b=duration
                local st, du = Num(a), Num(b)
                if st and du then
                    if du > 0 then
                        local left = st + du - NowSec()
                        if left < 0 then left = 0 end
                        return left
                    end
                    return 0
                end
            end
        end
    end
    -- 2) 老 API:GetItemCooldown(item) -> start, duration, enable
    if type(GetItemCooldown) == "function" then
        local ok, st, du, enabled = pcall(GetItemCooldown, TENT_ITEM)
        if ok and not (enabled == 0 or enabled == false) then
            st, du = Num(st), Num(du)
            if st and du then
                if du > 0 then
                    local left = st + du - NowSec()
                    if left < 0 then left = 0 end
                    return left
                end
                return 0
            end
        end
    end
    -- 3) 物品法术 CD(报错就出在这一支)
    local sid
    if C_Item and C_Item.GetItemSpell then
        local ok, _, id = pcall(C_Item.GetItemSpell, TENT_ITEM)
        if ok and not Sealed(id) then sid = id end
    end
    if sid and C_Spell and C_Spell.GetSpellCooldown then
        local ok, cd = pcall(C_Spell.GetSpellCooldown, sid)
        if ok then
            local r = LeftFromInfo(cd)
            if r ~= nil then return r end
        end
    end
    -- 4) 老 GetSpellCooldown(spellID) -> start, duration, enable
    if sid and type(GetSpellCooldown) == "function" then
        local ok, st, du, enabled = pcall(GetSpellCooldown, sid)
        if ok and not (enabled == 0 or enabled == false) then
            st, du = Num(st), Num(du)
            if st and du then
                if du > 0 then
                    local left = st + du - NowSec()
                    if left < 0 then left = 0 end
                    return left
                end
                return 0
            end
        end
    end
    return nil
end

-- 角色是否有帐篷(玩具或背包物品);拿不到就当作有(避免该功能失效)
local function HasTent()
    if type(PlayerHasToy) == "function" then
        local ok, has = pcall(PlayerHasToy, TENT_ITEM)
        if ok and has == true then return true end
    end
    local explicitEmpty = false
    if C_Item and C_Item.GetItemCount then
        local ok, n = pcall(C_Item.GetItemCount, TENT_ITEM)
        n = ok and Num(n) or nil
        if n then
            if n > 0 then return true end
            explicitEmpty = true
        end
    end
    if type(GetItemCount) == "function" then
        local ok, n = pcall(GetItemCount, TENT_ITEM)
        n = ok and Num(n) or nil
        if n then
            if n > 0 then return true end
            explicitEmpty = true
        end
    end
    if explicitEmpty then return false end
    return nil  -- 接口不可用,无法判定
end
RA.HasTent = HasTent

-- ===== 屏幕大字提醒框(自绘,5 秒)=====
local alertFrame, alertTimer

local function EnsureFrame()
    if alertFrame then return end
    alertFrame = CreateFrame("Frame", "IL_RestAlert", UIParent)
    alertFrame:SetFrameStrata("HIGH")
    alertFrame:SetToplevel(true)
    alertFrame:SetSize(350, 100)
    alertFrame:SetPoint("TOP", 0, -220)
    alertFrame:SetMovable(true)
    alertFrame:EnableMouse(true)
    IL.BindWindowPosition(alertFrame, "restAlertPos")

    local bg = alertFrame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(alertFrame)
    local T = IL.Theme
    bg:SetColorTexture(T.bg[1], T.bg[2], T.bg[3], T.bg[4])
    local bd = alertFrame:CreateTexture(nil, "BORDER")
    bd:SetAllPoints(alertFrame)
    bd:SetColorTexture(T.border[1], T.border[2], T.border[3], T.border[4])
    local inner = alertFrame:CreateTexture(nil, "ARTWORK")
    inner:SetPoint("TOPLEFT", 3, -3)
    inner:SetPoint("BOTTOMRIGHT", -3, 3)
    inner:SetColorTexture(T.bg2[1], T.bg2[2], T.bg2[3], T.bg2[4])

    local function Text(key, size, r, g, b, y, font)
        local f = alertFrame:CreateFontString(nil, "OVERLAY", font or "GameFontNormal")
        f:SetPoint("TOPLEFT", 16, y)
        f:SetPoint("TOPRIGHT", -16, y)
        f:SetJustifyH("CENTER")
        f:SetWordWrap(true)
        f:SetTextColor(r, g, b)
        IL.SetFont(f, size or 12, "OUTLINE")
        alertFrame[key] = f
        return f
    end

    Text("head", 18, T.title[1], T.title[2], T.title[3], -12):SetText("休息提醒")
    Text("msg1", 14, T.hilite[1], T.hilite[2], T.hilite[3], -41):SetText("使用「资深冒险者的探险帐篷」")
    Text("hint", 12, T.text[1], T.text[2], T.text[3], -68):SetText("获得休息增益后自动关闭")

    local close = IL.CloseButton(alertFrame, true)
    close:SetSize(22, 22)
    close:SetPoint("TOPRIGHT", -2, -2)
    close:SetScript("OnClick", function() alertFrame:Hide() end)
    alertFrame:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" then self:Hide() end
    end)
    alertFrame:Hide()
end

local function ShowAlert()
    if IL.instancePaused then return end
    EnsureFrame()
    alertFrame:Show()
    IL.FadeIn(alertFrame)
    if alertTimer then alertTimer:Cancel() end
    alertTimer = C_Timer.NewTimer(SHOW_SECONDS, function()
        if alertFrame then alertFrame:Hide() end
        alertTimer = nil
    end)
end

function RA.PauseForInstance()
    if alertTimer then alertTimer:Cancel(); alertTimer = nil end
    if alertFrame then alertFrame:Hide() end
end

function RA.Test()
    if IL.instancePaused then return end
    ShowAlert()
    print("[纯打怪升级] 帐篷休息提醒:测试弹框(显示 5 秒)")
end

-- ===== 检查逻辑 =====
local ticker
local lastAlertTime = 0        -- 上次弹框的游戏时间,用于防抖
-- 玩家反馈"太频繁":以前 120 秒就再弹一次,一直不理就一直弹.
-- 现在:本轮就绪后立刻提示一次,之后最多每 10 分钟提一次.
local REALERT_COOLDOWN = 600
local announced = false        -- 这一轮(帐篷冷却就绪后)是否已经提示过
local announceCount = 0        -- 本轮已经提示过几次(用来逐次拉长间隔)
local lastTentUse = 0          -- 上次观察到"帐篷刚进入冷却"的时刻(= 玩家刚用过帐篷)
local lastCdLeft = nil         -- 上一次读到的冷却剩余,用来发现 0 -> >0 的变化
-- 帐篷用完之后这段时间一律不提醒:
--   强化休息 debuff 的持续时间通常比帐篷 CD 长,CD 就绪时 debuff 往往还在,
--   此时玩家根本吃不了 —— 而本服的光环名字/spellId 都可能读不到(secret),
--   检测不到就只能靠"刚用过帐篷"这个事实来静默.
local TENT_QUIET = 2700        -- 45 分钟

-- 清掉"本轮已提示过"的标记(诊断/测试用;正常游戏不用管)
--   必须放在 announced / lastAlertTime 的 local 声明之后:写在前面会变成两个全局变量,
--   重置不了真实状态(mock2 里"同一轮不再反复弹"这条测试就是靠它)
function RA.Reset()
    announced = false
    lastAlertTime = 0
end

local function IsEnabled()
    return IL.DB and IL.DB.restAlert ~= false
end

-- 满级(60):不再需要练级,也就不需要提醒吃帐篷
local function IsMaxLevel()
    local lv = (IL.PlayerLevel and IL.PlayerLevel()) or nil
    return (lv and lv >= 60) and true or false
end

-- 副本/战场/竞技场里一律不提醒(玩家反馈:副本里也一直弹,很烦)
--   野外 IsInInstance() 返回 false,"none";副本里 true + "party"/"raid"/"pvp"/"arena"
local function InInstance()
    if type(IsInInstance) == "function" then
        local ok, inside = pcall(IsInInstance)
        if ok then
            if inside == true then return true end
            return false            -- 明确知道不在副本,不用再问第二个接口
        end
    end
    if type(GetInstanceInfo) == "function" then
        local ok, _, itype = pcall(GetInstanceInfo)
        if ok and type(itype) == "string" and itype ~= "none" and itype ~= "world" then
            return true
        end
    end
    return false
end

-- 暴露成 RA.Check:便于 /il restcheck 诊断和自动化测试(原来只有 ticker 内部能调)
-- 墙钟(秒).手动静默要跨会话:GetTime 是客户端运行时长,重启后归零,
--   存 GetTime 会让"静默到 37200"在第二天变成"静默一整天".
local function WallSec()
    if type(time) == "function" then
        local ok, t = pcall(time)
        if ok and type(t) == "number" then return t end
    end
    return 0
end
RA._WallSec = WallSec

-- 手动静默:min 分钟后才可能再提醒(/il restpause [分钟],默认 120)
function RA.Pause(min)
    IL.DB = IL.DB or {}
    min = tonumber(min) or 120
    if min <= 0 then
        IL.DB.restPauseUntil = nil
        announced = false
        announceCount = 0
        return 0
    end
    local w = WallSec()
    if w <= 0 then
        -- 取不到系统时间就算不出"到什么时候":别假装成功(Check 里的门槛会把它丢掉)
        print("[纯打怪升级] 本客户端取不到系统时间,手动静默不可用")
        return 0
    end
    IL.DB.restPauseUntil = w + min * 60
    return min
end

function RA.Check()
    if IL.instancePaused or not IsEnabled() then return end
    if IsMaxLevel() then announced = false; return end      -- 满级:不用练级,不用提醒
    if InInstance() then announced = false; return end      -- 副本/战场:别打扰
    -- 0) 先读冷却(放在所有 early return 之前):
    --    满级/副本/身上有 debuff 时也会先把"刚用过帐篷"记下来 ——
    --    否则等 debuff 消失后第一次 Check 会把当时的 CD 当成"刚用",白静默 45 分钟.
    local left = TentCooldownLeft()
    if left ~= nil then
        -- 只认真正的 0 -> >0(刚使用);首次读到 >0(重载/小退)不算
        if left > 0 and lastCdLeft == 0 then
            lastTentUse = NowSec()
            -- 墙钟也存一份:重载/重登后 debuff 可能还在,内存变量会归零
            local w = WallSec()
            if w > 0 and IL.DB then IL.DB.lastTentWall = w end
        end
        lastCdLeft = left
    end

    if type(UnitIsDeadOrGhost) == "function" then
        local ok, dead = pcall(UnitIsDeadOrGhost, "player")
        if ok and dead then return end
    end

    -- 1) 身上有「强化休息」debuff(1229451):已经在休息/已加成,任何情况都不提醒
    --    名字取不到时用内置候选名(BOOST_NAMES),别再靠 SpellName 单点
    boostName = boostName or SpellName(AURA_BOOST)
    if HasBoostAura() then return end
    for i = 1, #BOOST_NAMES do
        if HasAura("player", AURA_BOOST, BOOST_NAMES[i]) then return end
    end

    -- 1.5) 刚用过帐篷:强化休息 debuff 一般比 CD 长,这段时间吃不了,不提醒
    --      (内存 + 墙钟两份:重载/重登后墙钟那份继续生效)
    if lastTentUse > 0 and (NowSec() - lastTentUse) < TENT_QUIET then return end
    local tw = IL.DB and tonumber(IL.DB.lastTentWall) or nil
    if tw and tw > 1000000000 and WallSec() > 0 and (WallSec() - tw) < TENT_QUIET then return end
    -- 1.6) 玩家手动静默(/il restpause [分钟]);只认墙钟量级,旧 GetTime 值直接丢弃
    local pauseUntil = IL.DB and tonumber(IL.DB.restPauseUntil) or nil
    if pauseUntil and pauseUntil > 1000000000 and WallSec() < pauseUntil then return end

    if left == nil then return end          -- 判定不了就不打扰
    if left > 0 then
        -- 帐篷还在冷却:状态重置,下次就绪可再提醒
        announced = false
        announceCount = 0
        return
    end

    -- 2) 有两层 buff 中任意一个:说明已经在休息/已加成,不提醒
    nearName = nearName or SpellName(AURA_NEAR)
    boostName = boostName or SpellName(AURA_BOOST)
    local hasNear   = HasAura("player", AURA_NEAR, nearName)
    local hasBoost  = HasAura("player", AURA_BOOST, boostName)
    if hasNear or hasBoost then return end
    -- 2.5) 兜底:名字里带"休息/精力/帐篷/筋疲力尽"的光环,一律当成已在休息
    if HasAnyRestAura() then return end

    -- 2.6) 经验条上有"精力充沛"(rested 蓝条):说明帐篷/旅店效果还在,不用再开帐篷.
    --      这是角色属性,不是光环 —— 只查光环会漏(用户反馈过)
    local rested = RestedLeft()
    if rested and rested > 0 then return end

    -- 3) 角色确实有帐篷(未知则放行,避免误判导致不提醒)
    local tent = HasTent()
    if tent == false then return end

    -- 4) 防抖:本轮刚就绪时立刻提示一次;玩家不理的话,间隔逐次拉长(10/20/30/40 分钟).
    --    为什么要拉长:身上有强化休息时玩家根本吃不了,固定 10 分钟一次就是纯骚扰.
    local now = NowSec()
    if announced then
        local gap = REALERT_COOLDOWN * math.max(1, math.min(announceCount, 4))
        if (now - lastAlertTime) < gap then return end
    end
    announced = true
    announceCount = announceCount + 1
    lastAlertTime = now
    ShowAlert()
    print("|cffcca154[纯打怪升级] 帐篷时间到了,可以休息了:请打开[资深冒险者的探险帐篷]|r"
        .. "|cff9a9a9a (身上有强化休息 1229451 时不提醒)|r")
end

local raWarned = false

function RA.Init()
    if ticker then return end
    nearName = SpellName(AURA_NEAR)
    boostName = SpellName(AURA_BOOST)
    -- 外面再包一层 pcall:任何意外(含新版客户端的 secret value)都不能让 ticker 报错,
    -- 反复报错会被客户端把整个插件禁用.出错只提示一次,不影响其它功能.
    ticker = C_Timer.NewTicker(CHECK_INTERVAL, function()
        local ok = pcall(RA.Check)
        if not ok and not raWarned then
            raWarned = true
            print("|cffcca154[纯打怪升级]|r 帐篷提醒读取冷却时遇到客户端保护数值,已自动跳过;"
                .. "输 /il restcheck 可查看诊断.")
        end
    end)
end

-- 诊断:把每个冷却接口的返回原样打出来(secret 会标成 secret),方便排查
function RA.Diag()
    print("|cff8fbad1[纯打怪升级]|r 帐篷冷却读取诊断(帐篷物品 " .. TENT_ITEM .. "):")
    local function F(t, k)
        local v = t[k]
        if v == nil then return k .. "=nil" end
        if Sealed(v) then return k .. "=secret" end
        if type(v) == "number" then return string.format("%s=%.1f", k, v) end
        return k .. "=" .. tostring(v)
    end

    if C_Item and C_Item.GetItemCooldown then
        local ok, a, b = pcall(C_Item.GetItemCooldown, TENT_ITEM)
        if ok and type(a) == "table" then
            print("  C_Item.GetItemCooldown(表): " .. F(a, "isActive") .. "  "
                .. F(a, "startTime") .. "  " .. F(a, "duration"))
        elseif ok then
            local sa = Sealed(a) and "secret" or tostring(a)
            local sb = Sealed(b) and "secret" or tostring(b)
            print("  C_Item.GetItemCooldown(多值): start=" .. sa .. "  duration=" .. sb)
        else
            print("  C_Item.GetItemCooldown: 调用失败")
        end
    else
        print("  C_Item.GetItemCooldown: 本客户端没有")
    end

    local sid
    if C_Item and C_Item.GetItemSpell then
        local ok, _, id = pcall(C_Item.GetItemSpell, TENT_ITEM)
        if ok and id and not Sealed(id) then sid = id end
    end
    print("  物品法术ID: " .. tostring(sid))

    if sid and C_Spell and C_Spell.GetSpellCooldown then
        local ok, cd = pcall(C_Spell.GetSpellCooldown, sid)
        if ok and type(cd) == "table" then
            print("  C_Spell.GetSpellCooldown: " .. F(cd, "isActive") .. "  "
                .. F(cd, "startTime") .. "  " .. F(cd, "duration") .. "  " .. F(cd, "isEnabled"))
        else
            print("  C_Spell.GetSpellCooldown: 调用失败")
        end
    else
        print("  C_Spell.GetSpellCooldown: 本客户端没有")
    end

    local left = TentCooldownLeft()
    if left == nil then
        print("  最终判定: 判定不了(冷却读不到,本功能会静默跳过,不会报错)")
    elseif left <= 0 then
        print("  最终判定: 已就绪")
    else
        print(string.format("  最终判定: 还在冷却,约 %d 秒", math.floor(left)))
    end
    print("  精力充沛光环名: " .. tostring(nearName)
        .. "  |  目标 debuff: 强化休息 ID=" .. tostring(AURA_BOOST)
        .. "(名字 " .. tostring(boostName) .. ",名字只作兜底)")
    local okB, hasB = pcall(HasBoostAura)
    if C_UnitAuras and C_UnitAuras.GetAuraDataBySpellID then
        local okG, g = pcall(C_UnitAuras.GetAuraDataBySpellID, "player", AURA_BOOST)
        if not (okG and type(g) == "table") then
            okG, g = pcall(C_UnitAuras.GetAuraDataBySpellID, AURA_BOOST, "player")
        end
        print("  GetAuraDataBySpellID: 可用, 返回 " ..
            (not okG and "调用失败" or type(g)) ..
            (type(g) == "table" and ("  spellId=" .. tostring(g.spellId)) or ""))
    else
        print("  GetAuraDataBySpellID: 本客户端没有(走其它三条路)")
    end
    print("  强化休息 debuff(ID=" .. tostring(AURA_BOOST) .. "): " ..
        ((okB and hasB) and "命中 -> 不提醒" or (okB and "未命中" or "读取失败")))
    -- 把身上所有光环原样列出来:本服可能把名字/spellId 标成 secret,
    -- 有了这份清单才能判断到底是"没有"还是"读不到"
    local function DumpAuras(tag, fn)
        local n = 0
        for i = 1, 40 do
            local ok, nm, _, _, _, _, _, _, _, _, sid = pcall(fn, "player", i, tag)
            if not ok or (not nm and not sid) then break end
            n = n + 1
            print(string.format("    [%s %d] 名=%s%s  id=%s%s", tag, i,
                tostring(nm), Sealed(nm) and "(secret)" or "",
                tostring(sid), Sealed(sid) and "(secret)" or ""))
        end
        if n == 0 then print("    [" .. tag .. "] 一个都读不到") end
    end
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        for _, bucket in ipairs({ "HELPFUL", "HARMFUL" }) do
            local n = 0
            for i = 1, 40 do
                local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, bucket)
                if not ok or not a then break end
                n = n + 1
                print(string.format("    [%s %d] 名=%s%s  id=%s%s", bucket, i,
                    tostring(a.name), Sealed(a.name) and "(secret)" or "",
                    tostring(a.spellId), Sealed(a.spellId) and "(secret)" or ""))
            end
            if n == 0 then print("    [" .. bucket .. "] 一个都读不到") end
        end
    elseif type(UnitAura) == "function" then
        DumpAuras("HELPFUL", UnitAura)
        DumpAuras("HARMFUL", UnitAura)
    end
    local pauseTo = IL.DB and tonumber(IL.DB.restPauseUntil) or nil
    if pauseTo and pauseTo <= 1000000000 then pauseTo = nil end   -- 旧 GetTime 值:已失效
    local twall = IL.DB and tonumber(IL.DB.lastTentWall) or nil
    if twall and twall <= 1000000000 then twall = nil end
    print(string.format("  上次观察到用帐篷: %s  |  静默窗 %d 分钟  |  手动静默到: %s",
        (twall and WallSec() > 0) and string.format("%.0f 秒前(墙钟)", WallSec() - twall)
            or (lastTentUse > 0 and string.format("%.0f 秒前", NowSec() - lastTentUse) or "还没观察到"),
        math.floor(TENT_QUIET / 60),
        pauseTo and string.format("%d 秒后", math.max(0, math.floor(pauseTo - WallSec()))) or "无"))
    local restLeft = RestedLeft()
    print("  经验条精力充沛(rested): " ..
        (restLeft == nil and "读不到(不会因此提醒)" or
            (restLeft > 0 and (tostring(restLeft) .. " 点 -> 不提醒") or "0 -> 可以提醒")))
end

function RA.Toggle(on)
    if not IL.DB then return end
    if on ~= nil then
        IL.DB.restAlert = on and true or false
    else
        IL.DB.restAlert = not (IL.DB.restAlert ~= false)
    end
    -- 关掉时立刻把已经弹出来的提醒收起来,不用等它自己消失
    if not IsEnabled() and alertFrame and alertFrame.Hide then
        pcall(function() alertFrame:Hide() end)
    end
    print("[纯打怪升级] 帐篷休息提醒:" .. (IsEnabled() and "开" or "关"))
    return IsEnabled()
end

function RA.IsEnabled()
    return IsEnabled()
end

-- 只读访问器(给自动化测试/诊断用,不影响运行)
RA._RestedLeft = RestedLeft
RA._HasAnyRestAura = HasAnyRestAura
