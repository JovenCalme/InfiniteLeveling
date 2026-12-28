-- InfiniteLeveling / TargetFrame.lua
-- 独立"当前目标"窗口(RestedXP 风格):显示当前导航目标的区域/等级/目标怪.
-- 点击窗口即可给当前选中/悬停的敌对怪打骷髅标记.
-- v4.1:背景改为全透明(只留文字+阴影);左键按住可拖动移位;
--       右下角手柄拖动 = 整体等比缩放(字号/行距一起变).
-- 配置:ILDB.targetShow / targetPos / targetScale / targetFontScale
-- 命令:/il targetwin,/il targetsize,/il targetfont,/il targetpos

local addonName, IL = ...

IL.TargetFrame = {}
local TF = IL.TargetFrame

local frame
local ticker
local gripBtn
local BASE_W, BASE_H = 340, 96
local uiScale = 1       -- 分辨率全局缩放系数(由主入口注入)
local dragState = { active = false, x = 0, y = 0, z = 1, scale = 1 }

local function Enabled()
    return IL.DB and IL.DB.targetShow ~= false
end

local function Cfg()
    IL.DB = IL.DB or {}
    local s = tonumber(IL.DB.targetScale) or 1
    local fs = tonumber(IL.DB.targetFontScale) or 1
    if s < 0.4 then s = 0.4 end
    if s > 3.0 then s = 3.0 end
    if fs < 0.6 then fs = 0.6 end
    if fs > 2.5 then fs = 2.5 end
    return s, fs
end

local function SavePoint()
    if not frame then return end
    local _, _, rel, x, y = frame:GetPoint()
    IL.DB = IL.DB or {}
    IL.DB.targetPos = { rel or "CENTER", x or 0, y or 0 }
end

local function RestorePoint()
    if not frame then return end
    local p = IL.DB and IL.DB.targetPos
    frame:ClearAllPoints()
    if p and p[1] then
        frame:SetPoint(p[1], UIParent, p[1], p[2] or 0, p[3] or 0)
    else
        frame:SetPoint("RIGHT", -40, 60)
    end
end

-- 字体大小独立调节:窗口整体 scale 由 targetScale*uiScale 控制,
-- 字号在此基础上再乘 targetFontScale,两个设置互不干扰.
local function ApplyFonts(fs)
    if not frame then return end
    -- 统一走 IL.SetFont:直接拿 GetFont() 再 SetFont 会在换字体后留着旧路径
    IL.SetFont(frame.title, 12 * fs, "OUTLINE")
    IL.SetFont(frame.line1, 17 * fs, "OUTLINE")
    IL.SetFont(frame.line2, 13 * fs, "OUTLINE")
end

local function ApplyLayout()
    if not frame then return end
    local s, fs = Cfg()
    frame:SetSize(BASE_W, BASE_H)
    frame:SetScale(s * uiScale)
    ApplyFonts(fs)
end

local function EnsureFrame()
    if frame then return end
    frame = CreateFrame("Frame", "IL_TargetFrame", UIParent)
    frame:SetFrameStrata("HIGH")
    frame:SetToplevel(true)
    frame:SetSize(BASE_W, BASE_H)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetClampedToScreen(true)
    frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePoint()
    end)

    -- 背景:完全透明(用户要求),只靠文字描边/阴影保证可读性

    local close = IL.CloseButton(frame, true)
    close:SetSize(20, 20)
    close:SetPoint("TOPRIGHT", 0, 0)
    close:SetAlpha(0)          -- 平时不显示,鼠标移到窗口上才出现
    close:HookScript("OnEnter", function(self) self:SetAlpha(1) end)
    close:HookScript("OnLeave", function(self) self:SetAlpha(0) end)
    close:SetScript("OnClick", function() TF.Hide() end)
    -- 鼠标移进窗口才显示关闭按钮(背景是全透明的,平时什么都不显示)
    frame:SetScript("OnEnter", function() close:SetAlpha(0.9) end)
    frame:SetScript("OnLeave", function() close:SetAlpha(0) end)

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    IL.SetFont(title, 12, "OUTLINE")
    title:SetPoint("TOPLEFT", 4, -2)
    title:SetTextColor(IL.Theme.title[1], IL.Theme.title[2], IL.Theme.title[3])
    title:SetShadowColor(0, 0, 0, 1)
    title:SetShadowOffset(1, -1)
    title:SetText("导航目标")
    frame.title = title

    local btn = CreateFrame("Button", "IL_TargetFrameBtn", frame)
    btn:SetPoint("TOPLEFT", 2, -20)
    btn:SetPoint("BOTTOMRIGHT", -2, 2)
    btn:RegisterForClicks("LeftButtonUp")
    btn:RegisterForDrag("LeftButton")
    local line1 = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    IL.SetFont(line1, 17, "OUTLINE")
    line1:SetPoint("TOPLEFT", 4, -2)
    line1:SetPoint("TOPRIGHT", -4, -2)
    line1:SetJustifyH("CENTER")
    line1:SetTextColor(IL.Theme.hilite[1], IL.Theme.hilite[2], IL.Theme.hilite[3])
    line1:SetShadowColor(0, 0, 0, 1)
    line1:SetShadowOffset(1, -1)
    line1:SetText("当前目标:-")
    local line2 = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    IL.SetFont(line2, 13, "OUTLINE")
    line2:SetPoint("TOPLEFT", 4, -26)
    line2:SetPoint("TOPRIGHT", -4, -26)
    line2:SetJustifyH("CENTER")
    line2:SetTextColor(IL.Theme.text[1], IL.Theme.text[2], IL.Theme.text[3])
    line2:SetShadowColor(0, 0, 0, 1)
    line2:SetShadowOffset(1, -1)
    line2:SetText("选择路线后显示")
    frame.line1, frame.line2 = line1, line2

    -- 按住文字区域也能拖动窗口(松手不动则仍算点击)
    btn:SetScript("OnDragStart", function() frame:StartMoving() end)
    btn:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePoint()
    end)

    btn:SetScript("OnClick", function()
        if IL.MobTip and IL.MobTip.MarkCurrentTarget then
            IL.MobTip.MarkCurrentTarget()
        else
            print("[纯打怪升级] 目标标记模块未加载")
        end
    end)
    btn:SetScript("OnEnter", function()
        if IL.TipOK() then
            GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            local T = IL.Theme
            GameTooltip:AddLine("当前刷怪目标", T.title[1], T.title[2], T.title[3])
            GameTooltip:AddLine("点击:给选中/悬停的敌对怪打骷髅", T.text[1], T.text[2], T.text[3])
            GameTooltip:AddLine("自动标记会挑附近最合适的一只打骷髅", T.text[1], T.text[2], T.text[3])
            GameTooltip:AddLine("条件与范围在面板[导航]页下面调", T.text[1], T.text[2], T.text[3])
            GameTooltip:AddLine("按住拖动:移动这个窗口", T.text[1], T.text[2], T.text[3])
            GameTooltip:AddLine("右下角小方块:拖动等比缩放", T.text[1], T.text[2], T.text[3])
            GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function()
        if IL.TipOK() then GameTooltip:Hide() end
    end)

    -- 右下角缩放手柄:拖动 = 整体等比缩放(文字与窗口同比例)
    local grip = CreateFrame("Button", nil, frame)
    grip:SetSize(14, 14)
    grip:SetPoint("BOTTOMRIGHT", 6, -6)
    grip:SetFrameLevel(frame:GetFrameLevel() + 3)
    local gripTex = grip:CreateTexture(nil, "OVERLAY")
    gripTex:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    gripTex:SetAllPoints(grip)
    local gc = IL.Theme.accent
    gripTex:SetVertexColor(gc[1], gc[2], gc[3], 0.50)
    gripBtn = grip
    grip:SetScript("OnEnter", function()
        gripTex:SetVertexColor(IL.Theme.hilite[1], IL.Theme.hilite[2], IL.Theme.hilite[3], 1)
    end)
    grip:SetScript("OnLeave", function() gripTex:SetVertexColor(gc[1], gc[2], gc[3], 0.50) end)

    local function StopDrag()
        dragState.active = false
        if frame then frame:SetScript("OnUpdate", nil) end
    end

    local function UpdateDrag()
        if not dragState.active then return end
        local es = dragState.scale
        if not es or es <= 0 then return end
        local cx, cy = GetCursorPosition()
        cx, cy = cx / es, cy / es
        local dx = cx - dragState.x
        local dy = dragState.y - cy          -- 向下拖 = 变大
        local zw = dragState.z + dx / BASE_W
        local zh = dragState.z + dy / BASE_H
        local z = (math.abs(zw - dragState.z) >= math.abs(zh - dragState.z)) and zw or zh
        if z < 0.4 then z = 0.4 end
        if z > 3.0 then z = 3.0 end
        IL.DB.targetScale = z
        ApplyLayout()
    end

    grip:SetScript("OnMouseDown", function(self, button)
        if button ~= "LeftButton" then return end
        local es = frame:GetEffectiveScale()
        if not es or es <= 0 then return end
        local cx, cy = GetCursorPosition()
        dragState.active = true
        dragState.scale = es
        dragState.x, dragState.y = cx / es, cy / es
        dragState.z = Cfg()
        frame:SetScript("OnUpdate", UpdateDrag)
    end)
    grip:SetScript("OnMouseUp", StopDrag)
    frame:HookScript("OnHide", StopDrag)

    RestorePoint()
    ApplyLayout()
end

-- 刷新目标内容:当前导航步的怪点名 + [地图] 区域/等级/目标怪
function TF.Refresh()
    if not frame or not frame:IsShown() or not IL.DB then return end
    local state = IL.Core.GetPlayerState()
    if not state then return end
    local db = IL.DB
    local seg = IL.Core.GetActiveRoute(state.level, db.faction, db)
    if seg then
        local step = (IL.Nav and IL.Nav.GetAutoStep and IL.Nav.GetAutoStep()) or 1
        local p = IL.Nav.GetPoint and IL.Nav.GetPoint(seg, step, db.faction)
        if not p and IL.Core.RequiredLevelGap(db) > 0 then
            frame.line1:SetText("暂无符合等级差的目标")
            frame.line2:SetText("可在路线优化中调整等级差")
            return
        end
        local pointName = IL.Clean((p and p.name) or seg.mob or "当前刷怪点")
        local lineW = frame.line1:GetWidth() or BASE_W
        IL.Truncate(frame.line1, pointName, lineW)

        -- 优先显示玩家当前实际选中的怪(真实等级 + 是否值得打)
        local hasTgt = UnitExists and UnitExists("target") and UnitIsEnemy
            and UnitIsEnemy("player", "target")
        if hasTgt then
            local tn = IL.Clean(UnitName("target") or "?")
            -- 敌方等级可能是 secret value:拿不到就按 0 处理(下面会显示"首领级/未知")
            local tl = (IL.APINum and IL.APINum(UnitLevel, "target")) or 0
            local mtColor
            if IL.Core.MobLevelTier then
                local _, cname = IL.Core.MobLevelTier(tl, tl, state.level)
                mtColor = cname
            end
            local diff = tl - state.level
            local tag
            if tl <= 0 then tag = "首领"
            elseif diff >= 5 then tag = "偏高"
            elseif diff >= -2 then tag = "正好"
            elseif diff >= -4 then tag = "略低"
            else tag = "很低" end
            -- 等级后面加"类型 + 是否可剥皮"(和路线页/屏幕面板一个口径)
            local MT = IL.MobType
            local kind = MT and MT.Label and MT.Label(tn) or nil
            local skin = (MT and MT.CanSkin and MT.CanSkin(tn)) or false
            local typeTxt = ""
            if kind then
                typeTxt = "  " .. kind .. (skin and "·可剥" or "·不可剥")
            end
            local lw = frame.line2:GetWidth()
            if type(lw) ~= "number" or lw <= 0 then lw = BASE_W end
            IL.Truncate(frame.line2, string.format("[当前] %s Lv%s%s  %s",
                tn, (tl > 0) and tostring(tl) or "?", typeTxt, tag), lw)
            -- 整行套等级色(灰太低/绿略低/黄合适/橙偏高/红太高),一眼看出值不值得打
            local lc = IL.MOB_LVCOLOR and IL.MOB_LVCOLOR[(mtColor or "")]
            if lc then
                frame.line2:SetTextColor(lc[1], lc[2], lc[3])
            else
                frame.line2:SetTextColor(IL.Theme.text[1], IL.Theme.text[2], IL.Theme.text[3])
            end
        else
            -- 没选中怪:显示本段推荐怪 + 它的类型/可剥
            local MT2 = IL.MobType
            local segMob = IL.Clean((IL.Core.GetMobName and IL.Core.GetMobName(seg)) or seg.mob or "-")
            local smKind = MT2 and MT2.Label and MT2.Label(segMob) or nil
            local smSkin = (MT2 and MT2.CanSkin and MT2.CanSkin(segMob)) or false
            local smTxt = smKind and (" " .. smKind .. (smSkin and "·可剥" or "·不可剥")) or ""
            local lw2 = frame.line2:GetWidth()
            if type(lw2) ~= "number" or lw2 <= 0 then lw2 = BASE_W end
            IL.Truncate(frame.line2, string.format("%s  %d-%d级%s",
                IL.MobDisplayName(segMob), seg.minL, seg.maxL, smTxt), lw2)
            frame.line2:SetTextColor(IL.Theme.text[1], IL.Theme.text[2], IL.Theme.text[3])
        end
    else
        frame.line1:SetText("暂无目标")
        frame.line2:SetText("选好路线后显示当前刷怪目标")
    end
end

local function StartTicker()
    if ticker then return end
    ticker = C_Timer.NewTicker(0.5, function()
        local ok = pcall(TF.Refresh)
        if not ok and ticker then ticker:Cancel(); ticker = nil end
    end)
end

local function StopTicker()
    if ticker then ticker:Cancel(); ticker = nil end
end

function TF.PauseForInstance()
    StopTicker()
    if frame then frame:Hide() end
end

function TF.Show()
    if IL.instancePaused then return end
    EnsureFrame()
    IL.DB = IL.DB or {}
    IL.DB.targetShow = true
    StartTicker()
    frame:Show()
    ApplyLayout()
    TF.Refresh()
end

function TF.Hide()
    EnsureFrame()
    IL.DB = IL.DB or {}
    IL.DB.targetShow = false
    StopTicker()
    frame:Hide()
end

function TF.Toggle()
    if frame and frame:IsShown() then TF.Hide() else TF.Show() end
end

function TF.GetFrame()
    EnsureFrame()
    return frame
end

function TF.IsShown()
    return frame and frame:IsShown() or false
end

-- 登录/面板刷新时应用开关状态
function TF.Apply()
    if IL.instancePaused then return end
    EnsureFrame()
    if Enabled() then TF.Show() else StopTicker(); frame:Hide() end
end

function TF.SetScale(v, silent)
    v = tonumber(v)
    if not v then return end
    if v < 0.4 then v = 0.4 end
    if v > 3.0 then v = 3.0 end
    IL.DB = IL.DB or {}
    IL.DB.targetScale = v
    EnsureFrame()
    ApplyLayout()
    if not silent then
        print(string.format("[纯打怪升级] 目标窗口大小已设为 %.2f", v))
    end
end

function TF.SetFontScale(v, silent)
    v = tonumber(v)
    if not v then return end
    IL.DB = IL.DB or {}
    IL.DB.targetFontScale = v
    EnsureFrame()
    ApplyLayout()
    if not silent then
        print(string.format("[纯打怪升级] 目标窗口文字大小已设为 %.2f", v))
    end
end

function TF.GetLayout()
    return Cfg()
end

function TF.ResetPos()
    if not IL.DB then return end
    IL.DB.targetPos = nil
    if frame then RestorePoint() end
    print("[纯打怪升级] 目标窗口位置已重置到屏幕右侧")
end

-- 分辨率自适应:由主入口注入全局系数
function TF.ApplyScale(s)
    uiScale = s or 1
    if frame then ApplyLayout() end
end
