-- InfiniteLeveling / HUD.lua
-- 屏幕常驻信息框:暗黑风格,分区显示 身份/路线/经验/统计.
--
-- 视觉规则(v4.40):
--   屏幕端与后台端共用 Util.lua 的 IL.Theme:近黑底 + 冷灰钢边 + 银白正文;
--   所有卡片同一种石板暗色 + 冷银白标题,不再按功能分青绿/青蓝/琥珀/紫;
--   只有语义色(正常/提醒/警告)保留少量对比.字体统一走 IL.SetFont.
--   缩放仍然只有一个系数 Z:窗口与内容同比,文字自动换行并由 Layout 实测高度,
--   所以任何缩放下都不会跑出框.
--   命令:/il hudsize 宽,/il hudfont 系数,/il hudreset.

local addonName, IL = ...

IL.HUD = {}
local HUD = IL.HUD

local frame            -- 外壳
local content          -- 内容容器:整体 SetScale
local bgTex, headerTex, gripBtn, gripTex
local texts = {}
local cards = {}       -- 统一暗黑卡片 {bg,bar,title,top,bottom}
local ticker
local BASE_W, BASE_H = 300, 424
local MIN_ZOOM, MAX_ZOOM = 0.5, 3.2
local PAD = 8
local contentH = BASE_H

-- 暗黑配色:与后台面板共用 Util.lua 的 IL.Theme(屏幕端/后台端同一套色)
local HC = IL.Theme
-- 功能块只保留语义名,颜色统一走 HC.accent;卡片结构色由 MakeCard 统一取 HC.card/HC.title.
local SEC = {
    state = HC.accent,   -- 身份/区域
    exp   = HC.accent,   -- 经验进度
    stat  = HC.accent,   -- 本次统计
}

local Fit = function(fs, text, maxW)
    if not fs then return end
    if maxW and maxW > 0 then fs:SetWidth(maxW) end
    fs:SetText(IL.Clean(text or ""))
end

-- ============================================================
-- 文字字号系数(v4.5.5):只放大"字",不动框宽.
-- 因为 Layout() 是从上往下一行行量真实高度排的,卡片也是按内容实际高度画的,
-- 所以字号一变大,行距自动变松、卡片自动变高,文字永远在色块里面,
-- 不会出现"字被裁掉"或"字跑到框外"。
-- ============================================================
local fontBase = {}      -- [fontstring] = 设计字号(未乘系数)
local fontTone = {}
local lightText
local skinWarning = false

local function FontFlags()
    return lightText and "" or "OUTLINE"
end

local function TextColor(fs, rgb)
    fs:SetTextColor(rgb[1], rgb[2], rgb[3])
end

local function SkinColor(palette)
    if palette.light then
        return skinWarning and {0.39, 0.19, 0.02} or {0.06, 0.28, 0.15}
    end
    return skinWarning and HC.warn or HC.ok
end
local lastZEff = 1       -- 屏幕夹紧后的实际视觉系数

function HUD.TextScale()
    local s = tonumber(IL.DB and IL.DB.hudTextScale) or 1
    if s < 0.8 then s = 0.8 end
    if s > 1.6 then s = 1.6 end
    return s
end

-- 建文字统一入口:记下设计字号,按当前系数落地
local function F(fs, size)
    if not fs then return fs end
    fontBase[fs] = size
    IL.SetFont(fs, size * HUD.TextScale(), FontFlags())
    return fs
end

local function Cfg()
    IL.DB = IL.DB or {}
    local z = tonumber(IL.DB.hudZoom)
    if not z then z = (tonumber(IL.DB.hudW) or BASE_W) / BASE_W end
    if z < MIN_ZOOM then z = MIN_ZOOM end
    if z > MAX_ZOOM then z = MAX_ZOOM end
    return z
end

local function ApplyZoom(z)
    if not frame or not content then return end
    z = tonumber(z) or Cfg()
    if z < MIN_ZOOM then z = MIN_ZOOM end
    if z > MAX_ZOOM then z = MAX_ZOOM end
    IL.DB.hudZoom = z
    -- 视觉系数:字号拉大后内容会变高,若超出屏幕可用范围就等比缩回来,
    -- 保证整个常驻框永远完整可见(DB 里仍保存用户设定的原始值)
    local zEff = z
    local uh = (UIParent and UIParent.GetHeight and UIParent:GetHeight()) or 900
    local uw = (UIParent and UIParent.GetWidth and UIParent:GetWidth()) or 1440
    if not uh or uh <= 0 then uh = 900 end
    if not uw or uw <= 0 then uw = 1440 end
    local outer = (frame.GetScale and frame:GetScale()) or 1
    if outer <= 0 then outer = 1 end
    local maxZ = math.min(uh * 0.94 / math.max(1, contentH), uw * 0.36 / BASE_W) / outer
    if maxZ <= 0 then maxZ = MIN_ZOOM end
    if zEff > maxZ then zEff = maxZ end
    lastZEff = zEff
    local w, h = BASE_W * zEff, contentH * zEff
    IL.DB.hudW, IL.DB.hudH = w, h
    frame:SetSize(w, h)
    content:SetScale(zEff)
    if headerTex then headerTex:SetHeight(24 * zEff) end
    if gripBtn then gripBtn:SetSize(16 * zEff, 16 * zEff) end
end

local function T(key, r, g, b, x, y)
    local f = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    F(f, 12)
    fontTone[f] = r == HC.dim[1] and g == HC.dim[2] and b == HC.dim[3] and "muted" or "ink"
    f:SetPoint("TOPLEFT", x, y)
    f:SetJustifyH("LEFT")
    f:SetWordWrap(true)
    -- 宽度按左边界反推,右边永远留 PAD+2,任何缩放下都不会顶出外框
    local w = BASE_W - (x or PAD) - PAD - 2
    if w < 40 then w = 40 end
    f:SetWidth(w)
    texts[key] = f
    return f
end

-- 统一暗黑卡片:只用 BACKGROUND 纹理,永远在所有文字下面
-- v4.40: 卡色统一 —— 结构一律 HC.card,标题一律 HC.title,传入 color 只作兼容保留
local function MakeCard(key, color, titleText)
    local bg = content:CreateTexture(nil, "BACKGROUND")
    local bar = content:CreateTexture(nil, "BACKGROUND")
    local edge = content:CreateTexture(nil, "BACKGROUND")
    local t = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    F(t, 11)
    t:SetText(IL.Clean(titleText or ""))
    t:SetJustifyH("LEFT")
    -- 标题是静态文案,一次性按可用宽度截断,避免任何缩放下顶出卡片
    if IL.Truncate then IL.Truncate(t, IL.Clean(titleText or ""), BASE_W - PAD * 2 - 8) end
    -- 折叠按钮(卡片右上角):点一下只留标题条,省空间
    local foldBtn = CreateFrame("Button", nil, content)
    foldBtn:SetSize(16, 14)
    local fl = foldBtn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    F(fl, 10)
    fl:SetPoint("CENTER", foldBtn, "CENTER", 0, 0)
    foldBtn.label = fl
    foldBtn:SetScript("OnClick", function()
        IL.DB = IL.DB or {}
        IL.DB.hudFold = IL.DB.hudFold or {}
        IL.DB.hudFold[key] = not HUD.IsFolded(key)
        HUD.Refresh()
    end)

    foldBtn:Hide()
    cards[key] = { bg = bg, bar = bar, edge = edge, title = t, color = color,
                   top = 0, bottom = 0, btn = foldBtn }
    return cards[key]
end

local function UpdateFactionIcon()
    local faction = IL.DB.faction
    local icon = HUD.btnBest.factionIcon
    if icon.lastFaction == faction and faction then return end
    icon.lastFaction = faction
    if faction == "Alliance" or faction == "Horde" then
        icon:SetTexture(faction == "Alliance" and 136758 or 136759)
        icon:Show()
    else
        icon:Hide()
    end
end

local function UpdateNavButton()
    local running = IL.Nav and IL.Nav.IsAutoRunning()
    HUD.btnAuto:SetText(running and "停止导航" or "自动导航")
end

local function MakeButton(label, onClick, inset)
    local b = IL.ActionButton(content, label, inset)
    b:SetScript("OnClick", onClick)
    return b
end

local dragState = { active = false }

-- 卡片是否被玩家折叠(只留标题条)
function HUD.IsFolded(key)
    local d = IL.DB and IL.DB.hudFold
    if d and d[key] ~= nil then return d[key] end
    return key == "stat" or key == "exp" or key == "state"
end
local Folded = HUD.IsFolded

-- 收起明细时保留摘要和经验条。
local XP_BAR_HEIGHT = 19
local xpTrack, xpFill, xpFraction

-- 右侧两格固定占位，倒计时用客户端的实际到期时间。
local auraFrame
local AURA_W, AURA_H = 98, 34

local function CreateAuras()
    auraFrame = CreateFrame("Frame", "IL_HUDAuras", content)
    auraFrame:SetSize(AURA_W, AURA_H)
    auraFrame:EnableMouse(false)
    for i=1,2 do
        local icon = auraFrame:CreateTexture(nil, "ARTWORK")
        icon:SetSize(19, 19)
        icon:SetPoint("TOP", auraFrame, "TOP", (i-1.5)*AURA_W/2, 0)
        icon:SetTexCoord(.07, .93, .07, .93)
        local label = IL.Text(auraFrame, 10.5)
        label:SetPoint("TOP", icon, "BOTTOM", 0, -1)
        label:SetWordWrap(false)
        auraFrame[i] = {icon=icon, label=label}
    end
end

local function AuraTime(seconds)
    if not seconds then return "" end
    if seconds >= 3600 then
        return string.format("%d:%02d:%02d", math.floor(seconds/3600), math.floor(seconds/60)%60, seconds%60)
    end
    return string.format("%d:%02d", math.floor(seconds/60), seconds%60)
end

local function UpdateAuras(y)
    auraFrame:ClearAllPoints()
    auraFrame:SetPoint("TOPRIGHT", content, "TOPRIGHT", -PAD-2, y)
    auraFrame:Show()
    local palette = IL.Palette()
    for i=1,2 do
        local slot = auraFrame[i]
        local texture, active, seconds = IL.BuffAlert.HUDAura(i)
        if texture then
            slot.icon:SetTexture(texture)
            slot.icon:SetDesaturated(not active)
            slot.icon:SetAlpha(active and 1 or .60)
            slot.icon:Show()
        else
            slot.icon:Hide()
        end
        local urgent = seconds and seconds <= 60
        TextColor(slot.label, urgent and (palette.light and {0.68,0.19,0.02} or HC.warn) or palette.ink)
        slot.label:SetText(AuraTime(seconds))
    end
end

local function WindowOpacity()
    return math.max(0.3, math.min(1, tonumber(IL.DB and IL.DB.hudOpacity) or 1))
end

-- 动画只在透明度变化时运行，缩放手柄独占外框的 OnUpdate。
local hoverOwner
local fadeFrom, fadeTo, fadeElapsed

local function SetWindowAlpha(value)
    content:SetScript("OnUpdate", nil)
    if frame.ilFade then frame.ilFade:Stop() end
    frame:SetAlpha(value)
end

local function TickOpacity(_, elapsed)
    fadeElapsed = fadeElapsed + elapsed
    local t = math.min(1, fadeElapsed / 0.16)
    local eased = t * t * (3 - 2 * t)
    frame:SetAlpha(fadeFrom + (fadeTo - fadeFrom) * eased)
    if t >= 1 then content:SetScript("OnUpdate", nil) end
end

local function FadeTo(target)
    local current = frame:GetAlpha()
    SetWindowAlpha(current)
    if math.abs(current - target) < 0.001 then
        frame:SetAlpha(target)
        return
    end
    fadeFrom, fadeTo, fadeElapsed = current, target, 0
    content:SetScript("OnUpdate", TickOpacity)
end

local function EnterWindow(owner)
    hoverOwner = owner
    FadeTo(1)
end

local function LeaveWindow(owner)
    if owner ~= hoverOwner then return end
    hoverOwner = nil
    FadeTo(WindowOpacity())
end

local function WatchHover(widget)
    widget:HookScript("OnEnter", EnterWindow)
    widget:HookScript("OnLeave", LeaveWindow)
    for _, child in ipairs({widget:GetChildren()}) do WatchHover(child) end
end

function HUD.ApplyAppearance()
    if not bgTex or not xpFill then return end
    local palette = IL.Palette()
    -- 在父框统一设置，所有子控件只继承一次透明度。
    SetWindowAlpha(hoverOwner and 1 or WindowOpacity())
    local function color(texture, rgb, alpha)
        texture:SetColorTexture(rgb[1], rgb[2], rgb[3], alpha)
    end
    local ink = palette.ink or HC.title
    local muted = palette.muted or HC.dim
    local isLight = palette.light == true
    color(bgTex, palette.background, 1)
    color(headerTex, palette.header, 1)
    for key, card in pairs(cards) do
        color(card.bg, palette.header, 1)
        color(card.bar, key == "exp" and palette.progress or palette.tint, 1)
        color(card.edge, palette.tint, 0.7)
    end
    color(xpTrack, isLight and {0.23, 0.27, 0.32} or palette.background, 1)
    -- 经验文字横跨填充和底槽，亮色主题也保留深色底和白字。
    local c = palette.progress
    local shade = math.min(1, .50 / math.max(.01, .213*c[1]+.715*c[2]+.072*c[3]))
    xpFill:SetColorTexture(c[1]*shade, c[2]*shade, c[3]*shade, 1)

    local modeChanged = isLight ~= lightText
    lightText = isLight
    for fs, size in pairs(fontBase) do
        TextColor(fs, fontTone[fs] == "muted" and muted or ink)
        if modeChanged then
            IL.SetFont(fs, size * HUD.TextScale(), FontFlags())
            if not isLight then
                fs:SetShadowColor(0, 0, 0, 0.65)
                fs:SetShadowOffset(1, -1)
            end
        end
    end
    TextColor(texts.skinMain, SkinColor(palette))
    gripTex:SetVertexColor(ink[1], ink[2], ink[3], 1)
    gripTex:SetAlpha(0.85)
end
local function Summary(key, label)
    local title = cards[key].title
    title:SetWidth(BASE_W - PAD * 2 - 24)
    title:SetWordWrap(true)
    title:SetText(IL.Clean(label))
end

-- 卡片顶部对齐:记下顶部位置,排一个同色小标题(与正文同一左边界)
local function Begin(key, y)
    local c = cards[key]
    c.top = y + 3
    c.title:ClearAllPoints()
    c.title:SetPoint("TOPLEFT", PAD + 2, y - 2)
    if c.btn then
        c.btn:ClearAllPoints()
        c.btn:SetPoint("TOPLEFT", BASE_W - PAD - 16, y - 1)
        c.btn:Show()
        if c.btn.label then
            c.btn.label:SetText(Folded(key) and "+" or "-")
        end
    end
    return y - math.max(22, c.title:GetStringHeight() + 9)
end

-- 卡片结束:按实际内容高度画底色/左色条/顶边
-- v4.5.4: 只用 TOPLEFT + SetSize 定位,不再用 SetPoint("TOPRIGHT", 数字, y)
--   (那个写法是相对父框"右上角"再偏移,会把卡片一路拉到面板外面去)
local function Finish(key, y, x0, x1)
    local c = cards[key]
    c.bottom = y + 2
    local h = c.top - c.bottom
    if h < 6 then
        -- 内容全空:背景/色条/边框/标题/折叠按钮全部藏掉,不留空卡
        c.bg:Hide(); c.bar:Hide(); c.edge:Hide()
        if c.title then c.title:Hide() end
        if c.btn then c.btn:Hide() end
        c.left, c.right, c.w, c.h = 0, 0, 0, 0
        return
    end
    if h < 18 then h = 18 end
    local left = (x0 or PAD) - 5
    local right = (x1 or (BASE_W - PAD)) + 5
    if left < 2 then left = 2 end
    if right > BASE_W - 4 then right = BASE_W - 4 end
    local w = right - left
    if w < 40 then w = 40 end
    c.left, c.right, c.w, c.h = left, right, w, h
    c.bg:ClearAllPoints()
    c.bg:SetPoint("TOPLEFT", left, c.top)
    c.bg:SetSize(w, h)
    c.bar:ClearAllPoints()
    c.bar:SetPoint("TOPLEFT", left, c.top)
    c.bar:SetSize(3, h)
    c.edge:ClearAllPoints()
    c.edge:SetPoint("TOPLEFT", left, c.top)
    c.edge:SetSize(w, 1)
end

-- ============================================================
-- 流式布局:所有元素从上往下排,每行高度按换行后的实际高度取.
-- ============================================================
local function Layout()
    if not frame or not content then return end
    local W = BASE_W - PAD * 2
    local y = -30

    local function SH(f)
        if not f then return 0 end
        local h = f:GetStringHeight()
        if not h or h <= 0 then h = 14 end
        return h
    end
    local function Empty(f)
        return (not f) or (f:GetText() or "") == ""
    end
    local function Put(f, x, gap)
        if Empty(f) then
            if f then f:Hide() end
            return
        end
        f:Show()
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", x or PAD, y)
        y = y - SH(f) - (gap or 3)
    end

    if texts.title then
        texts.title:Show()
        texts.title:ClearAllPoints()
        texts.title:SetPoint("TOPLEFT", PAD, -5)
    end

    y = math.min(y, -12 - SH(texts.title))
    y = Begin("exp", y)
    if xpFraction then
        xpTrack:Show()
        xpTrack:ClearAllPoints()
        xpTrack:SetPoint("TOPLEFT", PAD + 2, y)
        local height = math.max(XP_BAR_HEIGHT, SH(texts.xp) + 7)
        xpTrack:SetSize(W - 4, height)
        xpFill:SetHeight(height)
        texts.xp:Show()
        xpFill:SetWidth(math.max(1, (W - 4) * xpFraction))
        if xpFraction > 0 then xpFill:Show() else xpFill:Hide() end
        y = y - height - 6
    else
        texts.xp:Hide()
        xpTrack:Hide()
        xpFill:Hide()
    end
    local function Details(key, ...)
        for i = 1, select("#", ...) do
            local f = select(i, ...)
            if Folded(key) then f:Hide() else Put(f, PAD + 2, 4) end
        end
        Finish(key, y)
        y = y - 9
    end
    if xpFraction and not Folded("exp") then
        local top = y
        local leftW = W - 4 - AURA_W - 6
        texts.detail:SetWidth(leftW)
        texts.mobxp:SetWidth(leftW)
        Put(texts.detail, PAD + 2, 4)
        Put(texts.mobxp, PAD + 2, 4)
        y = math.min(y, top - AURA_H - 2)
        UpdateAuras(top - (top - y - AURA_H - 2)/2)
    else
        texts.detail:Hide()
        texts.mobxp:Hide()
        auraFrame:Hide()
    end
    Finish("exp", y)
    y = y - 9
    y = Begin("state", y)
    Put(texts.skinMain, PAD + 2, 4)
    Details("state", texts.line)
    y = Begin("stat", y)
    Details("stat", texts.pace, texts.stats, texts.time, texts.spellDmg, texts.physDmg,
        texts.total, texts.goldLoot, texts.goldTotal, texts.goldSell)


    UpdateNavButton()
    local gap = 7
    local bw = (W - gap * 2) / 3
    for i, button in ipairs({HUD.btnAuto, HUD.btnBest, HUD.btnPanel}) do
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", PAD + (i - 1) * (bw + gap), y)
        button:SetSize(bw, 22)
    end
    y = y - 25

    contentH = math.max(160, -y + PAD)
    if content.SetSize then content:SetSize(BASE_W, contentH) end
    ApplyZoom(Cfg())
end

function HUD.Init()
    if frame then return end
    local z = Cfg()

    frame = CreateFrame("Frame", "IL_HUD", UIParent)
    frame:SetSize(BASE_W * z, BASE_H * z)
    if IL.GetUIScale then frame:SetScale(IL.GetUIScale()) end
    frame:SetPoint("LEFT", 10, 0)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    bgTex = frame:CreateTexture(nil, "BACKGROUND")
    bgTex:SetAllPoints(frame)
    local header = frame:CreateTexture(nil, "ARTWORK")
    header:SetPoint("TOPLEFT", 1, -1)
    header:SetPoint("TOPRIGHT", -1, -1)
    header:SetHeight(24)
    headerTex = header

    content = CreateFrame("Frame", nil, frame)
    content:SetSize(BASE_W, BASE_H)
    content:SetPoint("TOPLEFT", 0, 0)
    content:EnableMouse(true)

    local close = IL.CloseButton(content)
    close:SetSize(22, 22)
    close:SetPoint("TOPRIGHT", -2, -1)
    close:SetScript("OnClick", function() HUD.Hide() end)

    T("title", HC.title[1], HC.title[2], HC.title[3], PAD, -5):SetText("升级追踪")
    local progress = MakeCard("exp", SEC.exp, "等待经验数据")
    F(progress.title, 17)
    xpTrack = content:CreateTexture(nil, "BORDER")
    xpFill = content:CreateTexture(nil, "ARTWORK")
    xpFill:SetPoint("TOPLEFT", xpTrack, "TOPLEFT", 0, 0)
    xpFill:SetHeight(XP_BAR_HEIGHT)
    xpTrack:Hide()
    xpFill:Hide()
    MakeCard("state", SEC.state, "刷怪区域")
    MakeCard("stat", SEC.stat, "本次击杀 0 只")

    T("line", HC.dim[1], HC.dim[2], HC.dim[3], PAD, -54)
    -- v4.44:身份卡按职业显示伤害(法系看 spellDmg,物理看 physDmg,另一行填"-")
    T("spellDmg", HC.text[1], HC.text[2], HC.text[3], PAD, -72)
    T("physDmg", HC.text[1], HC.text[2], HC.text[3], PAD, -90)
    texts.xp = IL.Text(content, 11, "OVERLAY")
    IL.SetFont(texts.xp, 11 * HUD.TextScale(), "OUTLINE")
    texts.xp:SetTextColor(1, 1, 1)
    texts.xp:SetPoint("CENTER", xpTrack, "CENTER", 0, 0)
    texts.xp:SetJustifyH("CENTER")
    texts.xp:SetWordWrap(false)
    CreateAuras()
    T("mobxp", HC.ok[1], HC.ok[2], HC.ok[3], PAD, -256)
    T("detail", HC.dim[1], HC.dim[2], HC.dim[3], PAD, -302)

    T("time", HC.dim[1], HC.dim[2], HC.dim[3], PAD, -320)
    T("stats", HC.dim[1], HC.dim[2], HC.dim[3], PAD, -356)
    T("pace", HC.dim[1], HC.dim[2], HC.dim[3], PAD, -356)
    T("total", SEC.stat[1], SEC.stat[2], SEC.stat[3], PAD, -374)
    -- v4.48:本次统计卡底部三行金币收益(流式布局,空值自动收起)
    -- 面额由钱币图标区分。
    T("goldLoot", HC.text[1], HC.text[2], HC.text[3], PAD, -392)
    T("goldTotal", HC.text[1], HC.text[2], HC.text[3], PAD, -410)
    T("goldSell", HC.text[1], HC.text[2], HC.text[3], PAD, -428)

    T("skinMain", HC.ok[1], HC.ok[2], HC.ok[3], PAD, -378)


    HUD.btnAuto = MakeButton("自动导航", function()
        local nav = IL.Nav
        if not nav then return end
        if nav.IsAutoRunning() then
            nav.SetFollow(false)
        else
            local seg = IL.UI and IL.UI.CurrentSeg()
            if seg then
                nav.SetFollow(true)
                nav.StartAuto(seg, IL.DB.faction)
            else
                print("[纯打怪升级] 路线暂无怪点，请在路线页选择地图")
            end
        end
        UpdateNavButton()
    end)
    HUD.btnBest = MakeButton("5天满级", function()
        -- 和后台面板的[自动匹配]走同一套:三个字段一起清,
        -- 否则之前手动选过图(forceMap 还在)会看起来"没切到最优"
        IL.Core.SyncIdentity()
        UpdateFactionIcon()
        IL.Core.UseOptimalRoute()
        -- 按当前阵营选 5 天路线(部落 BL / 联盟 LM),并明确告诉玩家切到了哪条
        local planName = (IL.Core and IL.Core.PlanName and IL.Core.PlanName(IL.DB.faction)) or "5天满级"
        local seg = IL.UI.CurrentSeg()
        if IL.UI.ApplyRoute then IL.UI.ApplyRoute(seg, true) end
        if IL.Nav and IL.Nav.SetFollow then IL.Nav.SetFollow(true) end
        if not (seg and IL.Nav and IL.Nav.StartAuto and IL.Nav.StartAuto(seg, IL.DB.faction)) then
            print("|cff8fbad1[纯打怪升级]|r 路线：" .. planName)
        end
        UpdateNavButton()
    end, 8)
    local icon = HUD.btnBest:CreateTexture(nil, "OVERLAY")
    icon:SetPoint("LEFT", 9, 0)
    icon:SetSize(16, 16)
    HUD.btnBest.factionIcon = icon
    UpdateFactionIcon()
    HUD.btnPanel = MakeButton("打开面板", function()
        IL.UI.Toggle()
    end)
    -- v4.10.9: 删掉了早期把 btnX 写成全局的兼容赋值(污染 _G,且全项目已无裸引用)

    -- 右下角缩放手柄:按住拖动 = 整框等比缩放
    local grip = CreateFrame("Button", nil, frame)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    grip:SetFrameLevel(frame:GetFrameLevel() + 2)
    gripTex = grip:CreateTexture(nil, "OVERLAY")
    gripTex:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    gripTex:SetAllPoints(grip)
    gripBtn = grip
    grip:SetScript("OnEnter", function()
        gripTex:SetAlpha(1)
    end)
    grip:SetScript("OnLeave", function() gripTex:SetAlpha(0.85) end)

    local function StopDrag()
        dragState.active = false
        frame:SetScript("OnUpdate", nil)
    end

    local function UpdateDrag()
        if not dragState.active then return end
        -- 鼠标移出常驻框再松手时 OnMouseUp 收不到,按"按键已松开"收尾
        if type(_G.IsMouseButtonDown) == "function" and not _G.IsMouseButtonDown("LeftButton") then
            StopDrag()
            ApplyZoom(Cfg())
            HUD.Refresh()
            return
        end
        local es = frame:GetEffectiveScale()
        if not es or es <= 0 then return end
        local cx, cy = GetCursorPosition()
        if type(cx) ~= "number" or type(cy) ~= "number" then StopDrag(); return end
        cx, cy = cx / es, cy / es
        local dx = cx - dragState.x
        local dy = dragState.y - cy
        local zw = dragState.z + dx / BASE_W
        local zh = dragState.z + dy / BASE_H
        local zz = (math.abs(zw - dragState.z) >= math.abs(zh - dragState.z)) and zw or zh
        ApplyZoom(zz)
    end

    grip:SetScript("OnMouseDown", function(self, button)
        if button ~= "LeftButton" then return end
        local es = frame:GetEffectiveScale()
        if not es or es <= 0 then return end
        local cx, cy = GetCursorPosition()
        if type(cx) ~= "number" or type(cy) ~= "number" then return end
        dragState.active = true
        dragState.x, dragState.y = cx / es, cy / es
        dragState.z = Cfg()
        frame:SetScript("OnUpdate", UpdateDrag)
    end)
    grip:SetScript("OnMouseUp", function(self, button)
        if button ~= "LeftButton" then return end
        StopDrag()
        ApplyZoom(Cfg())
        HUD.Refresh()
    end)

    WatchHover(frame)
    frame:SetScript("OnHide", function()
        hoverOwner = nil
        SetWindowAlpha(WindowOpacity())
    end)
    IL.BindWindowPosition(frame, "hudPos", content, dragState)
    HUD.ApplyAppearance()
    ApplyZoom(z)
    if IL.instancePaused or IL.DB.hudShow == false then frame:Hide() else frame:Show() end
end

function HUD.SetSize(w, h)    HUD.Init()
    w = tonumber(w)
    if w then
        ApplyZoom(w / BASE_W)
        HUD.Refresh()
    end
    local z = Cfg()
    print(string.format("[纯打怪升级] 常驻框 %.0f × %.0f · 缩放 %.2f", BASE_W * z, contentH * z, z))
end

function HUD.SetFontScale(s, silent)
    HUD.Init()
    s = tonumber(s)
    if not s then return end
    ApplyZoom(s)
    HUD.Refresh()
    if not silent then print(string.format("[纯打怪升级] HUD 缩放 %.2f", Cfg())) end
end

-- 只改文字大小(不改变框宽):行距与色块由 Layout 实测自动跟随,所以不会溢出
function HUD.SetTextScale(s, silent)
    HUD.Init()
    s = tonumber(s)
    if not s then return end
    if s < 0.8 then s = 0.8 end
    if s > 1.6 then s = 1.6 end
    IL.DB.hudTextScale = s
    IL.SetFont(texts.xp, 11 * s, "OUTLINE")
    for fs, base in pairs(fontBase) do
        IL.SetFont(fs, base * s, FontFlags())
    end
    HUD.Refresh()
    if not silent then
        print(string.format("[纯打怪升级] 常驻框字号 %.2f", s))
    end
end

-- 当前字号系数 / 当前整体缩放,给设置页滑块同步用
function HUD.GetTextScale() return HUD.TextScale() end
function HUD.GetZoom()      return Cfg() end

function HUD.ResetLayout()
    HUD.Init()
    IL.DB.hudZoom = 1
    IL.DB.hudFontScale = 1
    IL.DB.hudTextScale = 1
    for fs, base in pairs(fontBase) do IL.SetFont(fs, base, FontFlags()) end
    ApplyZoom(1)
    HUD.Refresh()
    print("[纯打怪升级] 常驻框已恢复默认")
end

function HUD.GetLayout()
    local z = lastZEff or Cfg()
    return BASE_W * z, contentH * z, z
end

-- 布局自检:卡片是否都画在常驻框宽度以内(正常返回空表),/il uicheck 会一起打印.
-- v4.5.4 加:之前卡片用 SetPoint("TOPRIGHT", 数字, y) 会跑到框外,靠这个能立刻发现.
function HUD.LayoutCheck()
    local bad = {}
    for k, c in pairs(cards) do
        if c.left and c.right then
            if c.left < 0 or c.right > BASE_W then
                bad[#bad + 1] = string.format("常驻框卡片 %s: %.0f..%.0f 超出 0..%.0f",
                    tostring(k), c.left, c.right, BASE_W)
            end
        end
    end
    return bad, BASE_W
end

function HUD.PauseForInstance()
    if ticker then ticker:Cancel(); ticker=nil end
    if frame then frame:Hide() end
end

function HUD.Show()
    if IL.instancePaused then return end
    HUD.Init()
    if not ticker then ticker = C_Timer.NewTicker(0.5, function() pcall(HUD.Refresh) end) end
    if IL.KillAlert and IL.KillAlert.IsShown() then IL.KillAlert.Apply() end
    IL.DB.hudShow = true
    frame:Show()
    IL.FadeIn(frame, hoverOwner and 1 or WindowOpacity())
    ApplyZoom(Cfg())
    HUD.Refresh()
    if IL.UI and IL.UI.Refresh then IL.UI.Refresh() end
end

function HUD.Hide()
    HUD.Init()
    IL.DB.hudShow = false
    frame:Hide()
    if IL.UI and IL.UI.Refresh then IL.UI.Refresh() end
end

function HUD.Toggle()
    if not frame or not frame:IsShown() then HUD.Show() else HUD.Hide() end
end

function HUD.IsShown()
    return frame and frame:IsShown() or false
end

function HUD.ApplyScale(s)
    if not frame then return end
    frame:SetScale(s or 1)
    ApplyZoom(Cfg())
end

-- ============================================================
-- 身份卡伤害行(v4.44):按当前职业只显示一种伤害,另一种填"-".
--   纯法系(法师/术士/牧师)   -> 显示法术伤害,物理填"-"
--   纯物理(战士/潜行者/猎人) -> 显示物理伤害,法术填"-"
--   混合(圣骑/萨满/德鲁伊)或职业读不到 -> 两种数值比大小,大的那种显示
-- 数值全走 pcall + IL.Num:私服缺 API / secret 值时当读不到,绝不崩.
-- ============================================================
local CASTER_CLASS = { MAGE = true, WARLOCK = true, PRIEST = true }
local PHYS_CLASS   = { WARRIOR = true, ROGUE = true, HUNTER = true }

-- v4.49:战斗中客户端把这些数值 API 标成 secret,IL.Num 会过滤成 nil,
-- 导致伤害行在进入战斗时变"-".这里记住"上次读到的有效值":
--   读到有效数值 -> 更新缓存;读不到(战斗中 secret/缺 API) -> 返回缓存保持住.
-- 只在 HUD 进程内缓存,换职业/角色时按 token 清空,不写盘.
local dmgCache = { token = nil, sp = nil, lo = nil, hi = nil, ap = nil, ranged = false }
function HUD.ResetDamageCache()
    dmgCache.token, dmgCache.sp, dmgCache.lo, dmgCache.hi, dmgCache.ap = nil, nil, nil, nil, nil
    dmgCache.ranged = false
end

local function SpellDamageNum()
    -- 人物面板上那行「法术伤害」是**通用法术加成**(适用所有系),对应 GetSpellBonusDamage(1)
    -- (1=普通/Physical,即不含系别专属加成的基准值).鼠标悬浮看到的火焰/暗影等是**各系专属**
    -- 加成,通常 >= 通用值(装备+火焰伤害只会抬高火焰那一系).所以必须读 1,不能取 2..7 的最大值,
    -- 否则会把最高的某一系(如火焰 361)当成面板值(246)显示出来.
    local fresh
    if type(GetSpellBonusDamage) == "function" then
        local ok, v = pcall(GetSpellBonusDamage, 1)
        if ok then
            local n = IL.Num(v)
            if n and n > 0 then fresh = n end
        end
        if not fresh then
            -- 极老客户端 1 返回 0/读不到时,退回各系最小值:通用加成是所有系的下限,
            -- 专属加成只会抬高个别系,故最小值最接近面板的通用值(仍不能取 max).
            local lo
            for school = 2, 7 do
                local ok2, v2 = pcall(GetSpellBonusDamage, school)
                if ok2 then
                    local n = IL.Num(v2)
                    if n and n >= 0 and (not lo or n < lo) then lo = n end
                end
            end
            fresh = lo
        end
    end
    if fresh ~= nil then
        dmgCache.sp = fresh       -- 读到有效值(含 0)就更新
        return fresh
    end
    return dmgCache.sp            -- 战斗中 secret/缺 API:保持上次有效值
end

local function PhysDamageNums(preferRanged)
    -- 显示用伤害区间 low-high;比较用攻击强度(和法伤量纲更接近),拿不到再用伤害上限.
    -- 猎人主输出是远程,优先 UnitRangedDamage(1.12 有),拿不到再退回近战 UnitDamage.
    local lowN, highN, apN, gotRanged
    if preferRanged and type(UnitRangedDamage) == "function" then
        -- 1.12: UnitRangedDamage 返回 speed,lowDmg,hiDmg,posBuff,negBuff,percent
        -- (首个是武器速度,不是伤害!近战 UnitDamage 首个才是 lowDmg,别混).
        local ok, speed, rlo, rhi = pcall(UnitRangedDamage, "player")
        if ok then lowN, highN = IL.Num(rlo), IL.Num(rhi) end
        if lowN and highN then gotRanged = true end
    end
    -- 猎人进战后远程变 secret 时,远程这次读不到(gotRanged=false),但缓存里是上次的远程伤害:
    -- 此时不要退回近战 UnitDamage(那会跳成另一套数值),保持缓存的远程值.
    local keepRanged = preferRanged and not gotRanged and dmgCache.ranged and dmgCache.lo and dmgCache.hi
    if not gotRanged and not keepRanged and type(UnitDamage) == "function" then
        local ok, lo, hi = pcall(UnitDamage, "player")
        if ok then lowN, highN = IL.Num(lo), IL.Num(hi) end
    end
    if type(UnitAttackPower) == "function" then
        -- 经典旧世返回 base,posBuff,negBuff(第 3 个已是带符号的负增益),直接相加即有效 AP
        local ok, base, posBuff, negBuff = pcall(UnitAttackPower, "player")
        if ok then
            local b, p, n = IL.Num(base), IL.Num(posBuff), IL.Num(negBuff)
            if b or p or n then apN = (b or 0) + (p or 0) + (n or 0) end
        end
    end
    -- v4.49:战斗中读不到就保持上次有效值;读到(含合法 0)才更新缓存.
    if lowN ~= nil then dmgCache.lo = lowN; dmgCache.ranged = gotRanged and true or false end
    if highN ~= nil then dmgCache.hi = highN end
    if apN ~= nil then dmgCache.ap = apN end
    if lowN == nil then lowN = dmgCache.lo end
    if highN == nil then highN = dmgCache.hi end
    if apN == nil then apN = dmgCache.ap end
    local cmp = apN
    if (not cmp or cmp <= 0) and highN then cmp = highN end
    return lowN, highN, cmp
end

function HUD.DamageLines()
    local token
    if type(UnitClass) == "function" then
        local ok, eng = pcall(function()
            local _, e = UnitClass("player")
            if type(e) == "string" then return e:upper() end
        end)
        if ok then token = eng end
    end
    -- 换职业/换角色:旧缓存不再适用,清空;职业读不到(token=nil)时保留缓存.
    if token and dmgCache.token and token ~= dmgCache.token then
        HUD.ResetDamageCache()
    end
    if token then dmgCache.token = token end

    local spNum = SpellDamageNum()
    local lo, hi, phNum = PhysDamageNums(token == "HUNTER")
    -- 0 是有效读数(裸装法系法伤就是 0),必须显示 +0,不能当读不到而填"-"
    local spText = (spNum and spNum >= 0) and ("+" .. math.floor(spNum + 0.5)) or nil
    local phText
    if lo and hi and lo >= 0 and hi >= lo then
        -- 对齐 1.12 人物面板 PaperDollFrame_SetDamage 的取整口径:
        --   displayMin = max(floor(minDamage), 1)
        --   displayMax = max(ceil(maxDamage), 1)
        -- 不能用四舍五入 floor(x+0.5):面板是"下限向下取整、上限向上取整",
        -- 否则实际 20.6-40.4 会显示成 21-40,和面板的 20-41 对不上.
        local dmin = math.max(math.floor(lo), 1)
        local dmax = math.max(math.ceil(hi), 1)
        if dmax < dmin then dmax = dmin end
        phText = string.format("%d-%d", dmin, dmax)
    elseif phNum and phNum > 0 then
        phText = "AP " .. math.floor(phNum + 0.5)
    end

    local showSpell
    if token and CASTER_CLASS[token] then
        showSpell = true
    elseif token and PHYS_CLASS[token] then
        showSpell = false
    else
        -- 混合职业/职业读不到:谁的数值大显示谁;都没有就落到法术行(填"-")
        showSpell = (spNum or 0) >= (phNum or 0)
    end

    local spellLine = "法术伤害: " .. (showSpell and (spText or "-") or "-")
    local physLine  = "物理伤害: " .. ((not showSpell) and (phText or "-") or "-")
    return spellLine, physLine
end

-- 金币收益三行文本(v4.48):抽出来便于自检断言,和 Refresh 用同一份逻辑.
function HUD.GoldLines()
    if not IL.Stats or not IL.Stats.Gold then return nil, nil, nil end
    local GT = IL.Stats.GoldText or tostring
    local loot, sell, lastLoot = IL.Stats.Gold()
    return "本次拾取: " .. GT(lastLoot),
           "累计拾取: " .. GT(loot),
           "累计卖货: " .. GT(sell)
end

function HUD.Refresh()
    if IL.instancePaused or not frame or not IL.DB then return end
    local maxW = BASE_W - PAD * 2 - 4

    if not Folded("stat") then
        local spell, phys = HUD.DamageLines()
        Fit(texts.spellDmg, not spell:match("%-+$") and spell or "", maxW)
        Fit(texts.physDmg, not phys:match("%-+$") and phys or "", maxW)
        local l1, l2, l3 = HUD.GoldLines()
        Fit(texts.goldLoot, l1, maxW)
        Fit(texts.goldTotal, l2, maxW)
        Fit(texts.goldSell, l3, maxW)
    end

    local state = IL.Core.GetPlayerState()
    if not state then
        xpFraction = nil
        Summary("exp", "等待经验数据")
        Summary("state", "等待区域数据")
        texts.title:SetText("升级追踪")
        for _, f in ipairs({texts.xp, texts.detail, texts.mobxp, texts.time, texts.line, texts.skinMain}) do
            f:SetText("")
        end
        Layout()
        return
    end
    texts.title:SetText(string.format("升级追踪    %d 级", state.level))
    local db = IL.DB
    UpdateFactionIcon()
    local seg = IL.Core.GetActiveRoute(state.level, db.faction, db)

    -- v4.23.0:默认跟随路线 —— 屏幕端算出"当前段"后直接挂上自动导航,
    -- 玩家不用点[自动导航];升级换段时自动从新段第 1 步重来(同一段不重启).
    -- 手动[停止导航]会把 navFollow 关掉,这里就不再自动挂.
    if IL.Nav and IL.Nav.FollowActive then pcall(IL.Nav.FollowActive, seg, db.faction) end

    -- 本次登录的打怪统计
    if texts.stats and IL.Core.GetKillStat then
        local nk, kxp, _, ksecs, kph = IL.Core.GetKillStat()
        local function Num(v)
            local str = tostring(math.floor(v or 0))
            local out = str:reverse():gsub("(%d%d%d)", "%1,"):reverse()
            out = out:gsub("^,", "")
            return out
        end
        local r5, r15 = 0, 0
        if IL.Pace then r5, r15 = IL.Pace.Rates() end
        if r15 > 0 then
            local mark = ""
            if r5 > 0 and r5 >= r15 * 1.15 then mark = "  ↑"
            elseif r5 > 0 and r5 <= r15 * 0.85 then mark = "  ↓" end
            Summary("stat", "近15分  " .. Num(r15) .. " XP/小时" .. mark)
        else
            Summary("stat", string.format("本次 %d 只    %s XP/小时", nk, Num(kph)))
        end
        local session = r15 > 0 and string.format("本次 %d 只 · %s XP · %s XP/小时", nk, Num(kxp), Num(kph))
            or ("本次获得 " .. Num(kxp) .. " XP")
        Fit(texts.stats, session, maxW)
        Fit(texts.pace, r5 > 0 and ("近5分 " .. Num(r5) .. " XP/小时") or "", maxW)
    end

    -- 累计击杀(v4.6,本插件自建,一定有数)
    if texts.total and IL.Stats then
        local c = IL.Stats.Count()
        local Comma = IL.Stats.Comma or tostring
        if (c.kills or 0) > 0 then
            Fit(texts.total, string.format("累计 %s 只 / 不同 %d 种 / 小动物 %s",
                Comma(c.kills), c.kinds or 0, Comma(c.critters or 0)), maxW)
        else
            Fit(texts.total, "累计: 打死第一只怪开始统计", maxW)
        end
    end

    if seg then
        local lo, hi = IL.Core.SegMobRange(seg)

        -- "部落-杜隆塔尔线 [主线]"是旧的线路概念,现在只有两种模式:
        --   自动匹配(按种族+等级挑最优) / 手动选图(玩家自己点)
        local modeName = IL.Core.RouteModeName(db)
        -- 1-12 级每条种族线走的出生图不同:把种族写上,玩家一眼知道"是按我种族选的"
        if state.level <= 12 and IL.Core.GetRaceInfo then
            local rn = select(1, IL.Core.GetRaceInfo())
            if rn and rn ~= "" then modeName = modeName .. "(" .. rn .. ")" end
        end
        local lineTxt = modeName
        -- 5 天满级路线:段上带 day 就显示"第N天",一眼知道今天该打到哪
        if seg.day then
            lineTxt = lineTxt .. string.format("   第%d天", seg.day)
        end
        local travel = db.navFollow and IL.Travel and IL.Travel.Hint and IL.Travel.Hint(seg.mapID)
        Fit(texts.line, lineTxt, maxW)


        -- 区域行带上这张图的怪等级区间,一眼知道该不该在这打
        local bandTxt = ""
        if lo and hi then
            bandTxt = (lo == hi) and string.format("  %d级", lo)
                or string.format("  %d-%d级", lo, hi)
        end
        Summary("state", travel or ((seg.map or "刷怪区域") .. bandTxt))
    else
        local hardcore = IL.Core.IsHardcore(db)
        local message = "暂无推荐区域"
        if hardcore then
            message = state.level < 6 and "6 级起提供安全怪点" or "暂无安全怪点"
        end
        Summary("state", message)
        texts.line:SetText(hardcore and "一命安全线" or "")
    end

    local skin = IL.Skin and IL.Skin.Get()
    if skin and skin.found then
        local hi
        if seg then hi = select(2, IL.Core.SegMobRange(seg)) end
        skinWarning = hi and hi > skin.maxMob
        TextColor(texts.skinMain, SkinColor(IL.Palette()))
        Fit(texts.skinMain, string.format("剥皮 %d/%d    可剥至 %d 级", skin.skill, skin.max, skin.maxMob), maxW)
    else
        texts.skinMain:SetText("")
    end

    if state.isMax then
        Summary("exp", "已满级")
        xpFraction = nil
        for _, f in ipairs({texts.xp, texts.detail, texts.mobxp, texts.time, texts.line}) do
            f:SetText("")
        end
    else
        xpFraction = state.maxXP > 0 and math.min(1, math.max(0, state.curXP / state.maxXP)) or 0
        texts.xp:SetText(string.format("%.1f%%    差 %d XP", 100 * xpFraction, state.need))
        local seconds, label = IL.Core.KillTime(state.level)
        local cost = seconds and string.format("%s %.1f 秒", label, seconds) or ""
        local calc = IL.Core.KillEstimate(state, db, seg)
        local kills = tonumber(db.killCount) or 0
        if calc.valid then
            local measured = IL.Pace and IL.Pace.Minutes(calc.kills, state.level)
            local minutes = measured or calc.minutes or 0
            Summary("exp", string.format("还需 %d 只    约 %.1f 分钟", calc.kills, minutes))
            Fit(texts.detail, string.format("本级 %d / %d 只    %s%d XP/只", kills, kills + calc.kills,
                calc.approx and "≈" or "", calc.base), maxW)
            local bonus = calc.doubled > 0 and ("双倍 " .. calc.doubled .. " 只") or ""
            Fit(texts.mobxp, cost .. (cost ~= "" and bonus ~= "" and "    " or "") .. bonus, maxW)
        else
            Summary("exp", db.mode == "manual" and "请填写每只经验" or "等待怪物经验")
            Fit(texts.detail, "本级已击杀 " .. kills .. " 只", maxW)
            Fit(texts.mobxp, cost, maxW)
        end
        local elapsed = IL.Leveling and IL.Leveling.GetElapsed and IL.Leveling.GetElapsed()
        Fit(texts.time, elapsed and ("本级战斗 " .. IL.Leveling.FormatDuration(elapsed)) or "", maxW)
    end
    Layout()
end
