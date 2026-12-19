-- InfiniteLeveling / KillAlert.lua
-- 每次打死一只怪,在屏幕中央弹出透明信息框(类似任务追踪的进度):
--   击杀进度  3 / 400
--   还差 397 只怪升级
--   本只用时  4.2 秒
-- 分母 = 本级预计总怪数(已杀 + 按当前动态经验估算的还需怪数),随每只怪经验实时变化.
-- 框可鼠标拖动,位置存 ILDB.killAlertPos;可在主面板/常驻框开关,命令 /il killalert.

local addonName, IL = ...
IL.KillAlert = {}
local KA = IL.KillAlert

local frame
local lastKillAt = nil      -- 上次击杀时刻(运行时,不存档)
local BASE_W, BASE_H = 268, 96

local function Enabled()
    return IL.DB and IL.DB.killAlert ~= false
end

-- 提示框显示秒数(默认2秒,可在设置页调整;范围 1-30)
local function DisplaySecs()
    local s = tonumber(IL.DB and IL.DB.killAlertSecs) or 2
    if s < 1 then s = 1 end
    if s > 30 then s = 30 end
    return s
end

local function RestorePoint()
    if not frame then return end
    local p = IL.DB and IL.DB.killAlertPos
    frame:ClearAllPoints()
    if p and p[1] then
        frame:SetPoint(p[1], UIParent, p[1], p[2] or 0, p[3] or 0)
    else
        frame:SetPoint("CENTER", 0, 120)
    end
end

-- 出错只提示一次,不刷屏(反复报错会被客户端禁用插件)
local function WarnOnce(msg)
    if KA.errWarned then return end
    KA.errWarned = true
    print("|cffd15e58[纯打怪升级]|r 击杀提示框异常(已降级,不影响计数): " .. tostring(msg))
end

local function BuildFrame()
    frame = CreateFrame("Frame", "IL_KillAlert", UIParent)
    -- 这几句在个别私服客户端会直接抛错(没有 SetToplevel/Strata 受限),
    -- 一旦抛错整框就建不出来 → 打怪永远不弹. 逐个 pcall,能建多少算多少.
    pcall(function() frame:SetFrameStrata("HIGH") end)
    pcall(function() frame:SetToplevel(true) end)
    frame:SetSize(BASE_W, BASE_H)
    pcall(function() frame:SetMovable(true) end)
    pcall(function() frame:EnableMouse(true) end)
    pcall(function() frame:RegisterForDrag("LeftButton") end)
    pcall(function() frame:SetClampedToScreen(true) end)
    frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local _, _, rel, x, y = self:GetPoint()
        IL.DB = IL.DB or {}
        IL.DB.killAlertPos = { rel or "CENTER", x or 0, y or 0 }
    end)

    -- 背景透明:只有一层很淡的深色底,无厚重边框(像任务追踪的浮动提示)
    local T = IL.Theme
    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(frame)
    bg:SetColorTexture(T.bg[1], T.bg[2], T.bg[3], 0.55)

    local function Text(key, size, r, g, b, y, font, justify)
        local f = frame:CreateFontString(nil, "OVERLAY", font or "GameFontNormal")
        f:SetPoint("TOPLEFT", 12, y)
        f:SetPoint("TOPRIGHT", -12, y)
        f:SetJustifyH(justify or "CENTER")
        f:SetTextColor(r, g, b)
        IL.SetFont(f, size or 12, "OUTLINE")
        frame[key] = f
        return f
    end

    Text("title", 12, T.text[1], T.text[2], T.text[3], -8)
    Text("progress", 26, T.hilite[1], T.hilite[2], T.hilite[3], -24, "GameFontNormalLarge")
    Text("remain", 15, T.gold[1], T.gold[2], T.gold[3], -56)
    Text("cost", 13, T.ok[1], T.ok[2], T.ok[3], -76)

    -- 右击关闭本次提示;左键拖动移动
    frame:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" then self:Hide() end
    end)

    RestorePoint()
    frame:Hide()
end

-- 创建失败(极少见)时只提示一次并永久降级,不影响击杀计数/经验计算
local frameBroken = false
local function EnsureFrame()
    if frameBroken then return false end
    if frame then return true end
    local ok, err = pcall(BuildFrame)
    if not ok then
        frameBroken = true
        frame = nil
        WarnOnce(err)
        return false
    end
    return true
end

-- 安全设文字:frame 残缺时不会抛错
local function SetTexts(title, progress, remain, cost)
    if not (frame and frame.title) then return end
    frame.title:SetText(title)
    frame.progress:SetText(progress)
    frame.remain:SetText(remain)
    frame.cost:SetText(cost)
end

-- 统一显示 + 定时隐藏
--   固定大小:以前每次弹出先 SetScale(1.12) 再 0.25 秒缩回 1.0,
--   看起来像"先变大再变小";用户要求不要这个动画,永远 1.0.
local function ShowFor(secs)
    if not frame then return end
    frame:Show()
    -- 极少数情况下框被别的代码 Hide/透明化过:这里复位一次,保证"确实看得见"
    pcall(function() frame:SetAlpha(1) end)
    pcall(function() frame:SetScale(1.0) end)
    if KA.hlTimer then KA.hlTimer:Cancel(); KA.hlTimer = nil end
    if KA.hideTimer then KA.hideTimer:Cancel() end
    if C_Timer and C_Timer.NewTimer then
        KA.hideTimer = C_Timer.NewTimer(secs, function()
            if frame then frame:Hide() end
            KA.hideTimer = nil
        end)
    end
end

local function EstimateText(state, kills)
    if state then
        local seg = IL.Core.GetActiveRoute(state.level, IL.DB.faction, IL.DB)
        local calc = IL.Core.KillEstimate(state, IL.DB, seg)
        if calc.valid then
            return string.format("%d / %d", kills, kills + calc.kills),
                "还差 " .. calc.kills .. " 只怪升级"
        end
    end
    return "已击杀 " .. kills .. " 只", "等待经验数据"
end

-- 外部(主入口 OnXPUpdate)在确认一次击杀后调用.
-- baseXP: 本次学到的基础经验(可空,用于估算分母)
-- killSecs: 本次从"第一次对怪造成伤害"到打死的秒数(不击杀不会调用本函数)
function KA.OnKill(baseXP, killSecs, inHUD)
    if IL.instancePaused then return end
    local state = IL.Core.GetPlayerState()
    if state and state.isMax then return end
    -- 显示开关只控制弹框,不能影响本级真实击杀计数.
    if not IL.DB.killCount or IL.DB.killCount < 0 then IL.DB.killCount = 0 end
    IL.DB.killCount = IL.DB.killCount + 1
    if inHUD or not Enabled() then return end

    local cost = tonumber(killSecs)
    if cost and (cost < 0 or cost > 3600) then cost = nil end
    lastKillAt = (GetTime and GetTime()) or 0

    if not EnsureFrame() then return end

    local kills = IL.DB.killCount
    local progress, remaining = EstimateText(state, kills)
    SetTexts("本级击杀    " .. ((state and state.level) or (IL.PlayerLevel and IL.PlayerLevel()) or "") .. " 级",
        progress, remaining, cost and string.format("本次 %.1f 秒", cost) or "")

    -- 每次击杀刷新并短暂高亮(放大一下再回原样),显示 N 秒后自动隐藏
    ShowFor(DisplaySecs())
end

-- 只要有经验就弹框(v4.7.2):
--   isKill=true  -> 走原击杀逻辑(累加本级击杀数)
--   isKill=false -> 任务/探索等非击杀经验,只显示"获得经验",不动击杀数
function KA.OnXP(gain, isKill, baseXP, killSecs)
    if IL.instancePaused then return end
    local inHUD = IL.HUD and IL.HUD.IsShown and IL.HUD.IsShown()
    if isKill then
        return KA.OnKill(baseXP, killSecs, inHUD)
    end
    local state = IL.Core.GetPlayerState()
    if state and state.isMax then return end
    if inHUD or not Enabled() then return end

    if not EnsureFrame() then return end
    local kills = tonumber(IL.DB.killCount) or 0
    local progress, remaining = EstimateText(state, kills)
    SetTexts(string.format("获得经验 +%d", tonumber(gain) or 0),
        progress, remaining,
        "非击杀经验(任务/探索等)")

    ShowFor(DisplaySecs())
end

-- 升级时把本级击杀数归零,并重置计时基准
function KA.OnLevelUp()
    IL.DB = IL.DB or {}
    IL.DB.killCount = 0
    lastKillAt = nil
    if frame and Enabled() then
        SetTexts("击杀进度 - 本级 " .. ((IL.PlayerLevel and IL.PlayerLevel()) or "") .. " 级",
            "0 / 0", "等待第一只怪...", "")
    end
end

function KA.PauseForInstance()
    if KA.hideTimer then KA.hideTimer:Cancel(); KA.hideTimer = nil end
    if KA.hlTimer then KA.hlTimer:Cancel(); KA.hlTimer = nil end
    if frame then frame:Hide() end
    lastKillAt = nil
end

function KA.Toggle()
    if not IL.DB then return end
    IL.DB.killAlert = (IL.DB.killAlert == false) and true or false
    EnsureFrame()
    if IL.DB.killAlert == false then KA.PauseForInstance() end
    print("[纯打怪升级] 击杀进度提示框:" .. (Enabled() and "开" or "关"))
end

-- 自检:立刻按当前状态弹一次框(4 秒),确认框本身能不能正常显示
function KA.Test()
    if IL.instancePaused or not IL.DB then return end
    local oldEnabled, oldSecs = IL.DB.killAlert, IL.DB.killAlertSecs
    local wasOff = (oldEnabled == false)
    IL.DB.killAlert = true
    IL.DB.killAlertSecs = 4
    -- OnKill 第一件事就是 killCount+1:测试弹框不能污染真实击杀统计
    local oldKills = IL.DB.killCount
    local ok, err = pcall(KA.OnKill, nil, nil)
    IL.DB.killCount = oldKills
    IL.DB.killAlert, IL.DB.killAlertSecs = oldEnabled, oldSecs
    if not ok then
        print("|cffd15e58[纯打怪升级]|r 弹框失败: " .. tostring(err))
        return false
    end
    if KA.IsShown() then
        print("[纯打怪升级] 已弹出击杀提示框(屏幕中央,4 秒后消失).看不到就检查:框是否被拖到屏幕外(/il kareset)")
        if wasOff then
            print("|cffd15e58[纯打怪升级]|r 注意:击杀框开关现在是「关」的,平时打怪不会自动弹;用 /il killalert 打开.")
        end
        return true
    end
    print("|cffd15e58[纯打怪升级]|r 框创建了但没显示,请把这条消息发我.")
    return false
end

function KA.IsShown()
    return (frame and frame.IsShown and frame:IsShown()) and true or false
end

-- 诊断:打印击杀框链路的关键状态
function KA.Debug()
    print("|cff8fbad1[纯打怪升级]|r 击杀提示框诊断:")
    print(string.format("  显示开关 killAlert = %s  显示时长 = %s 秒",
        tostring(IL.DB and IL.DB.killAlert), tostring(DisplaySecs())))
    print(string.format("  本级击杀数 killCount = %s", tostring(IL.DB and IL.DB.killCount)))
    print(string.format("  框对象 = %s  当前可见 = %s  位置存档 = %s",
        tostring(frame ~= nil), tostring(KA.IsShown()),
        tostring(IL.DB and IL.DB.killAlertPos and "已保存" or "默认(屏幕中央)")))
    local p = IL.DB and IL.DB.killAlertPos
    if p then
        print(string.format("    %s %s %s", tostring(p[1]), tostring(p[2]), tostring(p[3])))
    end
    print(string.format("  C_Timer.NewTimer = %s", tostring(C_Timer and C_Timer.NewTimer ~= nil)))
    print(string.format("  建框失败过 = %s  隐藏计时器 = %s  高亮计时器 = %s",
        tostring(frameBroken), tostring(KA.hideTimer ~= nil), tostring(KA.hlTimer ~= nil)))
    print("  框不可见时依次试: /il katest(强制弹) → /il kareset(复位位置) → /il killalert(看开关)")
end

function KA.ResetPos()
    if not IL.DB then return end
    IL.DB.killAlertPos = nil
    if frame then RestorePoint() end
    print("[纯打怪升级] 击杀进度提示框位置已重置到屏幕中央")
end

-- 设置显示秒数(默认2秒)
function KA.SetDisplaySecs(v)
    if not IL.DB then return end
    v = tonumber(v) or 2
    if v < 1 then v = 1 end
    if v > 30 then v = 30 end
    IL.DB.killAlertSecs = v
    print("[纯打怪升级] 击杀提示显示时长已设为 " .. v .. " 秒")
end

function KA.GetDisplaySecs()
    return DisplaySecs()
end

function KA.IsEnabled()
    return Enabled()
end

-- 供面板刷新/重进游戏时应用开关状态
function KA.Apply()
    -- 建框可能失败(私服缺 API),frame 会是 nil,后面 frame:Hide() 直接抛错
    if not EnsureFrame() then return end
    -- Apply 常用于登录/重载:旧 killCount 没有对应的完整显示内容,保持隐藏.
    if KA.hideTimer then KA.hideTimer:Cancel(); KA.hideTimer = nil end
    if KA.hlTimer then KA.hlTimer:Cancel(); KA.hlTimer = nil end
    frame:Hide()
end
