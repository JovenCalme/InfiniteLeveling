-- InfiniteLeveling / MobTip.lua
-- 鼠标悬停怪物提示 + 附近敌对怪自动标记骷髅.
-- 完全自包含,不依赖任何第三方插件.

local addonName, IL = ...

IL.MobTip = {}
local MT = IL.MobTip

local SKULL_ICON = 8          -- 骷髅图标索引

local function Notify(msg)
    print("|cff8fbad1[纯打怪升级]|r " .. tostring(msg))
end

-- 取鼠标悬停单位(优先 mouseover,兼容不同客户端的 tooltip 单位)
local function HoverUnit()
    if UnitExists("mouseover") then return "mouseover" end
    return nil
end

-- 计算悬停单位距离(码),不可得返回 nil
-- 此客户端(无限服)提供 UnitDistanceSquared(返回平方距离),DBM 即用此 API.
local function UnitDistanceToPlayer(unit)
    local dist = nil
    -- secret value 不能比较(新版客户端会保护测距),统一过 IL.APINum
    local d2 = (IL.APINum and IL.APINum(UnitDistanceSquared, unit)) or nil
    if d2 and d2 >= 0 then dist = math.sqrt(d2) end
    if not dist then
        local d = (IL.APINum and IL.APINum(UnitDistance, unit)) or nil
        if d and d >= 0 then dist = d end
    end
    return dist
end

-- 是否敌对可攻击怪
local function IsHostileMob(unit)
    if not unit or not UnitExists(unit) then return false end
    if UnitIsPlayer(unit) then return false end
    local canAttack = UnitCanAttack and UnitCanAttack("player", unit)
    return canAttack == true
end

-- ============================================================
-- 悬停提示:往 GameTooltip 追加刷怪信息
-- ============================================================
local function AppendTooltip(unit)
    if IL.instancePaused then return end
    if not GameTooltip or type(GameTooltip.AddLine) ~= "function" then return end
    if not IL.TipOK() then return end
    if not IsHostileMob(unit) then return end

    local name = UnitName(unit)
    if (IL.IsSecret and IL.IsSecret(name)) or type(name) ~= "string" then name = nil end
    -- 敌方单位等级在新版客户端可能是 secret value:统一过 IL.APINum,拿不到就按"??"显示
    local level = (IL.APINum and IL.APINum(UnitLevel, unit)) or 0
    if level < 1 then level = "??" end
    local pLevel = (IL.PlayerLevel and IL.PlayerLevel())
        or (IL.APINum and IL.APINum(UnitLevel, "player")) or 1
    local state = IL.Core.GetPlayerState()
    local seg = state and IL.Core.GetActiveRoute(state.level, IL.DB and IL.DB.faction, IL.DB)

    GameTooltip:AddLine(" ")  -- 空行分隔
    GameTooltip:AddLine("|cff" .. IL.ColorHex(IL.Theme.accent) .. "[纯打怪升级] 刷怪提示|r",
        IL.Theme.title[1], IL.Theme.title[2], IL.Theme.title[3])

    -- 目标怪匹配判断(玩家在路线页选过怪的,以选中的为准)
    local segMob = (IL.Core and IL.Core.GetMobName and IL.Core.GetMobName(seg))
        or (seg and seg.mob)
    local isTarget = false
    if type(segMob) == "string" then
        for part in string.gmatch(segMob, "[^/]+") do
            part = part:gsub("^%s+", ""):gsub("%s+$", "")
            if name and part ~= "" and (string.find(name, part, 1, true)
                or string.find(part, name, 1, true)) then isTarget = true break end
        end
    end
    if isTarget then
        GameTooltip:AddLine("|cff" .. IL.ColorHex(IL.Theme.hilite) .. "* 这是本段可打的目标怪!|r")
    elseif seg then
        GameTooltip:AddLine(string.format("本段可打:%s(%d-%d级 - %s)",
            tostring(segMob or "?"), seg.minL, seg.maxL, seg.map or "?"),
            IL.Theme.text[1], IL.Theme.text[2], IL.Theme.text[3])
    end

    -- 等级提示
    if type(level) == "number" then
        local diff = level - pLevel
        if diff >= 3 then
            GameTooltip:AddLine(string.format("怪物等级 %d(高于你 %d 级,经验高但较难)", level, diff),
                IL.Theme.warn[1], IL.Theme.warn[2], IL.Theme.warn[3])
        elseif diff <= -5 then
            GameTooltip:AddLine(string.format("怪物等级 %d(低于你 %d 级,经验很低)", level, -diff),
                IL.Theme.dim[1], IL.Theme.dim[2], IL.Theme.dim[3])
        else
            GameTooltip:AddLine(string.format("怪物等级 %d(适合刷经验)", level),
                IL.Theme.ok[1], IL.Theme.ok[2], IL.Theme.ok[3])
        end
    end

    -- 还需几只怪升级(基于当前估算/学习的怪物经验)
    if state and not state.isMax and type(level) == "number" then
        local mobXP = IL.Core.GetBaseXP(IL.DB.mode, IL.DB.manualXP, state.level,
            level, IL.DB.isElite)
        if mobXP and mobXP > 0 then
            local calc = IL.Core.Calculate(state.need, state.rest, mobXP)
            GameTooltip:AddLine(string.format("按此怪经验(%d):还需打 |cff%s%d 只|r 升级",
                mobXP, IL.ColorHex(IL.Theme.danger), calc.kills),
                IL.Theme.text[1], IL.Theme.text[2], IL.Theme.text[3])
        end
    end

    local dist = UnitDistanceToPlayer(unit)
    if dist then
        GameTooltip:AddLine(string.format("距离:%.0f 码", dist),
            IL.Theme.dim[1], IL.Theme.dim[2], IL.Theme.dim[3])
    end
end

-- hook GameTooltip 显示单位时追加
-- 注意:本服(无限服)的 GameTooltip 并没有注册 OnTooltipSetUnit 这个 script,
-- 直接 HookScript("OnTooltipSetUnit", fn) 会报
--   bad argument #2 (Usage: local success = self:HookScript(scriptTypeName, script [, bindingType]))
-- 登录时报错累积还会被客户端判定"插件已被禁用".所以这里按优先级逐层降级,
-- 并且全程 pcall,任何一层不可用就换下一层,绝不抛错.
local tipLastGUID = nil

local function HookTooltip()
    local tt = GameTooltip
    if type(tt) ~= "table" then return false end

    -- 第 1 层: 新客户端的 TooltipDataProcessor(首选,最稳)
    local TDP, EN = _G.TooltipDataProcessor, _G.Enum
    if type(TDP) == "table" and type(TDP.AddTooltipPostCall) == "function"
        and type(EN) == "table" and type(EN.TooltipDataType) == "table"
        and EN.TooltipDataType.Unit ~= nil then
        local ok = pcall(TDP.AddTooltipPostCall, TDP, EN.TooltipDataType.Unit,
            function(tip)
                if IL.instancePaused or tip ~= GameTooltip then return end
                local ok = pcall(function()
                    local u
                    if type(tip.GetUnit) == "function" then u = tip:GetUnit() end
                    if not u and _G.TooltipUtil and TooltipUtil.GetDisplayedUnit then
                        u = TooltipUtil.GetDisplayedUnit(tip)
                    end
                    u = u or HoverUnit()
                    if u then AppendTooltip(u) end
                end)
            end)
        if ok then MT.tipMode = "TooltipDataProcessor"; return true end
    end

    -- 第 2 层: OnTooltipSetUnit(HookScript 前先用 HasScript 确认该脚本已注册)
    if type(tt.HookScript) == "function" then
        local usable = false
        if type(tt.HasScript) == "function" then
            local ok, has = pcall(tt.HasScript, tt, "OnTooltipSetUnit")
            usable = (ok and has) and true or false
        end
        if usable then
            local ok = pcall(tt.HookScript, tt, "OnTooltipSetUnit", function(tip)
                if IL.instancePaused then return end
                pcall(function()
                    local u = HoverUnit()
                    if u then AppendTooltip(u) end
                end)
            end)
            if ok then MT.tipMode = "OnTooltipSetUnit"; return true end
        end
    end

    -- 第 3 层: hooksecurefunc SetUnit
    if type(hooksecurefunc) == "function" then
        local ok = pcall(hooksecurefunc, tt, "SetUnit", function(tip)
            if IL.instancePaused then return end
            pcall(function()
                local u = HoverUnit()
                if u then AppendTooltip(u) end
            end)
        end)
        if ok then MT.tipMode = "SetUnit"; return true end
    end

    -- 第 4 层: 轮询兜底(悬停单位变了就补一次),不依赖任何 script
    MT.tipMode = "poll"
    if not MT.tipTicker and C_Timer and C_Timer.NewTicker then
        MT.tipTicker = C_Timer.NewTicker(0.2, function()
            if IL.instancePaused then tipLastGUID = nil; return end
            local u = HoverUnit()
            if not u then tipLastGUID = nil; return end
            local shown = true
            if type(tt.IsShown) == "function" then
                local ok, s = pcall(tt.IsShown, tt)
                shown = (ok and s) and true or false
            end
            if not shown then tipLastGUID = nil; return end
            local okG, guid = pcall(UnitGUID, u)
            local key = okG and not (IL.IsSecret and IL.IsSecret(guid)) and guid or ("unit:" .. tostring(u))
            if key == tipLastGUID then return end
            tipLastGUID = key
            pcall(AppendTooltip, u)
            if type(tt.Show) == "function" then pcall(tt.Show, tt) end
        end)
    end
    return true
end

local function InstallTooltipHook()
    if MT.tipHooked then return end
    if not GameTooltip then return end
    if HookTooltip() then MT.tipHooked = true end
end

-- 给指定单位打骷髅标记(供手动点击目标框调用),成功返回 true
function MT.MarkUnit(unit)
    if IL.instancePaused then return false end
    if not IsHostileMob(unit) then
        Notify("请先把鼠标指向怪,或选中一只敌对怪,再点击目标打标记.")
        return false
    end

    -- 系统骷髅优先(和自动标记同一条路):只能标当前目标,因为安全宏是 /tm 8
    if not IL.noNativeMark and unit == "target"
        and IL.AutoMark and IL.AutoMark.NativeMark then
        if IL.AutoMark.NativeMark(unit) then
            if IL.AutoMark.Suppress then IL.AutoMark.Suppress(8) end
            Notify("已用系统骷髅标记: " .. tostring(UnitName(unit) or "怪物"))
            return true
        end
    end

    -- 本客户端 SetRaidTarget 是保护函数:调用会抛 ADDON_ACTION_FORBIDDEN,
    -- 单人/无队长权限时尤其明显. 系统和前一条都不行,退回插件自绘头顶骷髅.
    -- 先 Suppress(清掉自动标记正在用的那只),再画手动标记;
    -- 反过来写的话 Suppress 会马上 HideMarker(),骷髅刚画就消失
    if IL.AutoMark and IL.AutoMark.Suppress then IL.AutoMark.Suppress(8) end
    if IL.AutoMark and IL.AutoMark.DrawFor and IL.AutoMark.DrawFor(unit, 6) then
        Notify("已在 " .. tostring(UnitName(unit) or "怪物") .. " 头顶画出骷髅(持续 6 秒).")
        return true
    end
    if IL.noNativeMark then
        Notify("没找到这只怪的姓名板:请在 [界面 - 姓名板] 打开\"显示姓名板\".")
        return false
    end

    -- 走到这里:既是非目标单位(系统宏只能标目标),又没有姓名板可画.
    -- 不再直接调 SetRaidTarget —— 那是保护函数,调一次一条 FORBIDDEN 红字.
    if type(GetRaidTargetIndex) == "function" then
        local okIdx, idx = pcall(GetRaidTargetIndex, unit)
        if okIdx and idx == SKULL_ICON then
            Notify("目标已经是骷髅标记了.")
            return true
        end
    end
    Notify("没找到这只怪的姓名板:请在 [界面 - 姓名板] 打开\"显示姓名板\"再试.")
    return false
end

-- 点击目标框:优先给当前目标打标记,其次鼠标悬停目标
function MT.MarkCurrentTarget()
    if UnitExists("target") and IsHostileMob("target") then return MT.MarkUnit("target") end
    if UnitExists("mouseover") and IsHostileMob("mouseover") then return MT.MarkUnit("mouseover") end
    Notify("请先选中一只敌对怪(Tab 或点击),再点目标框打骷髅标记.")
    return false
end

-- ============================================================
-- 自动标记:已搬到 AutoMark.lua(附近姓名板扫描 + 保持不闪 + 条件筛选).
-- 这里只保留"手动点目标框打标记",并让手动标记压住自动标记几秒,不互相抢。
-- ============================================================

function MT.Init()
    -- 任何一步失败都只提示,不让错误冒出去(反复报错会被客户端禁用插件)
    local ok, err = pcall(InstallTooltipHook)
    if not ok and type(print) == "function" then
        print("|cffd15e58[纯打怪升级]|r 悬停提示挂载失败(已跳过): " .. tostring(err))
    end
    -- 自动标记的扫描计时器在 AutoMark.Init 里,这里不再重复起
end

-- 命令:开关自动标记 / 设置范围(全部转发到 AutoMark,保持老命令可用)
function MT.Toggle()
    if IL.AutoMark and IL.AutoMark.Toggle then
        IL.AutoMark.Toggle()
        return
    end
    Notify("自动标记模块未加载")
end

function MT.SetRange(n)
    if IL.AutoMark and IL.AutoMark.SetRange then
        IL.AutoMark.SetRange(n)
        return
    end
    Notify("自动标记模块未加载")
end

function MT.Status()
    if IL.AutoMark and IL.AutoMark.StatusText then
        local txt = IL.AutoMark.StatusText()
        Notify(txt)
        return
    end
    Notify("自动标记模块未加载")
end

-- 兼容旧调用:范围(码)
function MT.GetRange()
    if IL.AutoMark and IL.AutoMark.FilterText then return IL.AutoMark.FilterText() end
    return "-"
end
