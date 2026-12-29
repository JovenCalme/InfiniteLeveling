-- InfiniteLeveling / UI.lua
-- 原生 WoW UI,无第三方库依赖.
-- 主面板采用顶部 TAB 分页:概览 / 路线 / 导航 / 记录 / 设置...;
-- v4.40 起后台端与屏幕端共用 Util.lua 的 IL.Theme 暗黑主题:卡片统一石板暗色,
-- 标题统一冷银白,只有语义色(正常/提醒/警告)保留对比;字体统一走 IL.SetFont.

local addonName, IL = ...

IL.UI = {}
local UI = IL.UI

local frame
local fs = {}          -- 文本控件

local modeButtons = {}
local inputs = {}
local sliders = {}     -- 滑块(设置页:目标窗口/导航箭头大小)
local calcBox          -- 计算框
local layoutRefs = { btns = {} }
local pages, contents  -- 分页宿主 / 可滚动内容层
local cards = {}       -- 统一暗黑功能卡片(Relayout 时同步宽度)
local recRows = {}     -- 记录页:每级一行
local recCard, recSumFs, recShotChk, recAnnChk

-- ===== 面板固定尺寸(用户要求:不再拖动改大小)=====
local PANEL_W, PANEL_H = 640, 700
local PAD = 16
local SCROLL_W = 22                      -- 滚动条占位
local CONTENT_W = PANEL_W - PAD * 2 - SCROLL_W   -- 内容可用宽度 586
local TIGHT_MARGIN = 8                 -- 文字底部离卡片底至少留这么多,否则放大字号必溢出
local CARD_INSET = 5                     -- 卡片左右各内缩,不贴面板边和滚动条
local TEXT_LEFT = 12                     -- 卡片内正文左边界
local TEXT_RIGHT = 12                    -- 卡片内正文右留白

-- ===== 字号系数(v4.5.5)=====
-- 后台面板是固定稿布局,单独放大字号会挤出色卡;这里用"整块等比缩放"实现
-- 字变大 + 色卡/间距/按钮一起变大,任何档位都不会跑出面板,再按屏幕夹紧防超屏.
local function FontScale()
    local s = tonumber(IL.DB and IL.DB.uiFontScale) or 1
    if s < 0.85 then s = 0.85 end
    if s > 1.6 then s = 1.6 end
    return s
end

local function FinalScale(base)
    base = tonumber(base) or 1
    local uh = (UIParent and UIParent.GetHeight and UIParent:GetHeight()) or 900
    local uw = (UIParent and UIParent.GetWidth and UIParent:GetWidth()) or 1440
    if not uh or uh <= 0 then uh = 900 end
    if not uw or uw <= 0 then uw = 1440 end
    if IL.DB and IL.DB.uiScaleAuto ~= false then
        base = math.max(base, math.min(1.08, uh * 0.90 / PANEL_H, uw * 0.90 / PANEL_W))
    end
    local s = base * FontScale()
    local maxS = math.min(uh * 0.95 / PANEL_H, uw * 0.95 / PANEL_W)
    if maxS > 0 and s > maxS then s = maxS end
    return s
end

function UI.GetFontScale() return FontScale() end

-- ===== 暗黑主题:与屏幕端共用 Util.lua 的 IL.Theme,不再各写一份 =====
local C = IL.Theme

-- 功能块只保留语义名,颜色统一:卡片结构色由 Card() 一律取 C.card/C.title,
-- 这里的色值只给块内少量正文用,避免任何一处退回旧的青绿/琥珀/紫/草绿.
local SEC = {
    state = C.accent,
    route = C.accent,
    exp   = C.accent,
    rec   = C.accent,
    skin  = C.accent,
    grey  = C.dim,
}

-- 画一块功能卡片:半透明暗底 + 顶部 1px 冷灰线 + 左侧 3px 石板色条 + 银白小标题.
-- 只用 BACKGROUND 纹理(画在父级),所以永远在所有按钮/文字下面,不会挡住内容.
-- v4.5.2: 左右各内缩 CARD_INSET,卡片不再顶到面板边框和滚动条上.
-- v4.5.4: 卡片区间记在 cards 里,CreateText 建的文字按 y 自动挂到所在卡片上,
--         /il uicheck 用它检查"文字有没有掉到卡片外面"(排版错位的根因).
-- v4.40: 卡色统一 —— 结构一律 C.card,标题一律 C.title,传入的 color 只作兼容保留.
local function Card(p, x, y, w, h, color, title)
    x = (x or 0) + CARD_INSET
    w = (w or CONTENT_W) - CARD_INSET * 2
    local cardCol = C.card
    local bg = p:CreateTexture(nil, "BACKGROUND")
    bg:SetColorTexture(cardCol[1], cardCol[2], cardCol[3], 0.075)
    bg:SetPoint("TOPLEFT", x, y)
    bg:SetSize(w, h)
    local edge = p:CreateTexture(nil, "BACKGROUND")
    edge:SetColorTexture(cardCol[1], cardCol[2], cardCol[3], 0.26)
    edge:SetPoint("TOPLEFT", x, y)
    edge:SetSize(w, 1)
    local bar = p:CreateTexture(nil, "BACKGROUND")
    bar:SetColorTexture(cardCol[1], cardCol[2], cardCol[3], 0.85)
    bar:SetPoint("TOPLEFT", x, y)
    bar:SetSize(3, h)
    local t = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    IL.SetFont(t, 13)
    -- 标题与正文同一左边界(正文 x=TEXT_LEFT),视觉上对齐
    t:SetPoint("TOPLEFT", x + TEXT_LEFT - CARD_INSET, y - 6)
    t:SetJustifyH("LEFT")
    -- 标题永远单行:不设宽度时某些环境会按默认宽折算成两行,
    -- 排版自检就会误判"标题压住内容"
    t:SetWordWrap(false)
    t:SetWidth(w - TEXT_LEFT - 6)
    t:SetTextColor(C.title[1], C.title[2], C.title[3])
    t:SetText(IL.Clean(title or ""))
    if IL.Truncate then IL.Truncate(t, IL.Clean(title or ""), w - TEXT_LEFT - 6) end
    IL.OnPalette(bar, function(palette)
        local c = palette.progress
        bg:SetColorTexture(unpack(palette.header))
        t:SetTextColor(unpack(palette.ink))
        t:SetShadowOffset(0, 0)
        bar:SetColorTexture(c[1], c[2], c[3], 0.40)
        edge:SetColorTexture(c[1], c[2], c[3], 0.12)
    end)
    local card = { bg = bg, edge = edge, bar = bar, title = t, x = x, y = y, w = w, h = h,
                   color = color, parent = p }
    cards[#cards + 1] = card
    return card
end


local TAB_LABELS = { "概览", "路线", "导航", "记录", "统计", "专业", "销毁", "寻怪", "设置", "说明" }
local NTABS = #TAB_LABELS
pages = {}
contents = {}
local tabBtns = {}
local currentTab = 1
-- 每页内容高度(记录页会按实际记录条数动态改)
local PAGE_H = { 498, 556, 430, 520, 500, 660, 730, 1070, 914, 720 }

local function CreateText(parent, key, size, r, g, b, anchor, x, y, font)
    -- 统一字体(内置黑体),并默认占满内容宽度 -> 文字自动换行
    local f = parent:CreateFontString(nil, "OVERLAY", font or "GameFontNormal")
    IL.SetFont(f, size)
    f:SetShadowOffset(0, 0)
    IL.OnPalette(f, function(p)
        f:SetTextColor(unpack(r == C.dim[1] and g == C.dim[2] and p.muted or p.ink))
    end)
    f:SetPoint(anchor or "TOPLEFT", x or 0, y or 0)
    f:SetJustifyH("LEFT")
    f:SetWordWrap(true)
    -- 宽度按左边界反推:优先用父容器实际宽度(比如计算框比页面窄),
    -- 右边永远留 TEXT_RIGHT,不会再压到卡片/面板边缘.
    local pw = CONTENT_W
    if parent then
        local ok, w = pcall(parent.GetWidth, parent)
        if ok and type(w) == "number" and w >= 120 and w < CONTENT_W then pw = w end
    end
    local w = pw - (x or 0) - TEXT_RIGHT
    if w < 60 then w = 60 end
    f:SetWidth(w)
    -- 归属:按 y 落在哪张卡片里判断(同一父页),而不是"最近一张卡".
    -- 这样补在后面才建、但坐标在第一张卡里的文字(如 mapFocusLabel)也能正确归属.
    if parent then
        local yy = y or 0
        for i = #cards, 1, -1 do
            local c = cards[i]
            if c.parent == parent then
                local top, bottom = c.y + 2, c.y - c.h - 2
                if yy <= top and yy >= bottom then f.__card = c; break end
            end
        end
    end
    if key then fs[key] = f end
    return f
end

-- 二次确认只在当前页有效，离开页面或超时即取消。
local function ConfirmClick(button, prompt)
    if button.pendingReset then
        button.pendingReset()
        return true
    end
    local label = button:GetText()
    local function reset()
        if button.pendingReset ~= reset then return end
        button.pendingReset = nil
        button:SetText(label)
    end
    button.pendingReset = reset
    button:SetText(prompt)
    button:SetScript("OnHide", reset)
    C_Timer.After(4, reset)
    return false
end

local function CreateButton(parent, label, width, onClick, template)
    local b = template and CreateFrame("Button", nil, parent, template) or IL.ActionButton(parent, label)
    b:SetSize(width, 24)
    b:SetText(label)
    IL.SetButtonFont(b, 12, C.title)   -- 按钮也用统一中文字体 + 银白字
    b:SetScript("OnClick", onClick)
    b.__page = parent                 -- 归属页:排版自检查"按钮有没有跑出本页"
    layoutRefs.btns[#layoutRefs.btns + 1] = b
    return b
end

local function ModeButton(parent, name, label, width)
    local b = IL.ActionButton(parent, label)
    b:SetSize(width, 24)
    b:SetText(label)
    IL.SetButtonFont(b, 12, C.title)
    b:SetScript("OnClick", function()
        IL.DB.mode = name
        UI.Refresh()
    end)
    return b
end

local function CreateInput(parent, key, width, numeric)
    local eb = IL.EditBox(parent)
    eb:SetSize(width, 24)
    if numeric or key == "killSecs" then eb:SetJustifyH("CENTER") end
    -- SetNumeric(true) 只拒汉字,小数点仍非法;允许输入后显式校验再入库.
    if numeric then eb:SetNumeric(false) end
    eb:SetScript("OnEnterPressed", function(self)
        if numeric then
            local v = tonumber(self:GetText())
            if not v or v < 0 or (key == "mobLevel" and v < 1) then
                print("[纯打怪升级] 请输入有效数字" .. (key == "mobLevel" and "(怪物等级至少 1)" or ""))
                self:ClearFocus(); UI.Refresh(); return
            end
            IL.DB[key == "manual" and "manualXP" or key] = math.floor(v + 0.5)
            if key == "manual" then IL.DB.mode = "manual"
            elseif key == "mobLevel" then IL.DB.mode = "estimate" end
        end
        self:ClearFocus(); UI.Refresh()
    end)
    eb:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        UI.Refresh()
    end)
    inputs[key] = eb
    return eb
end

local separators = {}
local function Line(parent, y, width, x)
    local t = parent:CreateTexture(nil, "ARTWORK")
    t:SetColorTexture(C.sep[1], C.sep[2], C.sep[3], 0.85)
    t:SetSize(width or (CONTENT_W - CARD_INSET * 2 - TEXT_LEFT - TEXT_RIGHT), 1)
    t:SetPoint("TOPLEFT", x or 0, y)
    separators[#separators + 1] = { tex = t, parent = parent }
    return t
end

-- 可拖动滑块:完全替代数字输入框(用户要求"拉"而不是"输入")
-- onChange(v) 在拖动过程中实时回调,slider 会按 step 取值并四舍五入
local function CreateSlider(parent, key, x, y, w, minV, maxV, step, onChange, fmt)
    local s = CreateFrame("Slider", nil, parent)
    s.ilSetting = key
    s:SetOrientation("HORIZONTAL")
    s:SetSize(w, 16)
    s:SetPoint("TOPLEFT", x, y)
    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(step)
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end

    local bg = s:CreateTexture(nil, "BACKGROUND")
    bg:SetPoint("LEFT", 0, 0)
    bg:SetPoint("RIGHT", 0, 0)
    bg:SetHeight(4)
    bg:SetColorTexture(0.045, 0.06, 0.075, 1)
    local fill = s:CreateTexture(nil, "BORDER")
    fill:SetPoint("LEFT", bg, "LEFT")
    fill:SetHeight(4)
    local thumb = s:CreateTexture(nil, "ARTWORK")
    thumb:SetSize(12, 16)
    s:SetThumbTexture(thumb)
    IL.StyleThumb(s, thumb)
    IL.OnPalette(fill, function(p)
        bg:SetColorTexture(unpack(p.tint))
        fill:SetColorTexture(unpack(p.progress))
    end)
    local function updateFill(v)
        local ratio = math.max(0, math.min(1, (v - minV) / (maxV - minV)))
        fill:SetWidth(6 + ratio * math.max(0, s:GetWidth() - 12))
        if ratio > 0 then fill:Show() else fill:Hide() end
    end
    s:SetScript("OnSizeChanged", function() updateFill(s:GetValue() or minV) end)
    updateFill(minV)

    -- 数值显示(拖到哪显示到哪)
    local val = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    IL.SetFont(val, 12)
    val:SetPoint("TOPLEFT", x + w + 8, y + 1)
    IL.OnPalette(val, function(p) val:SetTextColor(unpack(p.ink)) end)
    s.valText = val
    function s.FormatValue(value)
        return string.format(fmt or "%.2f", key == "hudOpacity" and value * 100 or value)
    end
    s.sliderX, s.sliderY, s.sliderW = x, y, w
    -- 归属卡片:排版自检要检查"滑块有没有压住卡片标题"(v4.11.5 踩过)
    for i = #cards, 1, -1 do
        local c = cards[i]
        if c.parent == parent then
            local top, bottom = c.y + 2, c.y - c.h - 2
            if (y or 0) <= top and (y or 0) >= bottom then s.__card = c; break end
        end
    end

    local function Snap(v)
        if step and step > 0 then
            v = math.floor(v / step + 0.5) * step
        end
        return v
    end

    s:SetScript("OnValueChanged", function(self, v)
        if not v then return end
        v = Snap(v)
        updateFill(v)
        val:SetText(s.FormatValue(v))
        if onChange and not self.syncing then onChange(v) end
    end)
    s.Snap = Snap
    sliders[key] = s
    return s
end

-- ============================================================
-- 页 4:升级荣耀记录(1-60 每级:击杀数 / 打怪用时 / 经验 / 截图 / 回忆)
-- ============================================================
local function PanelColor(label, r, g, b)
    local p = IL.Palette()
    if r == C.dim[1] or math.max(r,g,b) < 0.52 then
        label:SetTextColor(unpack(p.muted))
    elseif math.max(r,g,b) - math.min(r,g,b) < 0.10 then
        label:SetTextColor(unpack(p.ink))
    elseif p.light then
        local factor = 0.42 / math.max(r,g,b)
        label:SetTextColor(r * factor, g * factor, b * factor)
    else
        label:SetTextColor(r, g, b)
    end
end

local function RecRow(p, i)
    local b = recRows[i]
    if not b then
        b = CreateFrame("Button", nil, p)
        b:SetSize(CONTENT_W - 20, 25)
        b:SetPoint("TOPLEFT", 10, -226 - (i - 1) * 27)
        local bg = b:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.30, 0.42, 0.54, i % 2 == 0 and 0.11 or 0.20)
        local hover = b:CreateTexture(nil, "HIGHLIGHT")
        hover:SetAllPoints()
        hover:SetColorTexture(0.33, 0.62, 0.80, 0.22)
        b.cells = {}
        for j, x in ipairs({10, 100, 193, 305, 403, 506}) do
            local f = IL.Text(b, 12)
            f:SetPoint("LEFT", x, 0)
            f:SetJustifyH("LEFT")
            b.cells[j] = f
        end
        recRows[i] = b
    end
    return b
end

local function BuildRecordsPage(p)
    Card(p, 0, 0, CONTENT_W, 190, SEC.rec, "升级记录 · 1-60 级")
    recSumFs = {}
    recSumFs[1] = CreateText(p, "recSum1", 13, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -28)
    recSumFs[2] = CreateText(p, "recSum2", 12, SEC.rec[1], SEC.rec[2], SEC.rec[3], "TOPLEFT", 12, -52)
    recSumFs[3] = CreateText(p, "recSum3", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -76)

    local shareBtn = CreateButton(p, "分享记录", 96, function()
        if IL.Records then IL.Records.ShowShare() end
    end)
    shareBtn:SetPoint("TOPLEFT", 12, -102)
    local shotBtn = CreateButton(p, "查看截图", 96, function()
        if IL.Records then IL.Records.ShowShots() end
    end)
    shotBtn:SetPoint("TOPLEFT", 114, -102)

    recShotChk = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
    recShotChk:SetSize(22, 22)
    recShotChk:SetPoint("TOPLEFT", 324, -132)
    recShotChk:SetScript("OnClick", function(self)
        if IL.Records then IL.Records.SetShotEnabled(self:GetChecked() and true or false) end
    end)
    recShotChk:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("升级自动截图", C.title[1], C.title[2], C.title[3])
            GameTooltip:AddLine("每升一级自动按一次截图,文件名记进记录.", C.text[1], C.text[2], C.text[3])
            GameTooltip:AddLine("PRINTSCREEN 键会自动绑定为截图.", C.text[1], C.text[2], C.text[3])
            GameTooltip:Show()
        end
    end)
    recShotChk:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
    CreateText(p, "recShotLabel", 12, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 350, -136):SetText(
        "升级自动截图")

    -- 升级弹框开关(关掉后仍会记录,只是不弹窗;回忆按钮照样能看)
    local annChk = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
    annChk:SetSize(22, 22)
    annChk:SetPoint("TOPLEFT", 324, -158)
    annChk:SetScript("OnClick", function(self)
        IL.DB.announce = self:GetChecked() and true or false
        print("[纯打怪升级] 升级弹框提醒:" .. (IL.DB.announce and "开启" or "关闭"))
    end)
    recAnnChk = annChk
    CreateText(p, "recAnnLabel", 12, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 350, -162):SetText(
        "升级时显示弹窗")

    recCard = Card(p, 0, -198, CONTENT_W, 240, SEC.route, "点击已完成的等级查看回顾")
end

-- 刷新记录页(数据变了才重排高度)
function UI.RefreshRecords()
    if not IL.Records or not recCard or not contents[4] then return end
    local p = contents[4]
    local sum = IL.Records.Summary()
    local c = IL.Records.GetChar()
    local cls = c.class or "?"
    local separate = "按角色保存"

    IL.FitBox(recSumFs[1], string.format("%s / %s  已记录 %d 级", c.name or "?", cls, sum.levels),
        CONTENT_W - 24, 20, 10)
    IL.FitBox(recSumFs[2], string.format("击杀 %d 只  |  打怪 %s  |  经验 %d  |  平均每级 %s",
        sum.totalKills, IL.Records.FormatShort(sum.secs), sum.xp,
        sum.avgSecs and IL.Records.FormatShort(sum.avgSecs) or "--"), CONTENT_W - 24, 20, 9)

    local third
    if sum.fastest then
        third = string.format("最快 %d 级 %s(%d只)  |  最慢 %d 级 %s(%d只)  |  %s",
            sum.fastest.lv, IL.Records.FormatShort(sum.fastest.secs), sum.fastest.kills or 0,
            sum.slowest.lv, IL.Records.FormatShort(sum.slowest.secs), sum.slowest.kills or 0,
            separate)
    else
        third = "升级后自动记录击杀数和用时，" .. separate .. "。"
    end
    IL.FitBox(recSumFs[3], third, CONTENT_W - 24, 30, 9)

    if recShotChk then recShotChk:SetChecked(IL.Records.IsShotEnabled()) end
    if recAnnChk then recAnnChk:SetChecked(IL.DB.announce ~= false) end

    -- 列表:1-60 升序,进行中的当前级放在最前面单独一行
    local idx = 0
    local function Fill(lv, kills, secs, xp, when, status, current)
        idx = idx + 1
        local row = RecRow(p, idx)
        local values = { (current and "当前 " or "") .. lv .. " 级",
            (current and "已打 " or "") .. kills .. " 只", IL.Records.FormatShort(secs),
            xp .. " XP", when, status }
        for j, value in ipairs(values) do
            local f = row.cells[j]
            PanelColor(f, unpack(current and C.hilite or (j >= 5 and C.dim or C.text)))
            f:SetText(value)
        end
        row:SetScript("OnClick", function()
            if not current and IL.Leveling then IL.Leveling.Recall(lv) end
        end)
        row:EnableMouse(not current)
        row:Show()
    end
    local cur = IL.Records.GetCurrent()
    if cur then
        local el = IL.Leveling and IL.Leveling.GetElapsed and IL.Leveling.GetElapsed() or 0
        Fill(cur.lv or 1, cur.kills or 0, el, cur.xp or 0, "进行中", "", true)
    end
    for lv = 1, 59 do
        local r = IL.Records.GetLevel(lv)
        if r and ((tonumber(r.kills) or 0) > 0 or (tonumber(r.secs) or 0) > 0) then
            local when = r.at and r.at > 0 and date and date("%m-%d %H:%M", r.at) or ""
            Fill(lv, r.kills or 0, r.secs or 0, r.xp or 0, when, r.shot and "有截图" or "", false)
        end
    end

    for i = idx + 1, #recRows do recRows[i]:Hide() end

    -- 卡片高度 + 页面高度跟着记录条数走(外层 ScrollFrame 会滚动)
    local listH = math.max(1, idx) * 27 + 40
    local total = 198 + listH
    recCard.h = listH
    recCard.bg:SetSize(recCard.w, listH)
    recCard.bar:SetSize(3, listH)
    recCard.edge:SetSize(recCard.w, 1)
    PAGE_H[4] = total + 10
    p:SetSize(CONTENT_W, PAGE_H[4])
    if pages[4] and pages[4].sf and pages[4].sf.GetScrollChild then
        local child = pages[4].sf:GetScrollChild()
        if child then child:SetSize(CONTENT_W, PAGE_H[4]) end
    end
end

-- ============================================================
-- 页 5:击杀统计(官方统计接口 + 本插件累计)
--   官方那部分不同客户端可能读不到,读不到就用自建累计顶上,不留空白.
-- ============================================================
local statsRows = {}     -- 类型表每行 {name, val, pct}
local statsTypes = {}    -- 当前显示的类型顺序

local function BuildStatsPage(p)
    -- 卡 2:按怪物类型
    Card(p, 0, 0, CONTENT_W, 280, SEC.route, "按怪物类型统计")
    CreateText(p, "statsHeadA", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 18, -28):SetText("类型")
    CreateText(p, "statsHeadB", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 140, -28):SetText("消灭数量")
    CreateText(p, "statsHeadC", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 280, -28):SetText("占比")

    for i = 1, 10 do
        local y = -50 - (i - 1) * 22
        local a = CreateText(p, "statsType" .. i, 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 18, y)
        local b = CreateText(p, "statsVal" .. i, 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 140, y)
        local c = CreateText(p, "statsPct" .. i, 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 280, y)
        statsRows[i] = { a = a, b = b, c = c }
    end
    CreateText(p, "statsTop", 12, SEC.exp[1], SEC.exp[2], SEC.exp[3], "TOPLEFT", 12, -254)

    -- 卡 3:本插件累计(一定有数)
    Card(p, 0, -292, CONTENT_W, 174, SEC.state, "角色累计")
    CreateText(p, "statsMine1", 14, SEC.state[1], SEC.state[2], SEC.state[3], "TOPLEFT", 12, -320,
        "GameFontNormalLarge")
    CreateText(p, "statsMine2", 12, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -346)
    CreateText(p, "statsMine3", 12, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -368)
    CreateText(p, "statsMine4", 10, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -390)
    local resetMine = CreateButton(p, "清零累计", 96, function(self)
        if not ConfirmClick(self, "确认清零") then return end
        if IL.Stats then IL.Stats.Reset() end
        UI.RefreshStatsPage()
        if IL.HUD and IL.HUD.Refresh then IL.HUD.Refresh() end
        print("[纯打怪升级] 本插件击杀累计已清零.")
    end)
    resetMine:SetPoint("TOPLEFT", 12, -416)
    local infoBtn = CreateButton(p, "统计说明", 96, function()
        print("|cff8fbad1[纯打怪升级] 统计说明|r")
        print("  官方统计:读游戏自带的统计面板数据(消灭总数/世界总数/各类型),个别客户端读不到.")
        print("  本插件累计:每打死一只记一次(含宠物击杀),按角色存在角色存档里.")
        print("  不同种类 = 按怪物ID 去重;小动物 = 类型为\"小动物\"的怪.")
    end)
    infoBtn:SetPoint("TOPLEFT", 114, -416)
end

-- 刷新统计页
function UI.RefreshStatsPage()
    if not contents[5] or not IL.Stats then return end
    if not (fs.statsTop and fs.statsMine1) then return end   -- 页面没建完就别刷
    local g = IL.Stats.Get()
    local mine = g.mine
    local Comma = IL.Stats.Comma

    -- 类型表
    statsTypes = {}
    local totalT = 0
    for _, cn in ipairs({ "野兽", "龙类", "恶魔", "元素", "巨人", "人型", "机械", "亡灵", "小动物", "未分类" }) do
        local n = tonumber(g.types[cn]) or 0
        if n > 0 then
            statsTypes[#statsTypes + 1] = cn
            totalT = totalT + n
        end
    end
    for i = 1, 10 do
        local row = statsRows[i]
        local cn = statsTypes[i]
        if row then
            if cn then
                local n = tonumber(g.types[cn]) or 0
                local pct = totalT > 0 and (n / totalT * 100) or 0
                local isTop = (cn == g.topType)
                local col = isTop and SEC.exp or C.text
                row.a:SetText((isTop and ">> " or "") .. cn)
                row.b:SetText(Comma(n))
                row.c:SetText(string.format("%.1f%%", pct))
                PanelColor(row.a, col[1], col[2], col[3])
                PanelColor(row.b, col[1], col[2], col[3])
                PanelColor(row.c, isTop and SEC.exp[1] or C.dim[1],
                    isTop and SEC.exp[2] or C.dim[2], isTop and SEC.exp[3] or C.dim[3])
            else
                row.a:SetText("")
                row.b:SetText("")
                row.c:SetText("")
            end
        end
    end
    if g.topType then
        local pct = totalT > 0 and (g.topTypeN / totalT * 100) or 0
        fs.statsTop:SetText(string.format("共 %d 种类型(游戏里就这 10 种)   |   最常消灭: %s  %s 只 (%.1f%%)",
            #statsTypes, g.topType, Comma(g.topTypeN), pct))
    else
        fs.statsTop:SetText("首次击杀后显示类型分布。")
    end

    -- 本插件累计
    fs.statsMine1:SetText(string.format("累计击杀 %s 只   共 %d 种",
        Comma(mine.kills), mine.kinds))
    fs.statsMine2:SetText(string.format("小动物 %s 只   最常类型 %s",
        Comma(mine.critters), mine.topType or "-"))
    if mine.topName then
        fs.statsMine3:SetText(string.format("击杀最多  %s  ·  %s 只",
            IL.MobDisplayName(IL.Clean(tostring(mine.topName))), Comma(mine.topNameN)))
    else
        fs.statsMine3:SetText("击杀最多  —")
    end
    local since = ""
    if mine.since and mine.since > 0 and type(date) == "function" then
        local ok, s = pcall(date, "%m-%d", mine.since)
        if ok then since = "   统计起始 " .. s end
    end
    fs.statsMine4:SetText("仅统计当前角色和宠物的击杀。" .. since)
end

-- ============================================================
-- 页 7:自动销毁(名单 / 开关 / 批量清理)
--   安全底线:只删粗糙(灰)和普通(白),任务物品和绿装以上一律不动.
-- ============================================================
local junkRows = {}
local JUNK_MAX_ROWS = 12
-- 色条标明难度或采集状态，选中框单独使用主题色，两者互不覆盖。
local rowColors = {
    gray   = {0.43, 0.48, 0.55},
    green  = {0.03, 0.65, 0.35},
    yellow = {0.96, 0.74, 0.02},
    orange = {0.98, 0.40, 0.04},
    red    = {0.91, 0.12, 0.22},
}

function UI.RowMark(parent, name, y, height, selectable, layout)
    local width = layout and layout.width or CONTENT_W - 20
    local left = layout and layout.left or 10
    local dark = layout and layout.dark
    local function rect(x, offset, w, h)
        local t = parent:CreateTexture(nil, "ARTWORK")
        t:SetPoint("TOPLEFT", left + x, y + 4 - offset)
        t:SetSize(w,h)
        return t
    end
    local fill, stripe = rect(0,0,width,height), rect(0,0,3,height)
    local borders = selectable and {
        rect(0,0,width,1), rect(0,height-1,width,1),
        rect(0,0,1,height), rect(width-1,0,1,height),
    }
    local key, selected
    local function paint(p)
        local c = rowColors[key]
        if c then
            local alpha = (p.light or dark) and (selected and 0.22 or 0.15) or (selected and 0.12 or 0.075)
            fill:SetColorTexture(c[1],c[2],c[3],alpha)
            stripe:SetColorTexture(unpack(c))
            fill:Show()
            stripe:Show()
        else
            fill:Hide()
            stripe:Hide()
        end
        if borders then
            for _,edge in ipairs(borders) do
                if selected then
                    edge:SetColorTexture(unpack(p.progress))
                    edge:Show()
                else
                    edge:Hide()
                end
            end
        end
        local text = (dark or not p.light) and key and IL.MOB_LVCOLOR and IL.MOB_LVCOLOR[key]
        if text then
            -- 深底叠色后提亮灰、红两档，避免灰名与底色混在一起。
            local lift = (key == "gray" or key == "red") and 0.38 or 0.1
            name:SetTextColor(text[1]*(1-lift)+lift, text[2]*(1-lift)+lift, text[3]*(1-lift)+lift)
        else
            name:SetTextColor(unpack(dark and IL.Theme.title or p.ink))
        end
    end
    IL.OnPalette(name, paint)
    return function(color, active)
        if key == color and selected == active then return end
        key, selected = color, active
        paint(IL.Palette())
    end
end

local mobPickRows = {}     -- 路线页"本段可打怪"每行的按钮/文字
local MOB_KIND_W = 54      -- 行内类型标签区宽度(野兽/龙类/人型/亡灵/恶魔/元素/机械)
local MOB_TAG_W = 40       -- 剥皮列宽度
local MOB_ID_W  = 50       -- NPC ID 区(数据库没有就显示 -)
local MOB_POS_W = 74       -- 坐标区(xx.x,yy.y;没有就显示 -)
local MOB_CNT_W = 46       -- 行内右侧"刷点数"区宽度
-- 右侧各列的右边界(相对内容区右边,从右往左累加)
local MOB_R_CNT = 14
local MOB_R_POS = MOB_R_CNT + MOB_CNT_W + 4
local MOB_HP_W = 70
local MOB_R_HP  = MOB_R_POS + MOB_POS_W + 4
local MOB_R_ID  = MOB_R_HP + MOB_HP_W + 4
local MOB_R_TAG = MOB_R_ID + MOB_ID_W + 4
local MOB_R_KIND = MOB_R_TAG + MOB_TAG_W + 4
local MOB_LV_W = 48
local MOB_R_LV = MOB_R_KIND + MOB_KIND_W + 4
local MOB_NAME_W = CONTENT_W - MOB_R_LV - MOB_LV_W - 20 - 6
-- 表头和数据共用列宽与锚点。
local MOB_COLUMNS = {
    {"怪物", "Nm", MOB_NAME_W},
    {"等级", "Lv", MOB_LV_W, MOB_R_LV},
    {"类型", "Kd", MOB_KIND_W, MOB_R_KIND},
    {"剥皮", "Tg", MOB_TAG_W, MOB_R_TAG},
    {"编号", "Id", MOB_ID_W, MOB_R_ID},
    {"血量", "Hp", MOB_HP_W, MOB_R_HP},
    {"坐标", "Ps", MOB_POS_W, MOB_R_POS},
    {"刷点", "Ct", MOB_CNT_W, MOB_R_CNT},
}

local MOB_PAGE_ROWS = 8    -- 后台一页显示几种怪(超过就翻页,不再只显示 6 种)
local mobPage, mobPages = 1, 1

-- 滚轮只在怪物区翻页，首尾停住，不影响路线和已选目标。
local function MobWheel(_, delta)
    if delta == 0 then return end
    local nextPage = math.max(1, math.min(mobPages, mobPage + (delta > 0 and -1 or 1)))
    if nextPage ~= mobPage then UI.SetMobPage(nextPage) end
end

function UI.PointButton(parent, top)
    local b = IL.ActionButton(parent, "")
    b:SetSize(MOB_CNT_W, 18)
    b:SetPoint("TOPRIGHT", -MOB_R_CNT, top)
    IL.SetButtonFont(b, 10)
    b:SetScript("OnClick", function(self)
        if self.preview and IL.WorldMap then IL.WorldMap.OpenPreview(self.preview) end
    end)
    return b
end

function UI.SetPointButton(b, m, mapID, x, y)
    b.preview = nil
    if not m then b:Hide(); return end
    if mapID and mapID > 0 and x and y and x > 0 and y > 0 and x <= 100 and y <= 100 and not m.noPos then
        b.preview = {mapID = mapID, x = x, y = y, name = m.name, clientName = m.clientName,
            npcID = m.npcID or m.id, lo = m.lo, hi = m.hi, pts = m.pts}
        b.preview.n = #IL.Core.GetMobSpawns(b.preview) / 2
        b:SetText(b.preview.n .. " 点")
        b:Enable()
    else
        b:SetText("—")
        b:Disable()
    end
    b:Show()
end

function UI.ScanBadge(parent, y)
    local tag = CreateFrame("Frame", nil, parent)
    tag:SetPoint("TOPLEFT", 128, y + 2)
    tag:SetSize(29, 16)
    local bg = tag:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    local label = IL.Text(tag, 10)
    label:SetPoint("CENTER")
    IL.OnPalette(label, function(p)
        bg:SetColorTexture(unpack(p.ink))
        label:SetTextColor(unpack(p.control))
    end)
    tag.label = label
    return tag
end

local function EnableMobWheel(widget)
    widget:EnableMouseWheel(true)
    widget:SetScript("OnMouseWheel", MobWheel)
end
-- 路线页的打法偏好与手选地图共用一行。
-- 营地与怪物共用路线页下半区。翻阅攻略不改变当前路线、锁定目标或导航。
function UI.BuildCampGuide(parent,mobPanel)
    local intel=IL.CampIntel
    if not intel or not intel.zones or #intel.zones==0 then return end
    local guide=CreateFrame("Frame",nil,parent)
    guide:SetSize(CONTENT_W,300)
    guide:SetPoint("TOPLEFT", layoutRefs.routeCard.bg, "BOTTOMLEFT", -CARD_INSET, -10)
    guide:Hide()
    local card=Card(guide,0,0,CONTENT_W,300,SEC.route,"营地指南")
    local page,zone,home=1,nil,nil
    local cells={}
    local function text(x,y,size,width,role)
        local f=IL.Text(guide,size)
        f:SetPoint("TOPLEFT",x,y)
        f:SetJustifyH("LEFT")
        f:SetWordWrap(false)
        f:SetWidth(width)
        IL.ThemeText(f,role)
        return f
    end
    local function wheel(_,d) UI.UpdateCampGuide(d>0 and -1 or 1) end
    guide:EnableMouseWheel(true)
    guide:SetScript("OnMouseWheel",wheel)
    local function button(label,x,y,w,fn)
        local b=CreateButton(guide,label,w,fn)
        b:SetPoint("TOPLEFT",x,y)
        b:EnableMouseWheel(true)
        b:SetScript("OnMouseWheel",wheel)
        return b
    end
    for i=1,5 do
        local y=-30-(i-1)*40
        local cell={level=text(14,y,11,64,"muted"),name=text(80,y,12,224),
            tags=text(308,y,10,CONTENT_W-416,"muted"),detail=text(80,y-17,10,CONTENT_W-188,"muted")}
        cell.point=button("查看地图",CONTENT_W-102,y+1,88,function()
            if cell.preview and IL.WorldMap then IL.WorldMap.OpenPreview(cell.preview) end
        end)
        IL.SetButtonFont(cell.point,10)
        cells[i]=cell
    end
    local function changeZone(step)
        local index=0
        for k,id in ipairs(intel.zones) do if id==zone then index=k;break end end
        zone=intel.zones[(index-1+step)%#intel.zones+1]
        page=1
        UI.UpdateCampGuide()
    end
    button("上个地区",12,-238,80,function() changeZone(-1) end)
    button("下个地区",98,-238,80,function() changeZone(1) end)
    button("回到本图",184,-238,80,function() zone=home;page=1;UI.UpdateCampGuide() end)
    local prev=button("上页",CONTENT_W-142,-238,62,function() UI.UpdateCampGuide(-1) end)
    local nextBtn=button("下页",CONTENT_W-74,-238,62,function() UI.UpdateCampGuide(1) end)
    local counter=text(280,-243,11,CONTENT_W-426,"muted")
    text(12,-276,10,CONTENT_W-24,"muted"):SetText("按等级和职业排序 · 点击坐标看地图 · “约”表示参考位置")
    local toggle=CreateButton(parent,"营地指南",130,function()
        local open=not guide:IsShown()
        guide:SetShown(open)
        mobPanel:SetShown(not open)
        UI.UpdateCampGuide()
    end)
    toggle:SetPoint("BOTTOMRIGHT",layoutRefs.routeCard.bg,"BOTTOMRIGHT",-7,10)
    function UI.UpdateCampGuide(delta)
        local seg=UI.CurrentSeg()
        local mine=IL.Core.ActiveMine(seg)
        local map=mine and mine.mapID or seg and (seg.mapID or seg.steps and seg.steps[1] and seg.steps[1].mapID)
        if home~=map then
            -- 海加尔山目前只有任务营地，没有可列出的静态怪物刷点。
            if map == 2482 or home == 2482 then guide:SetShown(map == 2482) end
            zone,home,page=map,map,1
        end
        local opened=guide:IsShown()
        toggle:SetShown(map ~= 2482)
        mobPanel:SetShown(not opened and seg ~= nil)
        if layoutRefs.emptyRoute then layoutRefs.emptyRoute:SetShown(not opened and not seg) end
        toggle:SetSelected(opened)
        toggle:SetText(opened and "返回怪物" or "营地指南")
        if not opened then return end
        zone=zone or intel.zones[1]
        local lv=IL.PlayerLevel()
        local ctx=IL.Strategy.Context(lv)
        local list=intel.Guide(zone,lv,ctx.style,ctx.group)
        local n=math.max(1,math.ceil(#list/5))
        page=math.min(n,math.max(1,page+(delta or 0)))
        prev:SetEnabled(page>1)
        prev:SetAlpha(page>1 and 1 or .45)
        nextBtn:SetEnabled(page<n)
        nextBtn:SetAlpha(page<n and 1 or .45)
        local target=IL.Efficiency.Get(seg)
        local current=target and target.mapID==zone and target.intel and target.intel.name
        card.title:SetText(intel.ZoneName(zone).." · "..#list.." 处营地")
        counter:SetText(string.format("第 %d/%d 页",page,n))
        for i,c in ipairs(cells) do
            local v=list[(page-1)*5+i]
            c.point:SetShown(v~=nil)
            c.preview=nil
            c.level:SetText(v and IL.MobLevelText(v.lo,v.hi) or "")
            if not v then
                c.name:SetText(i==1 and "本区暂无记录，可切换地区" or "")
                c.detail:SetText("")
                c.tags:SetText("")
            else
                local uncertain=v.confidence=="unverified"
                local tags={}
                if uncertain then tags[1]="待核实"
                elseif v.faction then tags[1]=v.faction end
                if v.affinity<0 then tags[#tags+1]="职业不符"
                elseif v.group then tags[#tags+1]="组队"
                elseif v.aoe then tags[#tags+1]="群刷"
                elseif v.single then tags[#tags+1]="单刷" end
                if v.fast then tags[#tags+1]="刷新快"
                elseif v.dense then tags[#tags+1]="密集"
                elseif v.safe then tags[#tags+1]="较安全" end
                IL.Truncate(c.tags,table.concat(tags," · "),CONTENT_W-416)
                local active=current==v.name
                c.point:SetSelected(active)
                IL.Truncate(c.name,(active and "当前 · " or "")..v.name,222)
                local risk=v.risk and v.risk:gsub("部分怪",""):gsub("会治疗、会施法","治疗、施法")
                local detail=v.mobs..(risk and " · "..risk or "")
                IL.Truncate(c.detail,detail,CONTENT_W-188)
                if v.x and zone>0 and not uncertain then
                    c.preview={mapID=zone,x=v.x,y=v.y,name=v.name,lo=v.lo,hi=v.hi,n=1}
                end
                c.point:SetEnabled(c.preview~=nil)
                c.point:SetAlpha(c.preview and 1 or .55)
                local coords=v.x and string.format("%.1f, %.1f",v.x,v.y) or "暂无坐标"
                if v.x and (v.approx or v.confidence~="confirmed") then coords="约 "..coords end
                c.point:SetText(coords)
            end
        end
    end
end

local routeMenu
local MENU_ROW, MENU_LIMIT = 28, 8

-- 暴雪会依次关闭所有已显示的 UISpecialFrames。路线库和下拉菜单只注册最上层。
local function RouteEscapeTarget(name)
    if not UISpecialFrames then return end
    for i, target in ipairs(UISpecialFrames) do
        if target == "IL_RoutePicker" or target == "IL_RouteMenu" then
            UISpecialFrames[i] = name
            return
        end
    end
    table.insert(UISpecialFrames, name)
end

local function EnsureRouteMenu()
    if routeMenu then return routeMenu end
    local menu = CreateFrame("Button", "IL_RouteMenu", UIParent)
    routeMenu = menu
    menu:Hide()
    menu:SetAllPoints(UIParent)
    menu:SetFrameStrata("FULLSCREEN_DIALOG")
    menu:SetScript("OnClick", function(self) self:Hide() end)
    menu:SetScript("OnHide", function(self)
        local owner = self.owner
        self.owner, self.pick = nil, nil
        if IL_RoutePicker then RouteEscapeTarget("IL_RoutePicker") end
        if owner then owner:Paint() end
    end)
    menu:SetScript("OnShow", function() RouteEscapeTarget("IL_RouteMenu") end)

    local panel = CreateFrame("Frame", nil, menu)
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    local outline = panel:CreateTexture(nil, "BACKGROUND")
    outline:SetAllPoints()
    IL.ThemeSurface(outline, "progress")
    local bg = panel:CreateTexture(nil, "BORDER")
    bg:SetPoint("TOPLEFT", 1, -1)
    bg:SetPoint("BOTTOMRIGHT", -1, 1)
    IL.ThemeSurface(bg, "background")
    local scroll = IL.ScrollFrame(panel, "IL_RouteMenuScroll")
    local body = CreateFrame("Frame", nil, scroll)
    body:SetSize(220, MENU_ROW)
    scroll:SetScrollChild(body)
    menu.panel, menu.scroll, menu.body, menu.rows = panel, scroll, body, {}
    return menu
end

local function MenuRow(menu, i)
    local row = IL.ActionButton(menu.body, "")
    row:SetPoint("TOPLEFT", 0, -(i - 1) * MENU_ROW)
    local label = row:GetFontString()
    label:ClearAllPoints()
    label:SetPoint("LEFT", 10, 0)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    row.rightLabel = IL.Text(row, 11)
    row.rightLabel:SetPoint("RIGHT", -10, 0)
    row:SetScript("OnClick", function(self)
        local pick, key = menu.pick, self.key
        menu:Hide()
        pick(key)
    end)
    menu.rows[i] = row
    return row
end

local function OpenChoices(owner, options, current, pick, continent, switchContinent)
    if #options == 0 then return end
    local menu = EnsureRouteMenu()
    menu:Hide()
    menu.owner, menu.pick = owner, pick
    local panel, scroll = menu.panel, menu.scroll
    local width = math.max(owner:GetWidth(), 272)
    local count = math.min(#options, MENU_LIMIT)
    local height = MENU_ROW * count
    local inner = width - (#options > count and 30 or 10)
    menu:SetFrameLevel(owner:GetFrameLevel() + 4)
    panel:SetScale(owner:GetEffectiveScale() / UIParent:GetEffectiveScale())
    local header = continent and MENU_ROW + 4 or 0
    panel:SetSize(width, height + 10 + header)
    if continent then
        menu.tabs = menu.tabs or {}
        for i, key in ipairs({"e", "k"}) do
            local tab = menu.tabs[i]
            if not tab then
                tab = IL.ActionButton(panel, key == "e" and "东部王国" or "卡利姆多")
                menu.tabs[i] = tab
            end
            tab:SetSize(width / 2 - 7, MENU_ROW - 2)
            tab:ClearAllPoints()
            tab:SetPoint("TOPLEFT", 5 + (i - 1) * (width / 2 - 3), -5)
            tab:SetSelected(continent == key)
            tab:SetScript("OnClick", function()
                if key ~= continent then switchContinent(owner, key) end
            end)
            tab:Show()
        end
    elseif menu.tabs then
        for _, tab in ipairs(menu.tabs) do tab:Hide() end
    end
    panel:ClearAllPoints()
    panel:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -3)
    scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", 5, -5 - header)
    scroll:SetSize(inner, height)
    menu.body:SetSize(inner, #options * MENU_ROW)
    local selected
    for i, item in ipairs(options) do
        local row = menu.rows[i] or MenuRow(menu, i)
        row.key = item[1]
        row:SetSize(inner, MENU_ROW - 2)
        row:SetText(item[2])
        row.rightLabel:SetText(item[3] or "")
        row:SetSelected(item[1] == current)
        if item[1] == current then selected = i end
        row:Show()
    end
    for i = #options + 1, #menu.rows do menu.rows[i]:Hide() end
    menu:Show()
    local first = math.min(#options - count, math.max(0, (selected or 1) - 1 - math.floor(count / 2)))
    scroll:SetVerticalScroll(first * MENU_ROW)
    owner:Paint()
    IL.FadeIn(panel)
end

local function RouteSelect(parent, name, title, x, y, width, open)
    local b = CreateFrame("Button", name, parent)
    b:SetSize(width, 32)
    b:SetPoint("TOPLEFT", x, y)
    local edge = b:CreateTexture(nil, "BACKGROUND")
    edge:SetAllPoints()
    local fill = b:CreateTexture(nil, "BORDER")
    fill:SetPoint("TOPLEFT", 1, -1)
    fill:SetPoint("BOTTOMRIGHT", -1, 1)
    local caption, value = IL.Text(b, 11), IL.Text(b, 13)
    caption:SetPoint("LEFT", 11, 0)
    caption:SetText(title)
    value:SetPoint("LEFT", caption, "RIGHT", 13, 0)
    value:SetJustifyH("LEFT")
    value:SetWordWrap(false)
    b.value = value
    local arrow = {}
    for i = 1, 4 do
        arrow[i] = b:CreateTexture(nil, "ARTWORK")
        arrow[i]:SetSize(11 - 2 * i, 1)
    end
    function b:SetValue(text, locked, label)
        caption:SetText(label or title)
        IL.Truncate(value, text, width - 54 - caption:GetStringWidth())
        self.locked = locked
        self:SetEnabled(not locked)
        self:Paint()
    end
    function b:Paint()
        local p = IL.Palette()
        local expanded = routeMenu and routeMenu.owner == self
        edge:SetColorTexture(unpack(expanded and p.progress or self.hover and p.ink or p.tint))
        fill:SetColorTexture(unpack(self.down and p.tint or p.control))
        caption:SetTextColor(unpack(p.muted))
        value:SetTextColor(unpack(p.ink))
        for i, line in ipairs(arrow) do
            line:ClearAllPoints()
            line:SetPoint("CENTER", b, "RIGHT", -15, (expanded and 1 or -1) * (i - 2.5))
            line:SetColorTexture(unpack(expanded and p.progress or p.ink))
            line:SetShown(not self.locked)
        end
    end
    b:SetScript("OnEnter", function(self) self.hover = true; self:Paint() end)
    b:SetScript("OnMouseDown", function(self) self.down = true; self:Paint() end)
    b:SetScript("OnMouseUp", function(self) self.down = nil; self:Paint() end)
    local function reset(self) self.hover, self.down = nil, nil; self:Paint() end
    b:SetScript("OnLeave", reset)
    b:SetScript("OnHide", function(self)
        if routeMenu and routeMenu.owner == self then routeMenu:Hide() end
        reset(self)
    end)
    b:SetScript("OnClick", function(self)
        if routeMenu and routeMenu.owner == self then routeMenu:Hide() else open(self) end
    end)
    IL.OnPalette(b, function() b:Paint() end)
    return b
end

local function LineChoices()
    local options = {}
    for _, line in ipairs(IL.RouteLines or {}) do
        if line.faction == "All" or line.faction == IL.DB.faction then
            local name = line.name:gsub("^部落%-", ""):gsub("^联盟%-", "")
            local kind = line.hardcore and "6 级起" or line.gold and "打钱" or line.startHint
                or line.faction == "All" and "通用" or "起手线"
            options[#options+1] = {line.key, name, kind}
        end
    end
    return options
end

local function ApplyLine(key)
    local def = IL.Core.GetLineDef(key)
    if not def then return end
    if def.hardcore then UI.SetSpecialRoute("hardcore"); return end
    if def.gold then UI.SetSpecialRoute("gold"); return end
    if def.mining then UI.SetSpecialRoute("mining", key); return end
    IL.DB.startLine = key
    UI.SetRouteAuto()
end

local function CurrentLine(db)
    if db.routeMode == "manual" and db.routeKey then return (IL.Core.ParseRouteKey(db.routeKey)) end
    local _, key = IL.Core.BuildOptimalPlan(db.faction, db)
    return key
end

local function RouteMode(db)
    if db.routeMode == "map" or (db.forceMap and not db.routeKey) then return "map" end
    return "optimal"
end

local function SelectMap(owner, continent)
    local db = IL.DB
    local current = RouteMode(db) == "map" and db.forceMap
    if not continent then
        continent = db.pickCont
        if current or not IL.Core.ZONE_CONTINENT[continent] then
            local seg = UI.CurrentSeg()
            local map = current or (seg and seg.mapID)
            for key, maps in pairs(IL.Core.ZONE_CONTINENT) do
                for _, mid in ipairs(maps) do
                    if map == mid then continent = key; break end
                end
            end
        end
    end
    if not IL.Core.ZONE_CONTINENT[continent] then continent = "e" end
    local options = {}
    for _, mid in ipairs(IL.Core.ZONE_CONTINENT[continent]) do
        local lo, hi = IL.Core.MapLevelRange(mid)
        local name = IL.ZoneData.GetName(mid)
        if name and lo then
            options[#options+1] = {mid, name, string.format("%d–%d 级", lo, hi), lo}
        end
    end
    table.sort(options, function(a,b)
        if a[4] ~= b[4] then return a[4] < b[4] end
        return a[2] < b[2]
    end)
    OpenChoices(owner, options, current, function(mid)
        if RouteMode(db) == "map" and db.forceMap == mid then return end
        IL.Core.UseOptimalRoute()
        db.routeMode, db.forceMap, db.pickCont = "map", mid, continent
        UI.ApplyCurrentRoute(true)
    end, continent, SelectMap)
end

local modeChoices = {
    {"optimal", "自动升级", "随等级换段"},
    {"map", "自选地图", "选图后生效"},
}
local function SelectMode(owner)
    local db = IL.DB
    OpenChoices(owner, modeChoices, not db.routeKey and RouteMode(db), function(mode)
        if mode == "map" then SelectMap(owner); return end
        if mode == RouteMode(db) and not db.forceMap and not db.routeKey then return end
        if db.routeKey then ApplyLine(CurrentLine(db)) else UI.SetRouteAuto() end
    end)
end

local function SelectLine(owner)
    local db = IL.DB
    local active = RouteMode(db) ~= "map" and CurrentLine(db)
    OpenChoices(owner, LineChoices(), active, function(key)
        if key ~= active then ApplyLine(key) end
    end)
end

local function SelectSegment(owner)
    local db = IL.DB
    if RouteMode(db) == "map" then SelectMap(owner); return end
    if IL.Core.IsHardcore(db) then return end
    local line = CurrentLine(db)
    local plan = IL.Core.BuildOptimalPlan(db.faction, {startLine = line, routeMode = "optimal"})
    local options = {{"follow", "按等级自动换段", db.routeKey and "取消固定" or "已启用"}}
    for _, seg in ipairs(plan) do
        local area = seg.mining and seg.spots or seg.map
        options[#options+1] = {IL.Core.GetSegKey(seg), area, string.format("%d–%d 级", seg.minL, seg.maxL)}
    end
    OpenChoices(owner, options, db.routeKey or "follow", function(key)
        if IL.Core.IsHardcore(db) or key == db.routeKey then return end
        if key == "follow" then
            if db.routeKey or db.forceMap then ApplyLine(CurrentLine(db)) end
            return
        end
        local seg = IL.Core.GetRouteByKey(key)
        if not seg then return end
        local mid = seg.mapID or (seg.steps[1] and seg.steps[1].mapID)
        if not mid then return end
        -- 路线库可固定另一条起手线的路段。确认换段后才更新自动路线的起点。
        db.startLine = line
        db.routeMode, db.forceMap, db.routeKey = "optimal", mid, key
        UI.ApplyCurrentRoute(true)
    end)
end

-- 玩家主动换线、换怪或启停导航时，同一帧更新面板和两处悬浮提示。
local function RefreshRouteViews()
    UI.Refresh()
    if IL.TargetFrame and IL.TargetFrame.Refresh then IL.TargetFrame.Refresh() end
    if IL.HUD and IL.HUD.Refresh then IL.HUD.Refresh() end
end

local function SelectStyle(owner)
    local db = IL.DB
    local seg = UI.CurrentSeg()
    if seg and seg.autoSteps then
        local options = {{"follow", "跟随主线", seg.map}}
        for i = seg.autoSteps + 1, #seg.steps do
            local step = seg.steps[i]
            options[#options+1] = {i, step.alternate, step.mapName}
        end
        local _, selected = IL.Core.ActiveMine(seg)
        OpenChoices(owner, options, selected or "follow", function(i)
            if UI.CurrentSeg() ~= seg then return end
            if i == "follow" then
                IL.Nav.SetFollow(true)
                UI.ApplyCurrentRoute(true)
            elseif IL.Nav.GoToStep(seg, i) then
                mobPage = 1
                UI.FocusRoute(seg)
                RefreshRouteViews()
            else
                UI.NoRoute("该矿区暂时无法导航，请检查等级差设置。")
            end
        end)
        return
    end
    local tips = {auto="按职业和效率", solo="逐只击杀", aoe="密集怪群", safe="优先低风险", skin="优先可剥皮"}
    local options = {}
    for _, spec in ipairs(IL.Strategy.modes) do
        options[#options+1] = {spec[1], spec[2], tips[spec[1]]}
    end
    options[#options+1] = {"off", "关闭动态推荐", "使用路线默认目标"}
    local current = db.dynamicMobs == false and "off" or db.grindStyle or "auto"
    OpenChoices(owner, options, current, function(key)
        if current == key then return end
        db.dynamicMobs = key ~= "off"
        if db.dynamicMobs then db.grindStyle = key end
        IL.Efficiency.Refresh(IL.PlayerLevel(), "style")
        UI.SetMobPage(1)
        RefreshRouteViews()
    end)
end

function UI.MobDetails(btn,cell)
    if not IL.TipOK() or not cell or not cell.mob then return end
    local m=cell.mob
    local t=IL.Efficiency.Get(UI.CurrentSeg())
    local item,rank
    if t and t.npcID==m.npcID then item=t
    elseif t then
        for i,v in ipairs(t.alternatives) do
            if v.npcID==m.npcID then item,rank=v,i;break end
        end
    end
    local info=item and item.intel or IL.Strategy.Intel(m)
    local tip=GameTooltip
    tip:SetOwner(btn,"ANCHOR_RIGHT")
    tip:SetText(IL.MobDisplayName(m.name,m.clientName).."  "..IL.MobLevelText(m.lo,m.hi))
    if item then
        local prefix=rank and ("备选 "..rank) or "当前推荐"
        tip:AddLine(prefix.." · "..item.reason, .54,.88,1)
        tip:AddLine(string.format("预计 %d 经验/小时 · 每只 %.1f 秒",item.rate,item.cycle),1,1,1)
        if item.samples>0 then tip:AddLine("已学习 "..item.samples.." 只",.8,.8,.8) end
        if item.slow then tip:AddLine("近期击杀变慢",1,.76,.36) end
    end
    if info then
        local tags={info.name or "附近营地"}
        if info.aoe and (not item or item.reason~="适合单刷") then tags[#tags+1]="可群刷" end
        if info.group then tags[#tags+1]="建议组队" end
        if info.dense then tags[#tags+1]="密集" end
        if info.fast then tags[#tags+1]="刷新快" end
        if info.safe then tags[#tags+1]="较安全" end
        tip:AddLine(table.concat(tags," · "),.9,.9,.9,true)
        if info.risk then
            local risk=info.risk:gsub("部分怪会治疗、部分怪会施法","部分怪会治疗或施法")
                :gsub("、部分怪残血会逃跑","，残血时可能逃跑")
            tip:AddLine(risk,1,.72,.34,true)
        end
        if info.approx or info.confidence~="confirmed" then tip:AddLine("营地情报仅供参考",.7,.7,.7) end
    end
    if item==t and t then
        for i,v in ipairs(t.alternatives) do
            local lead=v.rate>t.rate and string.format(" (+%.0f%%)",100*(v.rate/t.rate-1)) or ""
            tip:AddLine(string.format("备选 %d  %s  %d 经验/小时%s",i,IL.MobDisplayName(v.name,v.clientName),v.rate,lead),.8,.85,.9)
        end
    end
    if t and IL.Strategy.Skipped(m.mapID,m.npcID) then
        tip:AddLine("已跳过 · 右键恢复",.75,.85,1)
    elseif t and item and #t.alternatives>0 then
        tip:AddLine("右键跳过 10 分钟",.75,.85,1)
    end
    if not info and IL.CampIntel then
        local ref=IL.CampIntel.Reference(m.mapID,m.npcID)
        if ref then tip:AddLine("同区参考 · "..ref,.85,.87,.91)
        elseif not item then tip:AddLine("可在营地指南查看本区攻略",.75,.8,.86) end
    end
    tip:Show()
end

function UI.SkipMob(seg,m)
    local t=IL.Efficiency.Get(seg)
    if not t or not m.npcID or IL.Efficiency.InCombat() then return end
    local map=m.mapID or t.mapID
    local allowed=IL.Strategy.Skipped(map,m.npcID)
    if not allowed and #t.alternatives>0 then
        allowed=t.npcID==m.npcID
        for _,v in ipairs(t.alternatives) do if v.npcID==m.npcID then allowed=true end end
    end
    if not allowed then return end
    IL.Strategy.Toggle(map,m.npcID)
    if IL.TipOK() then GameTooltip:Hide() end
    IL.Efficiency.Refresh(IL.PlayerLevel(),"style")
    RefreshRouteViews()
end

local mobPrevBtn, mobNextBtn, mobPageLabel, mobScopeBtn   -- 翻页 / 范围切换控件

local function BuildDestroyPage(p)
    -- 卡 1:总开关与操作
    Card(p, 0, 0, CONTENT_W, 168, SEC.exp, "自动销毁 · 名单内物品入包即删除")
    local chk = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
    chk:SetSize(22, 22)
    chk:SetPoint("TOPLEFT", 12, -30)
    chk:SetScript("OnClick", function(self)
        local D = IL.Deleter
        local want = self:GetChecked() and true or false
        if D then
            -- 与命令共用 Toggle,确保关闭时停止已排队的销毁,开启时立即扫描.
            if want ~= (IL.DB.autoJunk == true) then D.Toggle() end
        else
            IL.DB.autoJunk = want
        end
        UI.RefreshDestroyPage()
    end)
    inputs.autoJunk = chk
    CreateText(p, "junkChkLabel", 12, C.text[1], C.text[2], C.text[3], "TOPLEFT", 42, -33):SetText(
        "自动销毁名单内的物品")
    CreateText(p, "junkState", 12, SEC.exp[1], SEC.exp[2], SEC.exp[3], "TOPLEFT", 12, -62)
    CreateText(p, "junkWarn", 11, C.warn[1], C.warn[2], C.warn[3], "TOPLEFT", 12, -86):SetText(
        "开启后，名单内物品入包即销毁，不限品质。锁定物品和任务物品除外。")

    local sweepBtn = CreateButton(p, "立即清理背包", 110, function()
        if IL.Deleter then IL.Deleter.Sweep(true) end
    end)
    sweepBtn:SetPoint("TOPLEFT", 12, -112)
    local clearBtn = CreateButton(p, "清空名单", 92, function(self)
        if not ConfirmClick(self, "确认清空") then return end
        if IL.Deleter then
            IL.Deleter.ClearList()
            UI.RefreshDestroyPage()
            print("[纯打怪升级] 销毁名单已清空(背包里的东西不会再被自动删).")
        end
    end)
    clearBtn:SetPoint("TOPLEFT", 130, -112)
    CreateText(p, "junkLast", 10, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -144)

    -- 卡 2:名单
    Card(p, 0, -180, CONTENT_W, 426, SEC.route, "销毁名单 · 拖入物品或输入名称")
    local eb = CreateInput(p, "junkName", 556, false)
    eb:SetPoint("TOPLEFT", 12, -248)
    eb:SetScript("OnEnterPressed", function(self)
        local txt = self:GetText()
        self:ClearFocus()
        if not txt or txt == "" then return end
        local D = IL.Deleter
        local ok, nm
        if D then
            if string.find(txt, "item:", 1, true) then
                ok, nm = D.AddLink(txt)
            else
                ok, nm = D.AddName(txt)
            end
        end
        if ok then
            self:SetText("")
            print("[纯打怪升级] 已加入销毁名单: " .. tostring(nm) .. "")
            if IL.DB and IL.DB.autoJunk and D then D.Sweep(false, true) end
        else
            print("[纯打怪升级] 添加失败: " .. tostring(nm or "名字不对"))
        end
        UI.RefreshDestroyPage()
    end)
    eb:SetScript("OnReceiveDrag", function(self)
        local D = IL.Deleter
        if D then D.AddFromCursor() end
        UI.RefreshDestroyPage()
    end)
    eb:EnableMouse(true)

    -- ===== 拖放区:一条明显的色带,告诉用户"拖到这里" =====
    --   之前只是把拖放挂在输入框上,肉眼看不出来能不能拖(用户反馈"不知道拖哪")
    local dz = CreateFrame("Button", nil, p)
    dz:SetSize(556, 28)
    -- 贴着输入框上沿定位:左右边界和输入框完全对齐(用户反馈色带和输入框没对齐)
    dz:SetPoint("BOTTOMLEFT", eb, "TOPLEFT", 0, 8)
    dz:EnableMouse(true)
    dz:RegisterForClicks("LeftButtonUp")
    local dzBg = dz:CreateTexture(nil, "BACKGROUND")
    dzBg:SetAllPoints(dz)
    dzBg:SetColorTexture(SEC.route[1], SEC.route[2], SEC.route[3], 0.10)
    dz.bg = dzBg
    local dzTop = dz:CreateTexture(nil, "ARTWORK")
    dzTop:SetPoint("TOPLEFT", 0, 0)
    dzTop:SetPoint("TOPRIGHT", 0, 0)
    dzTop:SetHeight(2)
    dzTop:SetColorTexture(SEC.route[1], SEC.route[2], SEC.route[3], 0.70)
    local dzBot = dz:CreateTexture(nil, "ARTWORK")
    dzBot:SetPoint("BOTTOMLEFT", 0, 0)
    dzBot:SetPoint("BOTTOMRIGHT", 0, 0)
    dzBot:SetHeight(2)
    dzBot:SetColorTexture(SEC.route[1], SEC.route[2], SEC.route[3], 0.70)
    local dzLabel = dz:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    IL.SetFont(dzLabel, 12)
    dzLabel:SetPoint("CENTER", 0, 0)
    IL.OnPalette(dzLabel, function(p) dzLabel:SetTextColor(unpack(p.ink)) end)
    dzLabel:SetText("拖入物品，松开加入销毁名单")
    dz.label = dzLabel
    dz:SetScript("OnReceiveDrag", function(self)
        local D = IL.Deleter
        if not D then return end
        local ok, nm = D.AddFromCursor()
        if not ok then
            print("[纯打怪升级] " .. tostring(nm or "没取到拖过来的物品"))
        end
        UI.RefreshDestroyPage()
    end)
    dz:SetScript("OnEnter", function(self)
        dzBg:SetColorTexture(SEC.route[1], SEC.route[2], SEC.route[3], 0.22)
        if GameTooltip and IL.TipOK() then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            GameTooltip:AddLine("拖放区", C.accent[1], C.accent[2], C.accent[3])
            GameTooltip:AddLine("从背包里按住物品拖到这条色带上松手,就会加入销毁名单。", C.text[1], C.text[2], C.text[3])
            GameTooltip:AddLine("也可以点一下这里,然后用下面的输入框打字。", C.dim[1], C.dim[2], C.dim[3])
            GameTooltip:Show()
        end
    end)
    dz:SetScript("OnLeave", function()
        dzBg:SetColorTexture(SEC.route[1], SEC.route[2], SEC.route[3], 0.10)
        if GameTooltip and IL.TipOK() then GameTooltip:Hide() end
    end)
    dz:SetScript("OnClick", function() eb:SetFocus() end)

    CreateText(p, "junkTip", 10, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -284):SetText(
        "也可输入物品名，按回车加入。")

    CreateText(p, "junkHeadA", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 18, -304):SetText("物品名")
    CreateText(p, "junkHeadB", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 400, -304):SetText("背包里")
    CreateText(p, "junkHeadC", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 486, -304):SetText("移除")

    for i = 1, JUNK_MAX_ROWS do
        local b = CreateFrame("Button", nil, p)
        b:SetSize(370, 20)
        b:SetPoint("TOPLEFT", 14, -324 - (i - 1) * 22)
        b:RegisterForClicks("LeftButtonUp")
        local t = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        IL.SetFont(t, 11)
        t:SetPoint("TOPLEFT", 4, 0)
        b:SetScript("OnEnter", function()
            if GameTooltip and IL.TipOK() then
                GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                GameTooltip:AddLine("点击移除这条", C.warn[1], C.warn[2], C.warn[3])
                GameTooltip:Show()
            end
        end)
        b:SetScript("OnLeave", function() if GameTooltip and IL.TipOK() then GameTooltip:Hide() end end)
        b.text = t

        -- 走 CreateText:进 fs 表,排版自检才能覆盖到(原来直接 CreateFontString,自检看不见)
        local cnt = CreateText(p, "junkCnt" .. i, 11, C.dim[1], C.dim[2], C.dim[3],
            "TOPLEFT", 400, -324 - (i - 1) * 22)
        cnt:SetWidth(80); cnt:SetWordWrap(false)

        local x = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
        x:SetSize(26, 18)
        x:SetPoint("TOPLEFT", 486, -322 - (i - 1) * 22)
        x:SetText("X")
        IL.SetButtonFont(x, 11, C.text)

        junkRows[i] = { btn = b, text = t, cnt = cnt, del = x }
    end

    -- 卡 3:说明
    local cWhy = Card(p, 0, -616, CONTENT_W, 96, SEC.grey, "为什么要手动加名单(安全设计)")
    CreateText(p, "junkHelp1", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, cWhy.y - 26):SetText(
        "插件不会自己判断\"什么是垃圾\":只删你亲手加进名单的东西,避免误删装备/材料.")
    CreateText(p, "junkHelp2", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, cWhy.y - 48):SetText(
        "/il junklist 查看名单　·　/il sweep 立即清理")
end

-- 刷新销毁页
function UI.RefreshDestroyPage()
    if not contents[7] or not IL.Deleter then return end
    if not (fs.junkState and fs.junkChkLabel) then return end   -- 页面没建完就别刷
    local D = IL.Deleter
    local db = IL.DB or {}
    if inputs.autoJunk then inputs.autoJunk:SetChecked(db.autoJunk == true) end

    local st, on = D.Status()
    fs.junkState:SetText(st)
    if on then
        PanelColor(fs.junkState, SEC.exp[1], SEC.exp[2], SEC.exp[3])
    else
        PanelColor(fs.junkState, C.dim[1], C.dim[2], C.dim[3])
    end
    if fs.junkLast then
        if D.lastDeleted and D.lastDeleted > 0 then
            fs.junkLast:SetText("上次清理:删掉 " .. D.lastDeleted .. " 件")
        elseif D.lastBlockText then
            -- 聊天框去了重,这里保证玩家随时看得到"有几件删不掉"
            fs.junkLast:SetText(D.lastBlockText)
        else
            fs.junkLast:SetText("")
        end
    end

    local list = D.List()
    for i = 1, JUNK_MAX_ROWS do
        local row = junkRows[i]
        local e = list[i]
        if row then
            if e then
                local suffix = e.isName and " (按名字)" or ""
                row.text:SetText("|cff8fbad1" .. string.format("%2d. ", i) .. "|r"
                    .. tostring(e.name) .. suffix)
                row.cnt:SetText(tostring(e.count or 0) .. " 件")
                row.btn:Show(); row.text:Show(); row.cnt:Show(); row.del:Show()
                row.btn:SetScript("OnClick", function()
                    D.Remove(e)
                    UI.RefreshDestroyPage()
                end)
                row.del:SetScript("OnClick", function()
                    D.Remove(e)
                    UI.RefreshDestroyPage()
                end)
            else
                row.btn:Hide(); row.text:Hide(); row.cnt:Hide(); row.del:Hide()
            end
        end
    end
    if #list == 0 and fs.junkLast then
        fs.junkLast:SetText(string.format("销毁名单为空（%d 项）", #list))
    elseif #list > JUNK_MAX_ROWS and fs.junkLast then
        fs.junkLast:SetText(string.format("共 %d 项,列表只显示前 %d 项(用 /il junklist 看全部).",
            #list, JUNK_MAX_ROWS))
    end
end

-- ============================================================
-- 页 8:寻怪采集(自动扫描当前地图的怪 -> 存本地 -> 导出给作者并库)
--   数据与扫描逻辑都在 Scanner.lua(IL.Scan),这里只负责开关/清单/导出入口.
-- ============================================================
local scanRows = {}
local SCAN_ROWS = 8
local scanPage = 1
local scanViewMap = nil      -- 正在查看的地图(nil = 跟随角色所在地图)
local scanMapHit = {}        -- 汇总页每行的透明点击按钮
local scanMapClickMap = {}   -- 每一行对应的 mapID
local scanPrevBtn, scanNextBtn, scanPageLabel, scanBackBtn
local scanMapRows = {}
local SCAN_MAP_ROWS = 10
local scanMapPage = 1
local scanMapPrevBtn, scanMapNextBtn, scanMapPageLabel

local scanPageCount, scanMapPageCount = 1, 1
local function BuildScanPage(p)
    local function wheel(widget, maps)
        widget:EnableMouseWheel(true)
        widget:SetScript("OnMouseWheel", function(_, delta)
            if delta == 0 then return end
            local page = maps and scanMapPage or scanPage
            local limit = maps and scanMapPageCount or scanPageCount
            local target = page + (delta > 0 and -1 or 1)
            if target < 1 or target > limit then
                local sf = pages[8].sf
                local scroll = sf:GetScript("OnMouseWheel")
                if scroll then scroll(sf, delta) end
                return
            end
            if maps then scanMapPage = target else scanPage = target end
            UI.RefreshScanPage()
        end)
    end
    local function wheelArea(y, height, maps)
        local area = CreateFrame("Frame", nil, p)
        area:SetPoint("TOPLEFT", 10, y)
        area:SetSize(CONTENT_W - 20, height)
        wheel(area, maps)
    end
    wheelArea(-256, 228, false)
    wheelArea(-594, 270, true)
    -- 卡 1:开关与操作
    Card(p, 0, 0, CONTENT_W, 176, SEC.state, "自动寻怪")
    local chk = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
    chk:SetSize(22, 22)
    chk:SetPoint("TOPLEFT", 12, -30)
    chk:SetScript("OnClick", function(self)
        local S = IL.Scan
        if not S then return end
        local want = self:GetChecked() and true or false
        if want ~= S.On() then S.Toggle() end
        UI.RefreshScanPage()
    end)
    inputs.scanOn = chk
    CreateText(p, "scanChkLabel", 12, C.text[1], C.text[2], C.text[3], "TOPLEFT", 42, -33):SetText(
        "记录附近怪物，无需击杀")
    CreateText(p, "scanState", 12, SEC.state[1], SEC.state[2], SEC.state[3], "TOPLEFT", 12, -62)
    CreateText(p, "scanTip", 10, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -86):SetText(
        "自动记录姓名板、当前目标和鼠标指向的怪物。")

    local b1 = CreateButton(p, "立即扫描", 96, function()
        if IL.Scan then IL.Scan.Tick() end
        UI.RefreshScanPage()
    end)
    b1:SetPoint("TOPLEFT", 12, -120)
    local b2 = CreateButton(p, "刷新列表", 96, function() UI.RefreshScanPage() end)
    b2:SetPoint("TOPLEFT", 116, -120)
    CreateText(p, "scanLast", 10, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -152)

    -- 卡 2:本图清单
    Card(p, 0, -190, CONTENT_W, 366, SEC.route, "本图怪物")
    CreateText(p, "scanMapName", 13, SEC.route[1], SEC.route[2], SEC.route[3], "TOPLEFT", 12, -214)
    CreateText(p, "scanSum", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -238)
    -- 看了别的图之后,一键回到角色当前所在地图
    scanBackBtn = CreateButton(p, "回到当前地图", 116, function()
        scanViewMap = nil
        scanPage = 1
        UI.RefreshScanPage()
    end)
    scanBackBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -12, -210)
    scanBackBtn:Hide()
    CreateText(p, "scanHeadA", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 18, -262):SetText("名字")
    CreateText(p, "scanHeadB", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 162, -262):SetText("类型")
    CreateText(p, "scanHeadC", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 210, -262):SetText("可剥")
    CreateText(p, "scanHeadD", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 248, -262):SetText("NPC ID")
    CreateText(p, "scanHeadE", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 304, -262):SetText("等级")
    CreateText(p, "scanHeadF", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 358, -262):SetText("坐标")
    local head = CreateText(p, "scanHeadG", 11, C.dim[1], C.dim[2], C.dim[3], "TOPRIGHT", -70, -262)
    head:SetWidth(70); head:SetJustifyH("RIGHT"); head:SetWordWrap(false)
    head:SetText("血量")
    local count = CreateText(p, "scanHeadH", 11, C.dim[1], C.dim[2], C.dim[3], "TOPRIGHT", -14, -262)
    count:SetWidth(MOB_CNT_W); count:SetJustifyH("CENTER"); count:SetText("刷点")

    for i = 1, SCAN_ROWS do
        local y = -284 - (i - 1) * 22
        local nm = CreateText(p, "scanName" .. i, 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 18, y)
        nm:SetWidth(138); nm:SetWordWrap(false)
        local kind = CreateText(p, "scanKind" .. i, 11, SEC.skin[1], SEC.skin[2], SEC.skin[3], "TOPLEFT", 162, y)
        kind:SetWidth(44); kind:SetWordWrap(false)
        local skin = CreateText(p, "scanSkin" .. i, 11, SEC.skin[1], SEC.skin[2], SEC.skin[3], "TOPLEFT", 210, y)
        skin:SetWidth(34); skin:SetWordWrap(false)
        local id = CreateText(p, "scanId" .. i, 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 248, y)
        id:SetWidth(52); id:SetWordWrap(false)
        local lv = CreateText(p, "scanLv" .. i, 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 304, y)
        lv:SetWidth(50); lv:SetWordWrap(false)
        local pos = CreateText(p, "scanPos" .. i, 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 358, y)
        pos:SetWidth(78); pos:SetWordWrap(false)
        local hp = CreateText(p, "scanHp" .. i, 11, C.text[1], C.text[2], C.text[3], "TOPRIGHT", -70, y)
        hp:SetWidth(70); hp:SetJustifyH("RIGHT"); hp:SetWordWrap(false)
        local btn = UI.PointButton(p, y + 3)
        wheel(btn, false)
        scanRows[i] = { cnt = btn, badge = UI.ScanBadge(p, y), name = nm, kind = kind, skin = skin, id = id, lv = lv, pos = pos, hp = hp,
                        mark = UI.RowMark(p, nm, y, 20) }
    end

    scanPrevBtn = CreateButton(p, "< 上一页", 90, function()
        if scanPage > 1 then scanPage = scanPage - 1 end
        UI.RefreshScanPage()
    end)
    wheel(scanPrevBtn, false)
    scanPrevBtn:SetPoint("TOPLEFT", 12, -458)
    scanNextBtn = CreateButton(p, "下一页 >", 90, function()
        scanPage = scanPage + 1
        UI.RefreshScanPage()
    end)
    wheel(scanNextBtn, false)
    scanNextBtn:SetPoint("TOPLEFT", 110, -458)
    scanPageLabel = CreateText(p, "scanPageLabel", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 214, -462)
    scanPageLabel:SetWidth(340)
    CreateText(p, "scanListTip", 10, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -500):SetText(
        "行色表示难度 · 滚轮翻页 · 点刷点看地图 · 血量 ≈ 参考，— 待采集")

    -- 卡 3:各图汇总(分门类看进度)
    Card(p, 0, -570, CONTENT_W, 306, SEC.rec, "全部地图 · 点击查看怪物")
    CreateText(p, "scanMapHeadA", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 18, -600):SetText("地图")
    CreateText(p, "scanMapHeadB", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 200, -600):SetText("怪种")
    CreateText(p, "scanMapHeadC", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 268, -600):SetText("点数")
    CreateText(p, "scanMapHeadD", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 336, -600):SetText("可剥")
    CreateText(p, "scanMapHeadE", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 404, -600):SetText("等级区间")

    for i = 1, SCAN_MAP_ROWS do
        local y = -622 - (i - 1) * 22
        local nm = CreateText(p, "scanMapName" .. i, 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 18, y)
        nm:SetWidth(174); nm:SetWordWrap(false)
        local mobs = CreateText(p, "scanMapMobs" .. i, 11, SEC.rec[1], SEC.rec[2], SEC.rec[3], "TOPLEFT", 200, y)
        mobs:SetWidth(60); mobs:SetWordWrap(false)
        local pts = CreateText(p, "scanMapPts" .. i, 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 268, y)
        pts:SetWidth(60); pts:SetWordWrap(false)
        local skin = CreateText(p, "scanMapSkin" .. i, 11, SEC.skin[1], SEC.skin[2], SEC.skin[3], "TOPLEFT", 336, y)
        skin:SetWidth(60); skin:SetWordWrap(false)
        local lv = CreateText(p, "scanMapLv" .. i, 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 404, y)
        lv:SetWidth(140); lv:SetWordWrap(false)
        scanMapRows[i] = { name = nm, mobs = mobs, pts = pts, skin = skin, lv = lv }

        -- 整行可点:点了就把上面[本图采集清单]切成这张图
        local idx = i
        local hit = CreateFrame("Button", nil, p)
        wheel(hit, true)
        hit:SetSize(556, 20)
        hit:SetPoint("TOPLEFT", 14, y + 3)
        hit:SetScript("OnClick", function()
            local mid = scanMapClickMap[idx]
            if mid then
                scanViewMap = mid
                scanPage = 1
                UI.RefreshScanPage()
            end
        end)
        hit:SetScript("OnEnter", function(self)
            if scanMapClickMap[idx] and GameTooltip and IL.TipOK() then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                GameTooltip:AddLine("查看这张图的采集清单", C.accent[1], C.accent[2], C.accent[3])
                GameTooltip:AddLine("点一下,上面的[本图采集清单]会切成这张图。", C.text[1], C.text[2], C.text[3])
                GameTooltip:Show()
            end
        end)
        hit:SetScript("OnLeave", function()
            if GameTooltip and IL.TipOK() then GameTooltip:Hide() end
        end)
        hit:Hide()
        scanMapHit[i] = hit
    end

    scanMapPrevBtn = CreateButton(p, "< 上一页", 90, function()
        if scanMapPage > 1 then scanMapPage = scanMapPage - 1 end
        UI.RefreshScanPage()
    end)
    wheel(scanMapPrevBtn, true)
    scanMapPrevBtn:SetPoint("TOPLEFT", 12, -836)
    scanMapNextBtn = CreateButton(p, "下一页 >", 90, function()
        scanMapPage = scanMapPage + 1
        UI.RefreshScanPage()
    end)
    wheel(scanMapNextBtn, true)
    scanMapNextBtn:SetPoint("TOPLEFT", 110, -836)
    scanMapPageLabel = CreateText(p, "scanMapPageLabel", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 214, -840)
    scanMapPageLabel:SetWidth(340)

    -- 卡 4:分享给作者(点一次复制,发网易DD 给作者就行)
    Card(p, 0, -890, CONTENT_W, 170, SEC.exp, "导出采集数据")
    local contact = CreateText(p, "scanContact", 13, SEC.exp[1], SEC.exp[2], SEC.exp[3], "TOPLEFT", 12, -914)
    contact:SetText("请登录网易DD,添加作者 ID:15771534  (岛民大叔)\n"
        .. "点下面按钮,弹出的框里内容已全选,按 Ctrl+C 复制,直接发给他就行。")

    local copyBtn = CreateButton(p, "一键复制采集数据", 200, function()
        if IL.Scan then IL.Scan.ShowShare(true) end
    end)
    copyBtn:SetSize(200, 30)
    copyBtn:SetPoint("TOPLEFT", 12, -988)

    CreateText(p, "scanShare2", 10, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -1032):SetText(
        "按 Ctrl+C 复制全部数据。")
end

function UI.RefreshScanPage()
    if not contents[8] or not IL.Scan then return end
    local S = IL.Scan
    local db = IL.DB or {}
    if inputs.scanOn then inputs.scanOn:SetChecked(S.On()) end

    local curID, curName = S.CurrentMap()
    local mapID, mapName = curID, curName
    if scanViewMap then
        mapID = scanViewMap
        mapName = (IL.ZoneData and IL.ZoneData.GetName and IL.ZoneData.GetName(mapID))
            or ("地图 " .. tostring(mapID))
    end
    local list = S.List(mapID)
    local n, pts, newN, nameDiff, lvOut, noPos = S.Stats(mapID, list)

    if fs.scanState then
        local txt
        if S.IsGhost and S.IsGhost() then
            txt = "灵魂状态:采集暂停(复活后自动继续,数据都还在)"
            PanelColor(fs.scanState, C.dim[1], C.dim[2], C.dim[3])
        elseif S.On() then
            txt = string.format("采集开关:开  ·  本图 %d 种 / %d 个点", n, pts)
            if newN > 0 then txt = txt .. string.format("  ·  库里新增 %d 种", newN) end
            PanelColor(fs.scanState, SEC.state[1], SEC.state[2], SEC.state[3])
        else
            txt = "采集开关:关(不再记录新怪,已有数据保留)"
            PanelColor(fs.scanState, C.dim[1], C.dim[2], C.dim[3])
        end
        fs.scanState:SetText(txt)
    end

    if fs.scanMapName then
        local viewing = (scanViewMap and scanViewMap ~= curID) and "   [正在看别的图]" or ""
        fs.scanMapName:SetText(string.format("地图:%s%s%s",
            tostring(mapName or "?"), mapID and ("   地图编号 " .. tostring(mapID)) or "", viewing))
    end
    if scanBackBtn then
        if scanViewMap and scanViewMap ~= curID then scanBackBtn:Show() else scanBackBtn:Hide() end
    end
    if fs.scanSum then
        fs.scanSum:SetText(string.format(
            "%d 种怪物 · %d 个点　新增 %d　异名 %d　等级超出 %d　无坐标 %d",
            n, pts, newN, nameDiff, lvOut, noPos))
    end

    local pages = math.max(1, math.ceil(#list / SCAN_ROWS))
    scanPageCount = pages
    if scanPage > pages then scanPage = pages end
    if scanPage < 1 then scanPage = 1 end
    local first = (scanPage - 1) * SCAN_ROWS + 1
    local plv = IL.PlayerLevel()

    for i = 1, SCAN_ROWS do
        local row = scanRows[i]
        local m = list[first + i - 1]
        if row then
            if m then
                local _, tier = IL.Core.MobLevelTier(m.lo, m.hi, plv)
                row.mark((m.lo or 0) > 0 and tier or nil)
                local status = m.isNew and "新增" or m.nameDiff and "异名"
                if status then
                    row.badge.label:SetText(status)
                    row.badge:Show()
                else
                    row.badge:Hide()
                end
                local width = status and 106 or 138
                row.name:SetWidth(width)
                IL.Truncate(row.name, IL.Clean(IL.MobDisplayName(m.name)), width)
                row.kind:SetText((m.ctype and m.ctype ~= "") and m.ctype or "-")
                if m.skin == true then
                    row.skin:SetText("可剥"); PanelColor(row.skin, SEC.skin[1], SEC.skin[2], SEC.skin[3])
                elseif m.skin == false then
                    row.skin:SetText("-"); PanelColor(row.skin, C.dim[1], C.dim[2], C.dim[3])
                else
                    row.skin:SetText("?"); PanelColor(row.skin, C.dim[1], C.dim[2], C.dim[3])
                end
                row.hp:SetText(S.HealthText(m, mapID))
                row.id:SetText(tostring(m.id))
                row.lv:SetText((m.lo or 0) > 0 and (m.lo == m.hi and tostring(m.lo) or string.format("%d-%d", m.lo, m.hi)) or "-")
                -- 坐标:取第一个采集点(点是 {x, y, 时间} 或 {x, y})
                local p0 = type(m.pts) == "table" and m.pts[1] or nil
                local px = type(p0) == "table" and tonumber(p0[1]) or nil
                local py = type(p0) == "table" and tonumber(p0[2]) or nil
                if px and py and px > 0 and py > 0 then
                    row.pos:SetText(string.format("%.1f, %.1f", px, py))
                    PanelColor(row.pos, C.dim[1], C.dim[2], C.dim[3])
                else
                    row.pos:SetText("无坐标")
                    PanelColor(row.pos, C.warn[1], C.warn[2], C.warn[3])
                end
                UI.SetPointButton(row.cnt, m, mapID, px, py)
                row.name:Show(); row.kind:Show(); row.skin:Show()
                row.id:Show(); row.lv:Show(); row.pos:Show(); row.hp:Show()
            else
                row.mark(nil)
                row.badge:Hide()
                UI.SetPointButton(row.cnt)
                row.name:Hide(); row.kind:Hide(); row.skin:Hide()
                row.id:Hide(); row.lv:Hide(); row.pos:Hide(); row.hp:Hide()
            end
        end
    end
    if scanPageLabel then
        scanPageLabel:SetText(string.format("第 %d/%d 页  ·  共 %d 种", scanPage, pages, #list))
    end

    -- 各图汇总
    local summary = S.MapSummary()
    local mpages = math.max(1, math.ceil(#summary / SCAN_MAP_ROWS))
    scanMapPageCount = mpages
    if scanMapPage > mpages then scanMapPage = mpages end
    if scanMapPage < 1 then scanMapPage = 1 end
    local mfirst = (scanMapPage - 1) * SCAN_MAP_ROWS + 1
    for i = 1, SCAN_MAP_ROWS do
        local row = scanMapRows[i]
        local s2 = summary[mfirst + i - 1]
        if row then
            if s2 then
                if IL.Truncate then
                    IL.Truncate(row.name, IL.Clean(s2.name or "?"), 170)
                else
                    row.name:SetText(tostring(s2.name or "?"))
                end
                row.mobs:SetText(tostring(s2.mobs or 0))
                row.pts:SetText(tostring(s2.pts or 0))
                row.skin:SetText(tostring(s2.skin or 0))
                row.lv:SetText((s2.lo or 0) > 0 and string.format("%d-%d", s2.lo, s2.hi) or "-")
                row.name:Show(); row.mobs:Show(); row.pts:Show(); row.skin:Show(); row.lv:Show()
                scanMapClickMap[i] = s2.mapID
                if scanMapHit[i] then scanMapHit[i]:Show() end
            else
                row.name:Hide(); row.mobs:Hide(); row.pts:Hide(); row.skin:Hide(); row.lv:Hide()
                scanMapClickMap[i] = nil
                if scanMapHit[i] then scanMapHit[i]:Hide() end
            end
        end
    end
    if scanMapPageLabel then
        scanMapPageLabel:SetText(string.format("第 %d/%d 页  ·  %d 张图有采集", scanMapPage, mpages, #summary))
    end
    if fs.scanLast then
        local la = S.lastAdd
        if la and la.id then
            fs.scanLast:SetText(string.format("最近记录  %s  ·  %d  ·  %s级  ·  %s",
                IL.MobDisplayName(IL.Clean(la.name or "?")), la.id,
                tostring(la.lv or "?"), la.precise and "精确坐标" or "近似坐标"))
        else
            fs.scanLast:SetText("靠近怪物即可自动记录。")
        end
    end
end

-- ============================================================
-- 页 6:剥皮技能(1-300 对照表 / 当前技能 / 和刷怪路线联动)
--   规则:怪级 20 以下需 (怪级-10)x10 点,21 级以上需 怪级x5 点;
--        反过来,1 点剥 1-10 级,100 点剥 20 级,300 点剥 60 级.
-- ============================================================
local skinRows = {}      -- 对照表每行 {a,b,c,skill,level}

local function BuildSkinPage(page)
    local card = Card(page, 0, 0, CONTENT_W, 150, SEC.skin, "本地图采集")
    card.view = IL.Gather.CreateView(page, CONTENT_W - 32, true)
    card.view.frame:SetPoint("TOPLEFT", 16, -31)
    card.legend = IL.Text(page, 11)
    card.legend:SetJustifyH("LEFT")
    card.legend:SetWidth(CONTENT_W - 32)
    layoutRefs.gather = card
    local p = CreateFrame("Frame", nil, page)
    card.details = p
    p:SetSize(CONTENT_W, 660)
    p:SetPoint("TOPLEFT", 0, -158)
    -- 卡 1:当前技能
    Card(p, 0, 0, CONTENT_W, 186, SEC.skin, "当前剥皮技能")
    CreateText(p, "skinNow", 18, SEC.skin[1], SEC.skin[2], SEC.skin[3], "TOPLEFT", 12, -30,
        "GameFontNormalLarge")
    CreateText(p, "skinRange", 12, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -58)
    CreateText(p, "skinRoute", 12, C.ok[1], C.ok[2], C.ok[3], "TOPLEFT", 12, -80)
    CreateText(p, "skinNext", 12, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -102)
    CreateText(p, "skinRank", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -124)

    local refresh = CreateButton(p, "刷新技能", 96, function()
        if IL.Skin then IL.Skin.Invalidate(); IL.Skin.Get(true) end
        UI.Refresh()
        if IL.HUD and IL.HUD.Refresh then IL.HUD.Refresh() end
    end)
    refresh:SetPoint("TOPLEFT", 12, -148)
    local detail = CreateButton(p, "聊天框查看详情", 120, function()
        if IL.Skin then IL.Skin.Print() end
    end)
    detail:SetPoint("TOPLEFT", 114, -148)

    -- 卡 2:1-300 对照表(每 25 点一档)
    Card(p, 0, -194, CONTENT_W, 316, SEC.route,
        "剥皮技能对照表")
    CreateText(p, "skinHeadSkill", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 16, -222):SetText("技能点")
    CreateText(p, "skinHeadLv", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 120, -222):SetText("能剥的怪等级")
    CreateText(p, "skinHeadLth", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 260, -222):SetText("大概皮料")

    local tiers = (IL.Skin and IL.Skin.Tiers) and IL.Skin.Tiers() or {}
    for i = 1, #tiers do
        local y = -246 - (i - 1) * 20
        local a = CreateText(p, "skinSkill" .. i, 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 16, y)
        local b = CreateText(p, "skinLv" .. i, 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 120, y)
        local c = CreateText(p, "skinLth" .. i, 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 260, y)
        a:SetText(string.format("%d 点", tiers[i].skill))
        b:SetText(string.format("1-%d 级", tiers[i].level))
        c:SetWordWrap(false)
        c:SetText(tiers[i].leather)
        skinRows[i] = { a = a, b = b, c = c, skill = tiers[i].skill,
                        level = tiers[i].level, materials = IL.Skin.Materials(tiers[i].level) }
    end

    -- 卡 3:升阶条件与剥皮常识
    Card(p, 0, -518, CONTENT_W, 132, SEC.exp, "升阶条件 / 剥皮常识")
    CreateText(p, "skinRankA", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -546):SetText(
        "学徒 上限75(1 级可学) / 熟练工 上限150(技能 50,角色 10 级)")
    CreateText(p, "skinRankB", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -568):SetText(
        "专家 上限225(技能 125,角色 20 级) / 大师 上限300(技能 200,角色 35 级)")
    CreateText(p, "skinRankC", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -590):SetText(
        "剥皮小刀放在背包里即可。野兽、龙类通常可剥皮。")
    CreateText(p, "skinRankD", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -612):SetText(
        "可剥其他玩家留下的尸体，每具限一次。")
end

-- 刷新剥皮页(技能变了/切到该页/面板刷新时调用)
function UI.RefreshSkinPage()
    if not contents[6] or not IL.Skin then return end
    local info = IL.Skin.Get()
    local card = layoutRefs.gather
    if not fs.skinNow or not card then return end
    local rows = IL.Gather.Rows()
    local first = rows[1]
    local zone = first and (first.zone or (first.mapID and "当前地图" or "正在定位"))
    card.title:SetText(zone and ("本地图采集  ·  " .. zone) or "采集专业")
    local h = 31 + card.view:Layout(rows, 1)
    card.legend:ClearAllPoints()
    card.legend:SetPoint("TOPLEFT", 16, -h-3)
    card.legend:SetTextColor(unpack(IL.Palette().muted))
    local tip = first and rows[#rows].reference and "本图缺少可剥怪物记录，皮料按当前技能估算。"
        or "皮料按本图可剥怪物等级估算，仅供参考。"
    card.legend:SetText(first and (IL.Gather.Legend() .. "\n名称后的数字是所需技能点。" .. tip)
        or "学习采矿、采药或剥皮后，这里会显示技能点和本地图的采集材料。")
    h = h + card.legend:GetStringHeight() + 14
    card.h = h
    card.bg:SetHeight(h)
    card.bar:SetHeight(h)
    card.details:ClearAllPoints()
    card.details:SetPoint("TOPLEFT", 0, -h-8)
    PAGE_H[6] = h + 668
    contents[6]:SetHeight(PAGE_H[6])

    if not info.found then
        fs.skinNow:SetText("未学剥皮")
        fs.skinRange:SetText("剥下的皮可用于制皮或出售。")
        fs.skinRoute:SetText("在主城学习剥皮，再买一把剥皮小刀。")
        PanelColor(fs.skinRoute, C.warn[1], C.warn[2], C.warn[3])
        fs.skinNext:SetText("")
        fs.skinRank:SetText("学习后自动显示技能点。")
    else
        fs.skinNow:SetText(string.format("|T%s:20:20|t 剥皮 %d / %d    %s", info.icon, info.skill, info.max,
            info.rankName or ""))
        fs.skinRange:SetText(string.format(
            "可剥皮的怪物最高 %d 级", info.maxMob))

        local seg = UI.CurrentSeg()
        local lo, hi
        if seg then lo, hi = IL.Core.SegMobRange(seg) end
        if lo and hi then
            if hi <= info.maxMob then
                fs.skinRoute:SetText(string.format(
                    "路线怪物 %d–%d 级，剥皮技能足够。", lo, hi))
                PanelColor(fs.skinRoute, C.ok[1], C.ok[2], C.ok[3])
            elseif lo <= info.maxMob then
                fs.skinRoute:SetText(string.format(
                    "路线怪物 %d–%d 级，超过 %d 级暂时无法剥皮。", lo, hi, info.maxMob))
                PanelColor(fs.skinRoute, C.warn[1], C.warn[2], C.warn[3])
            else
                fs.skinRoute:SetText(string.format(
                    "路线怪物 %d–%d 级，均超过当前上限 %d 级。", lo, hi, info.maxMob))
                PanelColor(fs.skinRoute, C.warn[1], C.warn[2], C.warn[3])
            end
        else
            fs.skinRoute:SetText("当前没有推荐路线,先去路线页选一条.")
            PanelColor(fs.skinRoute, C.dim[1], C.dim[2], C.dim[3])
        end

        local nt = IL.Skin.NextTier(info.skill)
        if nt then
            fs.skinNext:SetText(string.format("再练 %d 点到 %d，可剥 %d 级怪物。",
                nt.skill - info.skill, nt.skill, nt.level))
        else
            fs.skinNext:SetText("剥皮已满 300 点。")
        end
        fs.skinRank:SetText(string.format("%s · 上限 %d 点",
            info.rankName or "?", info.max))
    end

    -- 对照表高亮:技能落在哪一档,整行染成冷银白并加箭头(比普通行更亮)
    local curIdx = 0
    if info.found then
        for i = 1, #skinRows do
            if info.skill >= skinRows[i].skill then curIdx = i end
        end
    end
    for i = 1, #skinRows do
        local row = skinRows[i]
        local on = (i == curIdx)
        local ca = on and C.title or C.text
        local cb = on and C.title or C.text
        local cc = on and C.title or C.dim
        PanelColor(row.a, ca[1], ca[2], ca[3])
        PanelColor(row.b, cb[1], cb[2], cb[3])
        PanelColor(row.c, cc[1], cc[2], cc[3])
        local label = IL.Gather.LeatherLabel(row.materials, info.effective)
        row.c:SetText((on and ">> " or "") .. label)
    end
end

-- ============================================================
-- 页 7:说明(上手步骤 / 卡片配色含义 / 打怪效率建议 / 素材致谢)
-- 文案约定:只用汉字 + ASCII + 半角标点,动态内容过 IL.Clean
-- ============================================================
local helpRows = {}   -- 配色说明行 {blk, name, desc}

local function ColorRow(p, i, color, name, desc, y)
    local row = helpRows[i]
    if not row then row = {}; helpRows[i] = row end

    local blk = row.blk
    if not blk then
        blk = p:CreateTexture(nil, "ARTWORK")
        row.blk = blk
    end
    blk:ClearAllPoints()
    blk:SetColorTexture(color[1], color[2], color[3], 0.95)
    blk:SetPoint("TOPLEFT", 12, y - 2)
    blk:SetSize(14, 11)

    local nm = row.name
    if not nm then
        nm = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        IL.SetFont(nm, 12)
        nm:SetJustifyH("LEFT")
        row.name = nm
    end
    nm:ClearAllPoints()
    nm:SetPoint("TOPLEFT", 34, y + 1)
    IL.OnPalette(nm, function(p) nm:SetTextColor(unpack(p.ink)) end)
    nm:SetText(IL.Clean(name))

    local ds = row.desc
    if not ds then
        ds = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        IL.SetFont(ds, 11)
        ds:SetJustifyH("LEFT")
        ds:SetWordWrap(true)
        row.desc = ds
    end
    ds:ClearAllPoints()
    ds:SetPoint("TOPLEFT", 72, y + 2)
    IL.OnPalette(ds, function(p) ds:SetTextColor(unpack(p.muted)) end)
    ds:SetWidth(CONTENT_W - 72 - 12)
    ds:SetText(IL.Clean(desc))
end

local function BuildHelpPage(p)
    -- 卡 1:怎么用
    Card(p, 0, 0, CONTENT_W, 172, SEC.state, "快速上手")
    CreateText(p, "helpStep1", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -28):SetText(
        "1. 输入 /il 打开面板，点追踪框右侧的 + 展开明细。")
    CreateText(p, "helpStep2", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -50):SetText(
        "2. 从「线路」选择升级、打钱、一命或采矿线，在「路线优化」设置人形优先和等级差。")
    CreateText(p, "helpStep3", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -72):SetText(
        "3. 在「记录」页点击已完成的等级，回顾战斗用时与击杀数。")
    CreateText(p, "helpStep4", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -94):SetText(
        "4. 在「模式」中选择「自选地图」，点选地图后生效。右上角可以开始或停止导航。")
    CreateText(p, "helpStep5", 11, C.ok[1], C.ok[2], C.ok[3], "TOPLEFT", 12, -116):SetText(
        "5. 在「导航」页开启骷髅标记，优先目标更醒目。")
    CreateText(p, "helpStep6", 11, C.ok[1], C.ok[2], C.ok[3], "TOPLEFT", 12, -138):SetText(
        "6. 在「销毁」页管理自动删除名单，加入前请核对物品。")

    Card(p, 0, -180, CONTENT_W, 172, SEC.grey, "看懂升级追踪")
    local rows = {
        { C.gold,   "剩余", "按每只怪的经验估算，已计入双倍经验。" },
        { C.accent, "进度", "进度条显示本级经验，展开可看击杀数和预计总数。" },
        { C.title,  "用时", "战斗用时只统计完成击杀的战斗，不含赶路与休息。" },
        { C.ok,     "采集", "红色材料暂时无法采集。打开专业页查看技能门槛和颜色含义。" },
        { C.warn,   "导航", "点击停止导航后不会自动重启。再次点击即可跟随路线。" },
        { C.danger, "销毁", "请先核对名单。清空名单不会恢复已销毁的物品。" },
    }
    for i = 1, #rows do
        local r = rows[i]
        ColorRow(p, i, r[1], r[2], r[3], -208 - (i - 1) * 23)
    end

    -- 卡 3:效率建议
    Card(p, 0, -360, CONTENT_W, 176, SEC.exp, "提高打怪效率")
    CreateText(p, "helpAdv1", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -388):SetText(
        "剥皮 · 皮料可制皮或卖给商人。")
    CreateText(p, "helpAdv2", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -416):SetText(
        "休息 · 在旅馆或主城下线，积累双倍经验。")
    CreateText(p, "helpAdv3", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -444):SetText(
        "帐篷 · 出发前先休息，积累经验加成。")
    CreateText(p, "helpAdv4", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -472):SetText(
        "轮换 · 双倍经验用完，可换其他角色继续练级。")
    CreateText(p, "helpAdv5", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -504):SetText(
        "选点 · 优先找比自己低两级左右的怪物。")

    -- 卡 4:致谢
    Card(p, 0, -544, CONTENT_W, 160, SEC.route, "素材与思路致谢(版权归原作者)")
    CreateText(p, "helpThx1", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -572):SetText(
        "导航箭头贴图取自 RXP(作者 PandaExp),感谢作者.")
    CreateText(p, "helpThx2", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -596):SetText(
        "导航箭头:箭头贴图取自 PandaExp / RestedXP(转载翻译:抖音@熊猫电竞),感谢原作者与译者.")
    CreateText(p, "helpThx3", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -620):SetText(
        "营地指南参考 DingDash 3.1.0，怪物和刷点参考 QuestieDB 与本地任务数据库。")
    CreateText(p, "helpThx4", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -644):SetText(
        "剥皮对照:剥皮技能与怪级换算是经典 60 级通用规则(怪级x5,(怪级-10)x10),供参考.")
    CreateText(p, "helpThx5", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -668):SetText(
        "本插件只复用上述贴图素材与数据,不含它们的功能代码;版权归各原作者,在此一并致谢.")
end

-- 单页构建容错:某一页里某个控件/数据调用出错时,只跳过这一页 + 打印行号,
-- 绝不让"所有页"一起打不开(玩家至少还能用其它页和命令,也能把错误发给我们)
local uiBuildErrs = {}
local function SafePage(n, name, fn, pg)
    local ok, err = pcall(fn, pg)
    if not ok then
        uiBuildErrs[#uiBuildErrs + 1] = "第" .. n .. "页(" .. name .. "): " .. tostring(err)
        print("|cffd15e58[纯打怪升级] 第 " .. n .. " 页「" .. name .. "」构建失败|r: "
            .. tostring(err) .. "  —— 其它页照常可用")
    end
    return ok
end

-- 面板构建错误(空表 = 正常)
function UI.BuildErrors() return uiBuildErrs end

local function AnimatePosition(widget, from, target, seconds, place)
    widget:SetScript("OnUpdate", nil)
    if not seconds or not from or from == target then place(target); return end
    local elapsed = 0
    widget:SetScript("OnUpdate", function(self, dt)
        elapsed = elapsed + dt
        local t = math.min(1, elapsed / seconds)
        place(target + (from - target) * (1 - t)^3)
        if t == 1 then self:SetScript("OnUpdate", nil) end
    end)
end

local function ToggleSwitch(parent, text, width, onChange)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(width, 24)
    local bg = button:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    local pill = button:CreateTexture(nil, "ARTWORK")
    pill:SetSize(32, 16)
    pill:SetPoint("RIGHT", -5, 0)
    local thumb = button:CreateTexture(nil, "OVERLAY")
    thumb:SetSize(12, 12)
    local position
    local function place(x)
        position = x
        thumb:ClearAllPoints()
        thumb:SetPoint("LEFT", pill, "LEFT", x, 0)
    end
    place(2)

    local label = IL.Text(button, 12)
    label:SetPoint("LEFT", 8, 0)
    label:SetPoint("RIGHT", pill, "LEFT", -46, 0)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    label:SetText(text)
    IL.ThemeText(label)

    local state = IL.Text(button, 11)
    state:SetPoint("RIGHT", pill, "LEFT", -9, 0)
    local checked, hovering, pressed = false, false, false
    local function paint(p)
        local row = pressed and p.tint or hovering and p.control or p.header
        local fill = checked and p.progress or p.tint
        bg:SetColorTexture(unpack(row))
        pill:SetColorTexture(unpack(fill))
        thumb:SetColorTexture(unpack(checked and p.on or p.ink))
        state:SetTextColor(unpack(checked and p.ink or p.muted))
        state:SetText(checked and "开启" or "关闭")
    end
    local function redraw()
        paint(IL.Palette())
    end
    function button:GetChecked()
        return checked
    end
    function button:SetChecked(value, animate)
        value = not not value
        if value == checked then return end
        checked = value
        AnimatePosition(button, position, checked and 18 or 2, animate and 0.12, place)
        redraw()
    end
    button:SetScript("OnEnter", function() hovering = true; redraw() end)
    button:SetScript("OnLeave", function() hovering, pressed = false, false; redraw() end)
    button:SetScript("OnMouseDown", function() pressed = true; redraw() end)
    button:SetScript("OnMouseUp", function() pressed = false; redraw() end)
    button:SetScript("OnHide", function()
        hovering, pressed = false, false
        button:SetScript("OnUpdate", nil)
        place(checked and 18 or 2)
        redraw()
    end)
    button:SetScript("OnClick", function()
        button:SetChecked(not checked, true)
        if onChange then onChange(checked) end
        IL.FadeIn(state)
    end)
    IL.OnPalette(button, paint)
    return button
end


local function DisplaySavedValue(box)
    local value = IL.Text(box, 12)
    value:SetPoint("CENTER")
    local function paintValue()
        local p = IL.Palette()
        value:SetTextColor(unpack(p.ink))
        if not box:HasFocus() then box:SetTextColor(0,0,0,0) end
    end
    IL.OnPalette(value, paintValue)
    box:HookScript("OnEnter", paintValue)
    box:HookScript("OnLeave", paintValue)
    box:HookScript("OnEditFocusGained", function(self)
        value:Hide()
        self:SetTextColor(unpack(IL.Palette().ink))
        self:HighlightText()
    end)
    box:HookScript("OnEditFocusLost", function(self)
        self:SetTextColor(0,0,0,0)
        value:Show()
    end)
    return value
end

local function BuildRouteOptions(parent)
    local function apply()
        IL.Core.ClearMobCache()
        if IL.Efficiency then IL.Efficiency.Refresh(IL.PlayerLevel(), "style") end
        UI.ApplyRoute(UI.CurrentSeg(), false, true)
    end
    local function toggle(key, title, x, width)
        local b = ToggleSwitch(parent, title, width, function(on)
            IL.DB[key] = on
            apply()
        end)
        b:SetPoint("TOPLEFT", x, -114)
        inputs[key] = b
    end
    CreateText(parent, "optimization", 12, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 16, -120)
    fs.optimization:SetText("路线优化")
    toggle("preferHumanoid", "人形优先", 86, 164)
    toggle("useLevelGap", "怪物至少比我低", 262, 202)
    local edit = CreateInput(parent, "levelGap", 52, true)
    edit:SetPoint("TOPLEFT", 474, -114)
    CreateText(parent, "gapUnit", 12, C.text[1], C.text[2], C.text[3], "TOPLEFT", 536, -120)
    fs.gapUnit:SetText("级")
    local function commit(self)
        local value = tonumber(self:GetText())
        if not value or value < 1 or value > 59 or value ~= math.floor(value) then
            print("[纯打怪升级] 等级差请填 1 到 59 的整数。")
            self:SetText(tostring(IL.Core.LevelGapSetting(IL.DB)))
        elseif value ~= IL.Core.LevelGapSetting(IL.DB) then
            IL.DB.levelGap = value
            if IL.DB.useLevelGap then apply() else UI.Refresh() end
        end
    end
    edit:HookScript("OnEditFocusLost", commit)
    edit:SetScript("OnEnterPressed", function(self) commit(self); self:ClearFocus() end)
    edit:SetScript("OnEscapePressed", function(self)
        self:SetText(tostring(IL.Core.LevelGapSetting(IL.DB)))
        self:ClearFocus()
    end)
    layoutRefs.savedGap = DisplaySavedValue(edit)
end

local function SwitchNavigation()
    local nav, db = IL.Nav, IL.DB
    if nav.IsAutoRunning() or db.navFollow or nav.GetGuidance() then
        nav.SetFollow(false)
        nav.ClearHold()
    else
        if not UI.CurrentSeg() then UI.NoRoute(); return end
        nav.SetFollow(true)
        local seg = UI.CurrentSeg()
        if seg then nav.StartAuto(seg, db.faction) end
    end
    RefreshRouteViews()
end

local function ShowTargetOnMap()
    local nav = IL.Nav
    local point = nav.GetGuidance()
    if not point then
        local seg = UI.CurrentSeg()
        if not seg then UI.NoRoute(); return end
        local step = nav.GetPoint(seg, nav.GetAutoStep(), IL.DB.faction)
        if not (step and step.mapID and step.x and step.y) then UI.NoRoute(); return end
        point = {mapID = step.mapID, x = step.x, y = step.y, name = step.name, seg = seg,
            mobHi = step.lvHi, npcID = step.npcID}
    end
    nav.SetFocus(point.mapID, point.x, point.y, point.name, point.seg, point.mobHi, point.mobRoute, point.npcID)
    local focus = nav.GetFocus()
    if focus and focus.mapID == point.mapID and focus.x == point.x and focus.y == point.y and IL.WorldMap then
        IL.WorldMap.OpenFocus(frame)
    end
end

local function UpdateNavigation(seg)
    local nav, db = IL.Nav, IL.DB
    local active, travel, waiting = nav.GetGuidance()
    local running = nav.IsAutoRunning()
    local on = active or running or db.navFollow
    local state = travel and "跨地图导航中" or active and (running and "自动导航中" or "手动导航中")
        or (on and (seg and "等待导航" or "等待路线") or "导航已停止")
    if fs.navState:GetText() ~= state then
        fs.navState:SetText(state)
        IL.FadeIn(fs.navState)
    end
    local p = IL.Palette()
    layoutRefs.navLight:SetColorTexture(unpack((travel or active) and p.progress or p.muted))
    fs.navState:SetWidth(fs.navState:GetStringWidth() + 10)
    local toggle = layoutRefs.navToggle
    toggle:SetText(on and "停止导航" or "开始导航")
    toggle:SetSelected(not on and seg ~= nil)
    toggle:SetEnabled(not not (on or seg))
    toggle:SetAlpha((on or seg) and 1 or 0.5)
    local point = running and seg and nav.GetPoint(seg, nav.GetAutoStep(), db.faction) or active
    if not point and seg then point = nav.GetPoint(seg, nav.GetAutoStep(), db.faction) end
    local located = point and point.mapID and point.x and point.y
    local destination = "暂无目标，请先选择路线"
    if located then
        local map = seg and seg.mining and point.mapID == seg.mapID and seg.map
            or IL.ZoneData.GetName(point.mapID) or point.mapName or (seg and seg.map) or "地图"
        destination = string.format("%s   %.1f, %.1f    ·    %s", map, point.x, point.y, point.name or "刷怪点")
    elseif IL.Core.IsHardcore(db) then
        destination = IL.PlayerLevel() < 6 and "一命安全线从 6 级开始推荐怪点" or "当前没有符合一命等级要求的怪点"
    elseif seg and IL.Core.RequiredLevelGap(db) > 0 then
        destination = "当前路段没有符合等级差的导航目标，请调整等级差或切换路段。"
    end
    IL.Truncate(fs.navTarget, destination, CONTENT_W - 32)
    IL.Truncate(fs.overviewTarget, destination, CONTENT_W - 32)
    IL.Truncate(fs.routeGoal, destination, CONTENT_W - 54)
    IL.Truncate(fs.routeStep, travel and ("下一步  ·  " .. travel) or waiting
        or IL.Core.IsHardcore(db) and string.format("一命安全线只推荐至少比你低 %d 级的怪物。", IL.Core.RequiredLevelGap(db))
        or (not located and seg and IL.Core.RequiredLevelGap(db) > 0) and "已保留当前线路。降低等级差或关闭限制后恢复推荐。"
        or IL.Core.ActiveMine(seg) and "正在前往备选矿区。在「矿区」中选择「跟随主线」可返回。"
        or seg and seg.mining and seg.note
        or RouteMode(db) == "map" and "已固定地图。更换路段可选其他地图，切换模式可恢复自动换段。"
        or db.routeKey and "已固定路段。选择「按等级自动换段」恢复推荐。"
        or not seg and "从「模式」或「线路」选择其他路线。"
        or on and "升级后自动换段，点击下方怪物可锁定目标。"
        or "导航已停止。点右上角「开始导航」跟随当前路线。", CONTENT_W - 54)
    fs.navHint:SetText(travel and ("下一步  ·  " .. travel) or waiting or active and (running and "跟随箭头前往目标，升级换段后自动更新。" or "正在前往手选目标。停止后重新开始，即可恢复自动跟随。")
        or not seg and "可在路线页切换模式，或等待符合条件的路段。"
        or on and "跟随已开启，等待可用的导航目标。"
        or "上方显示推荐位置。点击右上角「开始导航」跟随路线。")
    layoutRefs.navFind:SetEnabled(not not located)
    layoutRefs.navFind:SetAlpha(located and 1 or 0.5)
    layoutRefs.travel, layoutRefs.waiting = travel, waiting
    layoutRefs.navPoint, layoutRefs.navRunning, layoutRefs.follow = active, running, db.navFollow
end

local TAB_GAP = 4
local TAB_WIDTH = math.floor((CONTENT_W - TAB_GAP * (NTABS - 1)) / NTABS)
local function BuildTabs()
    for i, title in ipairs(TAB_LABELS) do
        local b = CreateFrame("Button", nil, frame)
        b:SetSize(TAB_WIDTH, 30)
        b:SetPoint("TOPLEFT", PAD + (i - 1) * (TAB_WIDTH + TAB_GAP), -42)
        local label = IL.Text(b, 13)
        b:SetFontString(label)
        label:SetPoint("CENTER")
        b:SetText(title)
        local fill = b:CreateTexture(nil, "BACKGROUND")
        fill:SetAllPoints()
        local hovered, pressed = false, false
        local function paint()
            local p = IL.Palette()
            local c = b.ilSelected and p.progress or p.ink
            fill:SetColorTexture(c[1],c[2],c[3], pressed and 0.32 or hovered and 0.20 or b.ilSelected and 0.13 or 0)
            label:SetTextColor(unpack((b.ilSelected or hovered) and p.ink or p.muted))
        end
        function b:SetSelected(value) self.ilSelected = value; paint() end
        local function reset() hovered, pressed = false, false; paint() end
        b:SetScript("OnEnter", function() hovered = true; paint() end)
        b:SetScript("OnMouseDown", function() pressed = true; paint() end)
        b:SetScript("OnMouseUp", function() pressed = false; paint() end)
        b:SetScript("OnLeave", reset)
        b:SetScript("OnHide", reset)
        b:SetScript("OnClick", function() UI.SelectTab(i) end)
        IL.OnPalette(b, paint)
        tabBtns[i] = b
    end
    local indicator = CreateFrame("Frame", nil, frame)
    indicator:SetSize(TAB_WIDTH, 3)
    local bar = indicator:CreateTexture(nil, "ARTWORK")
    bar:SetAllPoints()
    IL.ThemeSurface(bar, "progress")
    local function place(x)
        indicator.x = x
        indicator:ClearAllPoints()
        indicator:SetPoint("TOPLEFT", PAD + x, -70)
    end
    layoutRefs.alignTab = function(index, animate)
        local target = (index - 1) * (TAB_WIDTH + TAB_GAP)
        AnimatePosition(indicator, indicator.x, target, animate and 0.15, place)
    end
end

local function BuildFrame()
    for i = #uiBuildErrs, 1, -1 do uiBuildErrs[i] = nil end
    frame = CreateFrame("Frame", "IL_MainFrame", UIParent)
    -- 固定尺寸(用户要求:后台面板不再拖动改大小)
    frame:SetFrameStrata("DIALOG")
    frame:SetSize(PANEL_W, PANEL_H)
    if IL.GetUIScale then frame:SetScale(FinalScale(IL.GetUIScale())) end
    frame:SetPoint("CENTER", 0, 0)
    frame:SetResizable(false)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    IL.BindWindowPosition(frame, "mainPos")
    -- 尺寸固定,只需要在显示时排一次版
    frame:SetScript("OnShow", function(self)
        UI.Relayout()
        IL.FadeIn(self)
    end)

    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(frame)
    bg:SetColorTexture(C.bg[1], C.bg[2], C.bg[3], C.bg[4])
    -- 顶部一条细强调线,暗黑风格的点睛
    local topLine = frame:CreateTexture(nil, "ARTWORK")
    IL.OnPalette(topLine, function(p)
        local c, base = p.progress, p.background
        topLine:SetColorTexture(c[1], c[2], c[3], 0.95)
        bg:SetColorTexture(unpack(base))
    end)
    topLine:SetPoint("TOPLEFT", 1, -1)
    topLine:SetPoint("TOPRIGHT", -1, -1)
    topLine:SetHeight(2)

    local close = IL.CloseButton(frame)
    close:SetPoint("TOPRIGHT", -4, -4)
    close:SetScript("OnClick", function(self)
        -- 用 self:GetParent() 而不是 upvalue frame:万一面板重建过,
        -- 旧面板上的 ✕ 也得关掉它自己那一张,不能跑去关新的
        local p = self:GetParent() or frame
        if p and p.Hide then p:Hide() end
    end)

    CreateText(frame, "title", 18, C.title[1], C.title[2], C.title[3], "TOPLEFT", PAD + 4, -13):SetText("升级助手")
    fs.title:SetWidth(90)
    CreateText(frame, "identity", 12, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 110, -17):SetWidth(242)
    local status = CreateText(frame, "navState", 12, C.text[1], C.text[2], C.text[3], "TOPRIGHT", -162, -17)
    status:SetWidth(120)
    status:SetWordWrap(false)
    status:SetJustifyH("RIGHT")
    local toggle = IL.ActionButton(frame, "开始导航")
    toggle:SetPoint("TOPLEFT", 491, -10)
    toggle:SetSize(96, 26)
    toggle:SetScript("OnClick", SwitchNavigation)
    layoutRefs.navToggle = toggle
    local light = frame:CreateTexture(nil, "ARTWORK")
    light:SetSize(6, 6)
    light:SetPoint("RIGHT", status, "LEFT", 0, 0)
    layoutRefs.navLight = light
    local elapsed = 0
    frame:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.3 or IL.instancePaused or not IL.DB then return end
        elapsed = 0
        local point, travel, waiting = IL.Nav.GetGuidance()
        if layoutRefs.navPoint ~= point or travel ~= layoutRefs.travel or waiting ~= layoutRefs.waiting
            or layoutRefs.navRunning ~= IL.Nav.IsAutoRunning()
            or layoutRefs.follow ~= IL.DB.navFollow then
            UpdateNavigation(UI.CurrentSeg())
        end
    end)
    BuildTabs()
    Line(frame, -72, CONTENT_W, PAD)

    -- ===== 分页:每页套一层 ScrollFrame,内容再长也能滚动,绝不跑出面板 =====
    for i = 1, NTABS do
        local host = CreateFrame("Frame", nil, frame)
        host:SetPoint("TOPLEFT", PAD, -80)
        host:SetPoint("BOTTOMRIGHT", -PAD + 6, 10)
        host:Hide()
        pages[i] = host

        local sf = IL.ScrollFrame(host, "IL_PageScroll" .. i)
        sf:SetPoint("TOPLEFT", 0, 0)
        sf:SetPoint("BOTTOMRIGHT", -SCROLL_W, 0)
        host.sf = sf

        local content = CreateFrame("Frame", nil, sf)
        content:SetSize(CONTENT_W, 800)
        if sf.SetScrollChild then sf:SetScrollChild(content) end
        contents[i] = content
    end

    ------------------------------------------------------------
    -- 页 1:概览(身份 / 升级计算 / 怪物经验来源 / 说明)
    ------------------------------------------------------------
    local p1 = contents[1]
    Card(p1, 0, 0, CONTENT_W, 60, SEC.state, "角色与当前路线")

    -- 阵营/种族/线路已经是全自动识别(登录时 SyncIdentity),这里不再放"重新识别"按钮
    CreateText(p1, "faction", 12, SEC.state[1], SEC.state[2], SEC.state[3], "TOPLEFT", 12, -28)
    fs.faction:SetWidth(CONTENT_W - 24)

    -- 醒目计算框(暗黑主题)
    Card(p1, 0, -68, CONTENT_W, 146, SEC.exp, "升级进度")
    calcBox = CreateFrame("Frame", nil, p1)
    calcBox:SetPoint("TOPLEFT", 10, -96)
    calcBox:SetSize(CONTENT_W - 20, 108)
    local cbBg = calcBox:CreateTexture(nil, "BACKGROUND")
    cbBg:SetAllPoints(calcBox)
    IL.OnPalette(cbBg, function(p) cbBg:SetColorTexture(unpack(p.header)) end)
    calcBox:SetFrameLevel(p1:GetFrameLevel() + 2)

    CreateText(calcBox, "xp", 13, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -8)
    CreateText(calcBox, "rest", 12, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -28)
    CreateText(calcBox, "result", 20, C.warn[1], C.warn[2], C.warn[3], "TOPLEFT", 12, -48,
        "GameFontNormalLarge")
    CreateText(calcBox, "mobxp", 12, C.ok[1], C.ok[2], C.ok[3], "TOPLEFT", 12, -84)

    -- 怪物经验来源:默认自动学习就够用,三选一和手输都收起来(用户反馈多余)
    local cSrc = Card(p1, 0, -222, CONTENT_W, 52, SEC.route, "怪物经验来源")
    modeButtons.learn = ModeButton(p1, "learn", "自动学习", 96)
    modeButtons.manual = ModeButton(p1, "manual", "手动输入", 96)
    modeButtons.estimate = ModeButton(p1, "estimate", "公式估算", 96)
    modeButtons.learn:SetPoint("TOPLEFT", 12, -274)
    modeButtons.manual:SetPoint("TOPLEFT", 114, -274)
    modeButtons.estimate:SetPoint("TOPLEFT", 216, -274)
    modeButtons.learn:Hide()
    modeButtons.manual:Hide()
    modeButtons.estimate:Hide()
    CreateText(p1, "modeState", 12, SEC.route[1], SEC.route[2], SEC.route[3],
        "TOPLEFT", 12, cSrc.y - 26):SetText(
        "等待读取经验")

    inputs.manual = CreateInput(p1, "manual", 66, true)
    inputs.manual:SetPoint("TOPLEFT", 82, -304)
    inputs.manual:Hide()

    inputs.mobLevel = CreateInput(p1, "mobLevel", 50, true)
    inputs.mobLevel:SetPoint("TOPLEFT", 234, -304)
    inputs.mobLevel:Hide()

    local eliteBtn = CreateFrame("CheckButton", nil, p1, "UICheckButtonTemplate")
    eliteBtn:SetSize(20, 20)
    eliteBtn:SetPoint("TOPLEFT", 300, -304)
    eliteBtn:SetChecked(false)
    eliteBtn:SetScript("OnClick", function(self)
        IL.DB.isElite = self:GetChecked() and true or false; UI.Refresh()
    end)
    inputs.elite = eliteBtn
    eliteBtn:Hide()

    -- 说明 + 按钮(灰蓝)
    local cHelp = Card(p1, 0, -282, CONTENT_W, 84, SEC.grey, "击杀统计")
    CreateText(p1, "xpTip", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, cHelp.y - 28):SetText(
        "")
    CreateText(p1, "hint", 12, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, cHelp.y - 50):SetText("")

    Card(p1, 0, -374, CONTENT_W, 110, SEC.route, "下一处刷怪点")
    CreateText(p1, "overviewTarget", 14, C.text[1], C.text[2], C.text[3], "TOPLEFT", 16, -408)
    local change = CreateButton(p1, "切换路线", 122, function() UI.SelectTab(2) end)
    change:SetPoint("TOPLEFT", 16, -444)
    change:SetSelected(true)
    CreateButton(p1, "查看导航", 116, function() UI.SelectTab(3) end):SetPoint("TOPLEFT", 148, -444)

    -- "刷新计算"/"清空学习样本"两个按钮删掉了:计算本来就是自动刷新,
    -- 清样本对普通玩家只会误点.需要重置用命令 /il resetsamples.

    ------------------------------------------------------------
    -- 页 2:路线(默认最优 / 起手线 / 备选营地)
    ------------------------------------------------------------
    local p2 = contents[2]

    local cRoute = Card(p2, 0, 0, CONTENT_W, 270, SEC.route, "升级路线")
    layoutRefs.routeCard = cRoute
    layoutRefs.modeSelect = RouteSelect(p2, "IL_ModeSelect", "模式", 12, -30, 184, SelectMode)
    layoutRefs.lineSelect = RouteSelect(p2, "IL_LineSelect", "线路", 204, -30, 246, SelectLine)
    local library = CreateButton(p2, "路线库", 116, UI.ShowRoutePicker)
    library:SetPoint("TOPLEFT", 458, -30)
    library:SetHeight(32)
    library:SetSelected(true)
    layoutRefs.segmentSelect = RouteSelect(p2, "IL_SegmentSelect", "路段", 12, -72, 292, SelectSegment)
    layoutRefs.styleSelect = RouteSelect(p2, "IL_StyleSelect", "刷怪偏好", 312, -72, 262, SelectStyle)
    BuildRouteOptions(p2)
    CreateText(p2, "routeSummary", 12, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 16, -241)
    fs.routeSummary:SetWidth(302)
    fs.routeSummary:SetWordWrap(false)
    local detail = CreateFrame("Frame", nil, p2)
    detail:SetPoint("TOPLEFT", 12, -150)
    detail:SetSize(CONTENT_W - 24, 70)
    local well = detail:CreateTexture(nil, "BACKGROUND")
    well:SetAllPoints()
    IL.ThemeSurface(well, "control")
    layoutRefs.routeDetail = detail
    CreateText(detail, "routeGoal", 14, C.text[1], C.text[2], C.text[3], "TOPLEFT", 12, -12)
    CreateText(detail, "routeStep", 12, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, -40)
    local clear = CreateButton(p2, "撤销全部跳过", 106, function()
        local seg = UI.CurrentSeg()
        if seg then IL.Strategy.Clear(seg.mapID or seg.steps[1].mapID) end
        IL.Efficiency.Refresh(IL.PlayerLevel(), "style")
        RefreshRouteViews()
    end)
    clear:SetPoint("TOPRIGHT", -150, -236)
    layoutRefs.restore = clear

    -- 卡 2:本段可打怪


    -- 本段可打怪:等级范围内**全部**怪种都能选(一页 8 种,多页翻页)
    -- 排版要点:
    --   各列独立定位(都进自检表),宽度固定,绝不互相压字;
    --   排序 = 可剥皮(野兽/龙类) > 普通怪 > 人型(血少会逃跑),同档按刷点数;
    --   透明按钮只负责点击,不参与文字布局.
    local mobPanel=CreateFrame("Frame",nil,p2)
    mobPanel:SetAllPoints(p2)
    local empty = CreateFrame("Frame", nil, p2)
    empty:SetPoint("TOPLEFT", cRoute.bg, "BOTTOMLEFT", -CARD_INSET, -10)
    empty:SetSize(CONTENT_W, 138)
    empty:Hide()
    layoutRefs.emptyRoute = empty
    Card(empty, 0, 0, CONTENT_W, 138, SEC.route, "暂时没有可推荐的怪物")
    CreateText(empty, "emptyHint", 13, C.text[1], C.text[2], C.text[3], "TOPLEFT", 16, -41)
    local resume = CreateButton(empty, "切换到自动升级", 142, UI.SetRouteAuto)
    resume:SetPoint("TOPLEFT", 16, -92)
    layoutRefs.resume = resume
    UI.BuildCampGuide(p2,mobPanel)
    local c2 = Card(mobPanel, 0, -280, CONTENT_W, 300, SEC.exp, "本段可打怪")
    layoutRefs.routeCard2 = c2
    local c2y = c2.y
    local wheelArea = CreateFrame("Frame", nil, mobPanel)
    wheelArea:SetPoint("TOPLEFT", 10, c2y)
    wheelArea:SetSize(CONTENT_W - 20, c2.h)
    EnableMobWheel(wheelArea)

    local function MobCell(col, key, y, size)
        local right = col[4]
        local label = CreateText(mobPanel, key, size, C.dim[1], C.dim[2], C.dim[3],
            right and "TOPRIGHT" or "TOPLEFT", right and -right or 20, y)
        label:SetWidth(col[3])
        label:SetJustifyH(right and "RIGHT" or "LEFT")
        label:SetWordWrap(false)
        return label
    end
    for j, col in ipairs(MOB_COLUMNS) do
        local head = MobCell(col, "mobHead" .. j, c2y - 26, 10)
        if col[2] == "Ct" then head:SetJustifyH("CENTER") end
        head:SetText(col[1])
    end
    for i = 1, MOB_PAGE_ROWS do
        local rowY = c2y - 48 - (i - 1) * 24
        local cells = {}
        for j, col in ipairs(MOB_COLUMNS) do
            if col[2] == "Ct" then
                cells[j] = UI.PointButton(mobPanel, rowY + 2)
                EnableMobWheel(cells[j])
            else
                cells[j] = MobCell(col, "mobPick" .. col[2] .. i, rowY, j == 1 and 11 or 10)
            end
        end
        -- 刷点按钮独立响应，避免切换锁定目标。
        local b = CreateFrame("Button", nil, mobPanel)
        b:SetSize(CONTENT_W - MOB_R_CNT - MOB_CNT_W - 14, 24)
        b:SetPoint("TOPLEFT", 10, rowY + 4)
        EnableMobWheel(b)
        b:RegisterForClicks("LeftButtonUp","RightButtonUp")
        if IL.Strategy then
            b:SetScript("OnEnter",function(self) UI.MobDetails(self,mobPickRows[i]) end)
            local function leave(self)
                if IL.TipOK() and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
            end
            b:SetScript("OnLeave",leave)
            b:SetScript("OnHide",leave)
        end
        b:SetScript("OnClick", function(_,button)
            local cell = mobPickRows[i]
            local mob = cell and cell.mob
            local seg2 = UI.CurrentSeg()
            if not mob or not seg2 then return end
            if button=='RightButton' then
                if IL.Strategy then UI.SkipMob(seg2,mob) end
                return
            end
            local newName
            local key = IL.Core.MobPickKey(seg2)
            local db = IL.DB
            local name = db.mobPick and db.mobPick[key]
            local map = db.mobPickMap and db.mobPickMap[key]
            local id = db.mobPickID and db.mobPickID[key]
            if name ~= mob.name or (map and map ~= mob.mapID) or (id and id ~= mob.npcID) then
                newName = mob.name
            end
            if not IL.Core.SetMobPick(seg2, newName, mob.mapID, mob.npcID) then return end
            mobPage = 1
            RefreshRouteViews()
            if newName and mob.noPos then
                print("[纯打怪升级] 暂无坐标，到达怪物附近后用 /il mobhere 记录")
            end
        end)
        mobPickRows[i] = { btn = b, text = cells[1], level = cells[2], kind = cells[3],
                           tag = cells[4], id = cells[5], hp = cells[6], pos = cells[7], cnt = cells[8],
                           mark = UI.RowMark(mobPanel, cells[1], rowY, 22, true) }
    end

    -- 翻页 + 范围切换(怪种多于 8 种时翻页;整图模式会多得多)
    mobPrevBtn = CreateButton(mobPanel, "< 上页", 78, function()
        UI.MobPageStep(-1)     -- 第一页再往上 -> 末页
    end)
    mobPrevBtn:SetPoint("TOPLEFT", 12, c2y - 240)
    mobNextBtn = CreateButton(mobPanel, "下页 >", 78, function()
        UI.MobPageStep(1)      -- 末页再往下 -> 第一页
    end)
    mobNextBtn:SetPoint("TOPLEFT", 96, c2y - 240)
    mobScopeBtn = CreateButton(mobPanel, "整图", 78, function()
        local cur = IL.Core.GetMobScope and IL.Core.GetMobScope() or "map"
        IL.Core.SetMobScope(cur == "map" and "seg" or "map")
        mobPage = 1
        if IL.Efficiency then IL.Efficiency.Refresh(IL.PlayerLevel(), "scope") end
        RefreshRouteViews()
    end)
    mobScopeBtn:SetPoint("TOPLEFT", 180, c2y - 240)
    EnableMobWheel(mobPrevBtn)
    EnableMobWheel(mobNextBtn)
    EnableMobWheel(mobScopeBtn)
    mobPageLabel = CreateText(mobPanel, "mobPickPage", 10, C.dim[1], C.dim[2], C.dim[3],
        "TOPLEFT", 266, c2y - 244)
    mobPageLabel:SetWidth(CONTENT_W - 266 - 12)
    mobPageLabel:SetText("")

    CreateText(mobPanel, "mobPickHint", 10, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, c2y - 276):SetText(
        "悬停看详情 · 左键锁定或解锁 · 右键跳过推荐 10 分钟 · 点击刷点看地图 · ≈ 估算")

    ------------------------------------------------------------
    -- 页 3:导航 / 地图标记
    ------------------------------------------------------------
    local p3 = contents[3]
    Card(p3, 0, 0, CONTENT_W, 138, SEC.route, "导航目标")
    CreateText(p3, "navTarget", 15, C.text[1], C.text[2], C.text[3], "TOPLEFT", 16, -34)
    CreateText(p3, "navHint", 12, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 16, -64)
    local navFind = CreateButton(p3, "在地图查看", 132, ShowTargetOnMap)
    navFind:SetPoint("TOPLEFT", 16, -96)
    layoutRefs.navFind = navFind
    CreateButton(p3, "切换路线", 116, function() UI.SelectTab(2) end):SetPoint("TOPLEFT", 158, -96)
    Card(p3, 0, -150, CONTENT_W, 252, SEC.exp, "自动标记优先目标")
    local function SkullChk(key, label, y, onClick)
        local c = ToggleSwitch(p3, label, CONTENT_W - 24, function(on)
            onClick(on)
            UI.Refresh()
        end)
        c:SetPoint("TOPLEFT", 12, y)
        inputs[key] = c
    end

    SkullChk("skullOn", "用骷髅标记附近目标", -178, function(on)
        IL.DB.autoSkull = on
        if IL.AutoMark then IL.AutoMark.Tick() end
    end)
    SkullChk("skullLevel", "只标记比我低 4 级到高 3 级的怪物", -208, function(on)
        IL.DB.skullLevelFilter = on
        if IL.AutoMark then IL.AutoMark.Tick() end
    end)
    SkullChk("skullSkin", "只标记能剥皮的怪物", -238, function(on)
        IL.DB.skullSkinOnly = on
        if IL.AutoMark then IL.AutoMark.Tick() end
    end)
    SkullChk("skullRoute", "只标记当前路线的目标怪物", -268, function(on)
        IL.DB.skullRouteOnly = on
        if IL.AutoMark then IL.AutoMark.Tick() end
    end)

    CreateText(p3, "skullRangeLabel", 11, SEC.exp[1], SEC.exp[2], SEC.exp[3], "TOPLEFT", 20, -312)
        :SetText("标记范围")
    sliders.skullRange = CreateSlider(p3, "skullRange", 110, -318, 370, 10, 60, 5,
        function(v)
            IL.DB.skullRange = math.floor(v)
            if IL.AutoMark then IL.AutoMark.Tick() end
        end, "%.0f 码")

    CreateText(p3, "skullStatus", 11, C.ok[1], C.ok[2], C.ok[3], "TOPLEFT", 20, -346)
    CreateText(p3, "skullTip", 10, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 20, -372):SetText(
        "手动标记后，自动标记暂停 8 秒。")

    ------------------------------------------------------------
    -- 页 4:升级荣耀记录
    ------------------------------------------------------------
    SafePage(4, "升级记录", BuildRecordsPage, contents[4])

    ------------------------------------------------------------
    -- 页 5:击杀统计(官方统计接口 + 本插件累计)
    ------------------------------------------------------------
    SafePage(5, "击杀统计", BuildStatsPage, contents[5])

    ------------------------------------------------------------
    -- 页 6:剥皮技能(1-300 对照表 / 当前技能 / 和刷怪路线联动)
    ------------------------------------------------------------
    SafePage(6, "专业", BuildSkinPage, contents[6])

    ------------------------------------------------------------
    -- 页 7:自动销毁(名单 / 开关 / 批量清理)
    ------------------------------------------------------------
    SafePage(7, "自动销毁", BuildDestroyPage, contents[7])

    ------------------------------------------------------------
    -- 页 8:寻怪采集(自动扫描 / 本图清单 / 分享给作者)
    ------------------------------------------------------------
    SafePage(8, "寻怪采集", BuildScanPage, contents[8])

    ------------------------------------------------------------
    -- 页 9:设置(显示开关 / 各窗口大小与字体 / 命令提示)
    ------------------------------------------------------------
    local p5 = contents[9]

    -- 数值输入框:回车即应用(允许小数,如 1.2)
    local function NumBox(key, w, x, y, apply)
        local eb = CreateInput(p5, key, w, false)
        eb:SetPoint("TOPLEFT", x, y)
        eb:SetScript("OnEnterPressed", function(self)
            self:ClearFocus()
            if apply then apply(self:GetText()) end
            UI.Refresh()
        end)
        return eb
    end

    Card(p5, 0, 0, CONTENT_W, 168, SEC.state, "窗口与地图")
    local function jumpSettings(toEnd)
        local scroll = pages[9].sf
        scroll:SetVerticalScroll(toEnd and scroll:GetVerticalScrollRange() or 0)
        IL.FadeIn(p5)
    end
    local jump = CreateButton(p5, "缩放与字号", 100, function() jumpSettings(true) end)
    jump:SetPoint("TOPRIGHT", -12, -3)
    jump:SetHeight(21)

    local function Switch(key, text, y, onChange)
        local toggle = ToggleSwitch(p5, text, CONTENT_W - 24, onChange)
        toggle:SetPoint("TOPLEFT", 12, y)
        inputs[key] = toggle
        return toggle
    end

    Switch("hudShow", "显示升级追踪框", -28, function(on)
        if on then IL.HUD.Show() else IL.HUD.Hide() end
    end)
    local killPosBtn = CreateButton(p5, "复位击杀提示", 100, function()
        if IL.KillAlert then IL.KillAlert.ResetPos() end
    end)
    killPosBtn:SetPoint("TOPRIGHT", p5, "TOPRIGHT", -96, -56)
    killPosBtn:SetFrameLevel(p5:GetFrameLevel() + 3)
    Switch("killAlert", "追踪框隐藏时显示击杀提示", -56, function(on)
        if IL.KillAlert then
            IL.DB.killAlert = on
            IL.KillAlert.Apply()
        end
    end)

    CreateText(p5, "killSecLabel", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 20, -90):SetText(
        "提示时长")
    inputs.killSecs = NumBox("killSecs", 46, 96, -84, function(v)
        local seconds = tonumber(v)
        if seconds and IL.KillAlert then IL.KillAlert.SetDisplaySecs(seconds) end
    end)
    layoutRefs.savedSeconds = DisplaySavedValue(inputs.killSecs)
    CreateText(p5, "killSecUnit", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 154, -90)
        :SetText("秒  ·  输入 1–30，回车保存，Esc 取消")

    Switch("targetShow", "显示目标窗，可点击标记目标", -112, function(on)
        if not IL.TargetFrame then return end
        if on then IL.TargetFrame.Show() else IL.TargetFrame.Hide() end
    end)
    local tgtPosBtn = CreateButton(p5, "复位目标窗", 100, function()
        if IL.TargetFrame then IL.TargetFrame.ResetPos() end
    end)
    tgtPosBtn:SetPoint("TOPRIGHT", p5, "TOPRIGHT", -96, -112)
    tgtPosBtn:SetFrameLevel(p5:GetFrameLevel() + 3)

    Switch("mapFocus", "打开地图时定位刷怪点（主城和副本除外）", -140, function(on)
        IL.DB.autoMapFocus = on
    end)

    local alerts = Card(p5, 0, -180, CONTENT_W, 112, SEC.state, "提醒")
    Switch("buffAlert", "城市祝福（40–59 级，每小时一次）", alerts.y - 26, function(on)
        if IL.BuffAlert and IL.BuffAlert.Toggle then
            IL.BuffAlert.Toggle(on)
        else
            IL.DB.buffAlert = on
        end
    end)
    Switch("dragonAlert", "屠龙者的咆哮（40–59 级，每轮最多三次）", alerts.y - 54, function(on)
        if IL.BuffAlert and IL.BuffAlert.DragonToggle then
            IL.BuffAlert.DragonToggle(on)
        else
            IL.DB.dragonAlert = on
        end
    end)
    Switch("restAlert", "帐篷可用（副本内、满级或已有加成时静音）", alerts.y - 82, function(on)
        if IL.RestAlert and IL.RestAlert.Toggle then
            IL.RestAlert.Toggle(on)
        else
            IL.DB.restAlert = on
        end
    end)


    local appearance = Card(p5, 0, -304, CONTENT_W, 175, SEC.exp, "配色与追踪框透明度")
    local ay = appearance.y
    layoutRefs.palettes = {}
    local schemes = {
        {"class_auto", "职业色"}, {"nv", "NVIDIA"}, {"ferrari", "Ferrari"}, {"lamborghini", "Lamborghini"},
        {"kraken", "Kraken"}, {"voltagent", "VoltAgent"}, {"pinterest", "Pinterest"}, {"tesla", "Tesla"},
    }
    for i, spec in ipairs(schemes) do
        local key = spec[1]
        local b = CreateButton(p5, spec[2], 133, function()
            if IL.DB.hudPalette == key then return end
            IL.DB.hudPalette = key
            IL.RefreshPalette()
            UI.Refresh()
            IL.FadeIn(layoutRefs.palettes[key])
        end)
        b:SetPoint("TOPLEFT", 12 + ((i - 1) % 4) * 142, ay - 29 - math.floor((i - 1) / 4) * 31)
        local swatch = b:CreateTexture(nil, "ARTWORK")
        swatch:SetPoint("LEFT", 6, 0)
        swatch:SetSize(6, 12)
        swatch:SetColorTexture(unpack(IL.Palettes[key].progress))
        b.swatch = swatch
        layoutRefs.palettes[key] = b
    end
    CreateText(p5, "opacityLabel", 12, C.title[1], C.title[2], C.title[3], "TOPLEFT", 12, ay - 103):SetText("追踪框不透明度")
    sliders.hudOpacity = CreateSlider(p5, "hudOpacity", 132, ay - 105, 300, 0.3, 1, 0.05,
        function(v)
            IL.DB.hudOpacity = v
            IL.HUD.ApplyAppearance()
        end, "%.0f%%")
    local resetStyle = CreateButton(p5, "恢复默认外观", 116, function()
        IL.DB.hudPalette, IL.DB.hudOpacity = "nv", 1
        IL.RefreshPalette()
        UI.Refresh()
    end)
    resetStyle:SetPoint("TOPLEFT", 12, ay - 137)
    CreateText(p5, "styleTip", 11, C.text[1], C.text[2], C.text[3], "TOPLEFT", 144, ay - 141):SetText("鼠标移入追踪框时恢复为不透明。")

    -- 目标窗口 / 导航箭头:拖动滑块,或在屏幕上拖右下角手柄
    -- 内容一律用 c.y - 偏移:以后调整卡片位置,里面的文字/滑块自动跟着走,
    -- 不会再出现"卡片下移了、内容留在原地压住标题"(v4.11.5 踩过)
    local cWin = Card(p5, 0, -491, CONTENT_W, 190, SEC.route, "目标窗与导航箭头")
    local wy = cWin.y

    CreateText(p5, "tgtSizeLabel", 12, SEC.route[1], SEC.route[2], SEC.route[3], "TOPLEFT", 12, wy - 26):SetText("目标窗缩放")
    sliders.targetScale = CreateSlider(p5, "targetScale", 132, wy - 32, 240, 0.4, 3.0, 0.05,
        function(v) if IL.TargetFrame then IL.TargetFrame.SetScale(v, true) end end)

    CreateText(p5, "tgtFontLabel", 12, SEC.route[1], SEC.route[2], SEC.route[3], "TOPLEFT", 12, wy - 56):SetText("目标窗字号")
    sliders.targetFontScale = CreateSlider(p5, "targetFontScale", 132, wy - 62, 240, 0.6, 2.5, 0.05,
        function(v) if IL.TargetFrame then IL.TargetFrame.SetFontScale(v, true) end end)

    CreateText(p5, "arrowSizeLabel", 12, SEC.route[1], SEC.route[2], SEC.route[3], "TOPLEFT", 12, wy - 86):SetText("箭头缩放")
    sliders.arrowScale = CreateSlider(p5, "arrowScale", 132, wy - 92, 240, 0.5, 2.5, 0.05,
        function(v) if IL.Nav then IL.Nav.SetArrowScale(v, true) end end)

    CreateText(p5, "arrowFontLabel", 12, SEC.route[1], SEC.route[2], SEC.route[3], "TOPLEFT", 12, wy - 116):SetText("箭头字号")
    sliders.arrowFontScale = CreateSlider(p5, "arrowFontScale", 132, wy - 122, 240, 0.6, 2.5, 0.05,
        function(v) if IL.Nav then IL.Nav.SetArrowFontScale(v, true) end end)

    local resetTgt = CreateButton(p5, "重置目标窗", 126, function()
        if IL.TargetFrame then
            IL.TargetFrame.SetScale(1.0); IL.TargetFrame.SetFontScale(1.0)
        end
        UI.Refresh()
    end)
    resetTgt:SetPoint("TOPLEFT", 12, wy - 150)
    local resetArrow = CreateButton(p5, "重置箭头", 110, function()
        if IL.Nav then IL.Nav.SetArrowScale(1.0); IL.Nav.SetArrowFontScale(1.0) end
        UI.Refresh()
    end)
    resetArrow:SetPoint("TOPLEFT", 146, wy - 150)

    -- 字号:后台面板与屏幕面板分开调,拉开就实时生效
    local cFont = Card(p5, 0, -693, CONTENT_W, 188, SEC.exp, "设置面板与追踪框")
    local fy = cFont.y

    CreateText(p5, "uiFontLabel", 12, SEC.exp[1], SEC.exp[2], SEC.exp[3], "TOPLEFT", 12, fy - 26):SetText(
        "面板缩放")
    sliders.uiFontScale = CreateSlider(p5, "uiFontScale", 132, fy - 32, 300, 0.9, 1.5, 0.05,
        function(v) if IL.UI and IL.UI.SetFontScale then IL.UI.SetFontScale(v) end end)

    CreateText(p5, "hudTextLabel", 12, SEC.exp[1], SEC.exp[2], SEC.exp[3], "TOPLEFT", 12, fy - 60):SetText(
        "追踪框字号")
    sliders.hudTextScale = CreateSlider(p5, "hudTextScale", 132, fy - 66, 300, 0.8, 1.6, 0.05,
        function(v) if IL.HUD and IL.HUD.SetTextScale then IL.HUD.SetTextScale(v, true) end end)

    CreateText(p5, "hudZoomLabel", 12, SEC.exp[1], SEC.exp[2], SEC.exp[3], "TOPLEFT", 12, fy - 94):SetText(
        "追踪框缩放")
    sliders.hudZoom = CreateSlider(p5, "hudZoom", 132, fy - 100, 300, 0.6, 2.0, 0.05,
        function(v) if IL.HUD and IL.HUD.SetFontScale then IL.HUD.SetFontScale(v, true) end end)

    CreateText(p5, "fontTip", 11, C.dim[1], C.dim[2], C.dim[3], "TOPLEFT", 12, fy - 130):SetText(
        "拖动时预览，松开后保留设置。")

    local resetFont = CreateButton(p5, "重置缩放与字号", 116, function()
        IL.DB.uiFontScale = 1
        if IL.ApplyUIScale then IL.ApplyUIScale() end
        if IL.HUD and IL.HUD.ResetLayout then IL.HUD.ResetLayout() end
        UI.Refresh()
    end)
    resetFont:SetPoint("TOPLEFT", 12, fy - 152)
    CreateButton(p5, "返回顶部", 100, function() jumpSettings(false) end):SetPoint("TOPRIGHT", -12, fy - 152)

    ------------------------------------------------------------
    -- 页 10:使用说明(上手步骤 / 卡片配色含义 / 效率建议 / 素材致谢)
    ------------------------------------------------------------
    SafePage(10, "使用说明", BuildHelpPage, contents[10])

    -- 默认显示第一页
    frame:Hide()
    UI.Relayout()
    UI.SelectTab(1)
end

-- ============================================================
-- 布局重排:面板尺寸固定,这里负责把长文本/滑块/行按钮的宽度对齐到卡片内,
-- 并让记录页按记录条数自动增高(外层滚动条负责滚动).
-- ============================================================
function UI.Relayout()
    if not frame or not (contents and contents[1]) then return end
    local pageW = CONTENT_W

    for i = 1, NTABS do
        local c = contents[i]
        if c then c:SetSize(pageW, PAGE_H[i] or 500) end
    end

    -- 分隔线(顶部 TAB 下那条)
    for i = 1, #separators do
        local sp = separators[i]
        local w = (sp.parent == frame) and CONTENT_W or (pageW - CARD_INSET * 2)
        sp.tex:SetWidth(math.max(80, w))
    end

    if calcBox then calcBox:SetWidth(pageW - 20) end
    local function W(key, w)
        local f = fs[key]
        if f then f:SetWidth(math.max(60, w)) end
    end
    W("xp", pageW - 44); W("rest", pageW - 44)
    W("result", pageW - 44); W("mobxp", pageW - 44)

    -- 卡片内会换行的长文本
    for _, k in ipairs({ "hint",
                         "xpTip",
                         "recSum1", "recSum2", "recSum3", "recShotLabel", "recAnnLabel",
                         "skinNow", "skinRange", "skinRoute", "skinNext", "skinRank",
                         "skinRankA", "skinRankB", "skinRankC", "skinRankD",
                         "skullStatus", "skullTip", "skullRangeLabel",
                         "statsTop", "statsMine1", "statsMine2", "statsMine3",
                         "statsMine4",
                         "junkChkLabel", "junkState", "junkWarn", "junkLast", "junkTip",
                         "junkHelp1", "junkHelp2", "mobPickHint",
                         "scanChkLabel", "scanState", "scanTip", "scanLast",
                         "scanMapName", "scanSum", "scanListTip", "scanShare1", "scanShare2",
                         "scanMapHeadA", "scanMapHeadB", "scanMapHeadC", "scanMapHeadD", "scanMapHeadE",
                         "navHint" }) do
        W(k, pageW - 24)
    end
    W("scanChkLabel", pageW - 60)
    if scanPageLabel then scanPageLabel:SetWidth(math.max(120, pageW - 240)) end
    W("junkChkLabel", pageW - 60)
    W("faction", pageW - 24)
    W("killSecUnit", pageW - 170)
    W("mobPickPage", pageW - 278)
    W("recShotLabel", pageW - 366)
    W("recAnnLabel", pageW - 366)
    -- 设置页字号卡:标签在左,滑块从 132 起,标签只需短宽度
    W("uiFontLabel", 116); W("hudTextLabel", 116); W("hudZoomLabel", 116)
    W("fontTip", pageW - 24)
    -- 说明页正文
    for _, k in ipairs({ "helpStep1", "helpStep2", "helpStep3", "helpStep4",
                         "helpAdv1", "helpAdv2", "helpAdv3", "helpAdv4", "helpAdv5",
                         "helpThx1", "helpThx2", "helpThx3", "helpThx4", "helpThx5" }) do
        W(k, pageW - 24)
    end
    -- 说明页配色说明行(名称占 58,说明接在后面)
    for i = 1, #helpRows do
        local row = helpRows[i]
        if row.desc then row.desc:SetWidth(math.max(120, pageW - 72 - 12)) end
    end

    -- 记录页每级一行
    for i = 1, #recRows do
        recRows[i]:SetWidth(math.max(160, pageW - 20))
    end

    -- 设置页滑块:宽度跟随内容宽度,数值文字跟着移动
    for _, s in pairs(sliders) do
        local w = math.max(90, pageW - s.sliderX - 62)
        s:SetWidth(w)
        if s.valText then
            s.valText:ClearAllPoints()
            s.valText:SetPoint("TOPLEFT", s.sliderX + w + 8, s.sliderY + 1)
        end
    end
end

-- 布局自检:返回越界的卡片/控件说明(正常永远是空表),/il uicheck 会打印
-- 只读访问器:给排版自检/诊断看内部表(不改变任何状态)
function UI.__cards() return cards end
function UI.__fontStrings() return fs end

function UI.LayoutCheck()
    local bad = {}
    for i, c in ipairs(cards) do
        local w = (c.bg and c.bg:GetWidth()) or c.w or 0
        if w > 0 and (c.x or 0) + w > CONTENT_W + 0.5 then
            bad[#bad + 1] = string.format("卡片%d 右边 %.0f > %.0f", i, (c.x or 0) + w, CONTENT_W)
        end
    end
    -- 卡片色带长度必须等于卡片高度:内容超出卡片时色带还是旧长度,
    -- 视觉上文字/控件露在彩色竖条外面 —— 这就是"卡色错位"的样子
    for i, c in ipairs(cards) do
        if c.bar and c.bar.GetHeight then
            local okb, bh = pcall(function() return c.bar:GetHeight() end)
            if okb and type(bh) == "number" and math.abs(bh - (c.h or 0)) > 0.5 then
                bad[#bad + 1] = string.format("卡片%d 色带高 %.0f 和卡片高 %.0f 不一致",
                    i, bh, c.h or 0)
            end
        end
    end
    -- 同一页的卡片不能互相压(v4.11.3:设置页加行后下移卡片,容易和下面的撞上)
    for i = 1, #cards do
        for j = i + 1, #cards do
            local a, b = cards[i], cards[j]
            if a.parent == b.parent then
                local ab, bb = a.y - (a.h or 0), b.y - (b.h or 0)
                if a.y > bb + 2 and b.y > ab + 2 then
                    bad[#bad + 1] = string.format(
                        "卡片%d(y=%.0f 高%.0f) 和 卡片%d(y=%.0f 高%.0f) 重叠",
                        i, a.y, a.h or 0, j, b.y, b.h or 0)
                end
            end
        end
    end
    -- 文字:顶部和**底部**都要在卡片内.
    --   v4.11.3:只查锚点 y 会漏掉"锚点在卡内、但字号放大后文字向下溢出卡片底部"
    --   (用户看到的"卡色错位"就是这种 —— 文字跑到彩色色带外面了)
    local checked = 0
    for k, f in pairs(fs) do
        local c = f.__card
        if c and f.GetPoint then
            local ok, _, _, _, px, py = pcall(function() return f:GetPoint() end)
            -- 隐藏的文字不参与越界检查(已经看不见了,不该算错位)
            local visible = true
            if f.IsShown then
                local oks, sv = pcall(function() return f:IsShown() end)
                if oks then visible = (sv ~= false) end
            end
            if ok and type(py) == "number" and visible then
                checked = checked + 1
                local h = 0
                if f.GetStringHeight then
                    local okh, hh = pcall(function() return f:GetStringHeight() end)
                    if okh and type(hh) == "number" then h = hh end
                end
                local top, bottom = c.y + 2, c.y - c.h - 2
                if py > top then
                    bad[#bad + 1] = string.format("文字 %s 顶部 y=%.0f 超出卡片顶 %.0f",
                        tostring(k), py, top)
                elseif py - h < bottom then
                    bad[#bad + 1] = string.format(
                        "文字 %s 底部 %.0f 超出卡片底 %.0f(文字高 %.0f, 卡片 y=%.0f 高%.0f)",
                        tostring(k), py - h, bottom, h, c.y, c.h)
                elseif py - h < bottom + TIGHT_MARGIN then
                    -- 挤但不越界:字号再放大一点就会跑到彩色色带外面
                    bad[#bad + 1] = string.format(
                        "文字 %s 底部离卡片底只剩 %.0fpx(要高 %.0f, 卡片 y=%.0f 高%.0f)",
                        tostring(k), (py - h) - bottom, TIGHT_MARGIN, c.y, c.h)
                end
            end
        end
    end
    local levelLeft = CONTENT_W - MOB_R_LV - MOB_LV_W
    if 20 + MOB_NAME_W > levelLeft - 4 then
        bad[#bad + 1] = "可打怪物的名称与等级列重叠"
    end

    for i = 1, #layoutRefs.btns do
        local b = layoutRefs.btns[i]
        if b and b.__page and b.GetPoint then
            local ph = 0
            for k = 1, NTABS do
                if contents[k] == b.__page then ph = PAGE_H[k] or 0; break end
            end
            if ph > 0 then
                local ok, _, _, _, _, by = pcall(function() return b:GetPoint() end)
                if ok and type(by) == "number" and by < -(ph + 1) then
                    bad[#bad + 1] = string.format("按钮%d (y=%.0f) 超出页面高度 %.0f",
                        i, by, ph)
                end
            end
        end
    end

    -- 卡片标题不能被同卡片的内容压住
    --   v4.11.5:卡片整体下移时只改了 Card 的 y,里面的文字/滑块留在原地,
    --   结果标题被滑块横条盖住(用户截图一眼就看出来了)
    for i, c in ipairs(cards) do
        local t = c.title
        if t and t.GetPoint then
            local okt, _, _, _, _, ty = pcall(function() return t:GetPoint() end)
            local okh, th = pcall(function() return t:GetStringHeight() end)
            if okt and type(ty) == "number" then
                local tBottom = ty - (okh and th or 0)
                for k, f in pairs(fs) do
                    if f ~= t and f.__card == c then
                        local oky, _, _, _, _, fy = pcall(function() return f:GetPoint() end)
                        if oky and type(fy) == "number" and fy > tBottom - 1 then
                            bad[#bad + 1] = string.format(
                                "卡片%d 标题被文字 %s 压住(文字顶 %.0f > 标题底 %.0f)",
                                i, tostring(k), fy, tBottom)
                            break
                        end
                    end
                end
                for key, sl in pairs(sliders) do
                    if sl.__card == c and sl.GetPoint then
                        local oks, _, _, _, _, sy = pcall(function() return sl:GetPoint() end)
                        -- sy < 0 才算读到真实位置:某些环境下 Slider:GetPoint 返回 0
                        if oks and type(sy) == "number" and sy < 0 and sy > tBottom - 1 then
                            bad[#bad + 1] = string.format(
                                "卡片%d 标题被滑块 %s 压住(滑块顶 %.0f > 标题底 %.0f)",
                                i, tostring(key), sy, tBottom)
                            break
                        end
                    end
                end
            end
        end
    end

    -- TAB 按钮:总宽不能超内容宽度,每个按钮的文字不能比按钮还宽
    local tabGap, tabW = TAB_GAP, 0
    if tabBtns[1] and tabBtns[1].GetWidth then
        local okw, w0 = pcall(function() return tabBtns[1]:GetWidth() end)
        if okw and type(w0) == "number" then tabW = w0 end
    end
    -- 只在读到"像个按钮宽"的数值时才查:某些环境下 GetWidth 返回的是父框宽度
    if tabW > 0 and tabW <= math.floor(CONTENT_W / NTABS) + 12 then
        local total = tabW * NTABS + tabGap * (NTABS - 1)
        if total > CONTENT_W + 0.5 then
            bad[#bad + 1] = string.format("TAB 总宽 %d > 内容宽 %d", total, CONTENT_W)
        end
        for i = 1, NTABS do
            local b = tabBtns[i]
            local lbl = (b and b.GetText and b:GetText()) or TAB_LABELS[i] or ""
            local fsObj = (b and b.GetFontString and b:GetFontString()) or nil
            if fsObj and fsObj.GetStringWidth then
                local oks, sw = pcall(function() return fsObj:GetStringWidth() end)
                if oks and type(sw) == "number" and sw > tabW - 8 then
                    bad[#bad + 1] = string.format("TAB%d「%s」文字宽 %.0f 超过按钮内宽 %d",
                        i, tostring(lbl), sw, tabW - 8)
                end
            end
        end
    end

    return bad, #cards, CONTENT_W, checked
end

-- 切换 TAB 页:只显示当前页,并高亮当前按钮
function UI.SelectTab(idx)    if idx < 1 or idx > NTABS then return end
    if routeMenu then routeMenu:Hide() end
    local changed = currentTab ~= idx
    currentTab = idx
    for k = 1, NTABS do
        if pages[k] then
            if k == idx then pages[k]:Show() else pages[k]:Hide() end
        end
        if tabBtns[k] then
            local b = tabBtns[k]
            b:SetSelected(k == idx)
        end
    end
    if layoutRefs.alignTab then layoutRefs.alignTab(idx, changed and UI.IsShown()) end
    if frame and frame:IsShown() then
        UI.Refresh()
        if changed and pages[idx] then IL.FadeIn(pages[idx]) end
    end
end

function UI.GetTab()
    return currentTab
end

function UI.IsShown()
    return frame and frame:IsShown() or false
end

-- 分辨率自适应:整体缩放主面板
-- 面板"字号"系数:改完立刻按新比例重排(滑块/命令都走这里)
function UI.SetFontScale(v)
    v = tonumber(v)
    if not v then return end
    if v < 0.85 then v = 0.85 end
    if v > 1.6 then v = 1.6 end
    IL.DB.uiFontScale = v
    if IL.ApplyUIScale then IL.ApplyUIScale() end
end

function UI.ApplyScale(s)
    if not frame then return end
    frame:SetScale(FinalScale(s))
    UI.Relayout()
end

function UI.Toggle()
    if IL.instancePaused then return end
    if not frame then
        local ok, err = pcall(BuildFrame)
        if not ok then
            print("|cffd15e58[纯打怪升级] 面板构建失败|r: " .. tostring(err))
            -- 半成品必须清掉:CreateFrame 默认是显示状态,留着就是一个"看得见关不掉"的幽灵框
            if frame then
                pcall(function() frame:Hide() end)
                pcall(function() frame:SetParent(nil) end)
            end
            frame = nil
            -- 半成品子控件也别留着:SelectTab / RefreshRecords 之类没有 frame 守卫,
            -- 会继续往已经隐藏的幽灵页上写字
            for i = #pages, 1, -1 do pages[i] = nil end
            for i = #contents, 1, -1 do contents[i] = nil end
            return
        end
    end
    if frame:IsShown() then
        frame:Hide()
    else
        frame:Show(); UI.Refresh()
    end
end

function UI.Show()
    if IL.instancePaused then return end
    if not frame then
        local ok, err = pcall(BuildFrame)
        if not ok then
            print("|cffd15e58[纯打怪升级] 面板构建失败|r: " .. tostring(err))
            if frame then
                pcall(function() frame:Hide() end)
                pcall(function() frame:SetParent(nil) end)
            end
            frame = nil
            for i = #pages, 1, -1 do pages[i] = nil end
            for i = #contents, 1, -1 do contents[i] = nil end
            return
        end
    end
    frame:Show()
    UI.Refresh()
end

function UI.CurrentSeg()
    local state = IL.Core.GetPlayerState()
    if not state then return nil end
    return IL.Core.GetActiveRoute(state.level, IL.DB.faction, IL.DB)
end

function UI.NoRoute(message)
    message = message or "当前路线不可用"
    if IL.Core.IsHardcore() then
        local level = IL.PlayerLevel and IL.PlayerLevel()
        message = level and level < 6 and "一命安全线从 6 级开始提供安全怪点" or "一命安全线暂无安全怪点"
    end
    print("[纯打怪升级] " .. message)
end

-- 选路线/换段后把大地图对齐:焦点(图钉)+ 下次按 M 要跳的图
--   以前只改 routeKey 不设焦点:大地图还停在上一条路线,按 M 也不跳,玩家以为"没生效"
function UI.FocusRoute(seg)
    if not seg then return end
    local faction = IL.DB and IL.DB.faction
    if IL.Nav and IL.Nav.SetFocusStep then
        -- 跟着自动导航的当前步;写死 1 会和自动导航/手动选步打架(箭头在3、地图固定在1)
        local step = 1
        if IL.Nav.GetAutoStep then
            local s = IL.Nav.GetAutoStep()
            if type(s) == "number" and s > 0 and (type(seg.steps) ~= "table" or s <= #seg.steps) then
                step = s
            end
        end
        pcall(IL.Nav.SetFocusStep, seg, step, faction)
    end
    local focus = IL.Nav and IL.Nav.GetFocus and IL.Nav.GetFocus()
    local mapID = tonumber(focus and focus.seg == seg and focus.mapID or seg.mapID)
    if not mapID and IL.Nav and IL.Nav.ResolveMapID then
        mapID = IL.Nav.ResolveMapID(seg.mapName or seg.map)
    end
    local shown = _G.WorldMapFrame and _G.WorldMapFrame.IsShown and _G.WorldMapFrame:IsShown()
    if mapID and not shown and IL.WorldMap and IL.WorldMap.RequestMap then
        pcall(IL.WorldMap.RequestMap, mapID)      -- 地图没开:下次按 M 直接切这张图
    end
    if IL.WorldMap and IL.WorldMap.RefreshPinsNow then
        pcall(IL.WorldMap.RefreshPinsNow)         -- 地图已经开着:立刻重画
    end
end

-- 刷新"本段可打怪":列出等级范围内所有怪种,当前选中的高亮
-- 可打怪列表总页数
local function MobPageCount()
    local seg = UI.CurrentSeg()
    local mobs = seg and IL.Core.GetSegMobs(seg) or {}
    return math.max(1, math.ceil(#mobs / MOB_PAGE_ROWS))
end

-- 翻页:首尾自动循环(末页下一页 -> 第一页,第一页上一页 -> 末页)
function UI.MobPageStep(delta)
    local pages = MobPageCount()
    mobPage = (mobPage or 1) + (tonumber(delta) or 1)
    if mobPage > pages then mobPage = 1 end
    if mobPage < 1 then mobPage = pages end
    UI.RefreshMobPick()
    return mobPage
end

-- 分页状态(测试/命令用)
function UI.GetMobPage() return mobPage end
function UI.SetMobPage(p)
    mobPage = tonumber(p) or 1
    UI.RefreshMobPick()
end

function UI.RefreshMobPick()
    if UI.UpdateCampGuide then UI.UpdateCampGuide() end
    if not contents[2] or not IL.Core.GetSegMobs then return end
    local seg = UI.CurrentSeg()
    local mobs = seg and IL.Core.GetSegMobs(seg) or {}
    local cur = (seg and IL.Core.GetMobName and IL.Core.GetMobName(seg)) or ""
    local target = IL.Efficiency and IL.Efficiency.Get(seg)
    local segKey = seg and IL.Core.MobPickKey(seg)
    local db = IL.DB
    local locked = segKey and db.mobPick and db.mobPick[segKey]
    local lockedID = locked == cur and db.mobPickID and db.mobPickID[segKey]
    local lockedMap = lockedID and db.mobPickMap and db.mobPickMap[segKey]
    local total = #mobs
    local pages = math.max(1, math.ceil(total / MOB_PAGE_ROWS))
    mobPages = pages
    if mobPage > pages then mobPage = pages end
    if mobPage < 1 then mobPage = 1 end
    local first = (mobPage - 1) * MOB_PAGE_ROWS + 1

    local function isActive(name)
        if not cur or cur == "" then return false end
        for part in string.gmatch(cur, "[^/]+") do
            part = string.gsub(part, "^%s+", "")
            part = string.gsub(part, "%s+$", "")
            if part == name then return true end
        end
        return false
    end

    for i = 1, MOB_PAGE_ROWS do
        local row = mobPickRows[i]
        local m = mobs[first + i - 1]
        if row and m then
            local active
            if target then
                active = m.npcID == target.npcID and (not target.mapID or m.mapID == target.mapID)
            elseif lockedID then
                active = m.npcID == lockedID and (not lockedMap or m.mapID == lockedMap)
            else
                active = isActive(m.name)
            end
            local label = IL.MobDisplayName(m.name, m.clientName)
            row.level:SetText(IL.MobLevelText(m.lo, m.hi))
            PanelColor(row.level, C.text[1], C.text[2], C.text[3])
            -- 名字限宽截断:再长的怪名也不会压到右边的类型/点数
            if IL.Truncate then
                IL.Truncate(row.text, label, MOB_NAME_W)
            else
                row.text:SetText(label)
            end
            row.mark(m.lvColorName or "gray", active)
            row.kind:SetText(m.kindLabel or "")
            PanelColor(row.kind, C.dim[1], C.dim[2], C.dim[3])
            if m.canSkin then
                row.tag:SetText("可剥")
                PanelColor(row.tag, SEC.skin[1], SEC.skin[2], SEC.skin[3])
            else
                row.tag:SetText("-")
                PanelColor(row.tag, C.dim[1] * 0.7, C.dim[2] * 0.7, C.dim[3] * 0.7)
            end
            -- NPC ID:数据库/扫描都没有就显示 -
            if row.id then
                if m.npcID and m.npcID > 0 then
                    row.id:SetText(tostring(m.npcID))
                    PanelColor(row.id, C.dim[1], C.dim[2], C.dim[3])
                else
                    row.id:SetText("-")
                    PanelColor(row.id, C.dim[1] * 0.7, C.dim[2] * 0.7, C.dim[3] * 0.7)
                end
            end
            row.hp:SetText(IL.Scan.HealthText(m, m.mapID or seg.mapID))
            -- 坐标:优先用扫描到的精确点;没有就 -
            local point = active and target or m
            local px, py = tonumber(point.x), tonumber(point.y)
            if row.pos then
                if px and py and px > 0 and py > 0 then
                    row.pos:SetText(string.format("%.1f,%.1f", px, py))
                    PanelColor(row.pos, C.dim[1], C.dim[2], C.dim[3])
                else
                    row.pos:SetText("-")
                    PanelColor(row.pos, C.dim[1] * 0.7, C.dim[2] * 0.7, C.dim[3] * 0.7)
                end
            end
            UI.SetPointButton(row.cnt, m, point.mapID or m.mapID or seg.mapID, px, py)
            row.btn:Show(); row.text:Show(); row.level:Show(); row.kind:Show()
            row.tag:Show(); row.cnt:Show(); row.hp:Show()
            if row.id then row.id:Show() end
            if row.pos then row.pos:Show() end
            -- 点击回调建行时就绑好了,这里只更新这一行代表哪只怪
            row.mob = m
            row.active = active
        elseif row then
            row.mob, row.active = nil, false
            row.btn:Hide(); row.text:Hide(); row.level:Hide(); row.kind:Hide()
            row.tag:Hide(); UI.SetPointButton(row.cnt); row.hp:Hide()
            if row.id then row.id:Hide() end
            if row.pos then row.pos:Hide() end
            row.mark(nil)
        end
    end

    -- 翻页 / 范围
    local scope = IL.Core.GetMobScope and IL.Core.GetMobScope() or "map"
    if mobPageLabel then
        if total == 0 then
            mobPageLabel:SetText(IL.Core.RequiredLevelGap() > 0 and "没有符合等级差的怪物" or "暂无匹配怪物，试试其他路段")
        else
            mobPageLabel:SetText(string.format("%s · 第 %d/%d 页 · 共 %d 种",
                (scope == "map") and "整图" or "本段", mobPage, pages, total))
        end
    end
    if mobScopeBtn then
        mobScopeBtn:SetText(scope == "map" and "只看本段" or "查看整图")
    end
    if mobPrevBtn and mobNextBtn then
        mobPrevBtn:SetText(pages > 1 and mobPage == 1 and "末页" or "上一页")
        mobNextBtn:SetText(pages > 1 and mobPage == pages and "首页" or "下一页")
        mobPrevBtn:SetEnabled(pages > 1)
        mobNextBtn:SetEnabled(pages > 1)
        mobPrevBtn:SetAlpha(pages > 1 and 1 or 0.45)
        mobNextBtn:SetAlpha(pages > 1 and 1 or 0.45)
    end
end

-- 当前等级的最优路线排行:按"真实怪物等级离玩家等级多近"排序
-- 怪级来源:游戏内实测(/il moblv 可看)> 路线表区间;评分越小越合适.
function UI.PrintBest()
    local state = IL.Core.GetPlayerState()
    if not state then print("[纯打怪升级] 读取角色等级失败") return end
    local faction = (IL.DB and IL.DB.faction) or "Horde"
    local _, _, _, _, rank = IL.Core.PickBestRoute(state.level, faction, IL.DB)
    rank = rank or {}
    local raceName = IL.Core.GetRaceInfo and select(1, IL.Core.GetRaceInfo()) or "?"
    print(string.format("[纯打怪升级] %d 级最优路线(按真实怪级贴合度,%s / %s):",
        state.level, faction == "Horde" and "部落" or "联盟", raceName or "?"))
    if #rank == 0 then print("  没有可用路线数据.") return end
    for i = 1, math.min(5, #rank) do
        local r = rank[i]
        local seg = r.seg
        local lo, hi, _, measured = IL.Core.SegMobRange(seg)
        local band = "?"
        if lo and hi then band = (lo == hi) and tostring(lo) or string.format("%d-%d", lo, hi) end
        local tag = (i == 1) and "主推荐" or "备选"
        print(string.format("  %d) [%s] %s  %d-%d级  %s  怪%s级%s  评分%.2f",
            i, tag, r.lineName or r.lineKey or "?", seg.minL, seg.maxL, seg.map,
            band, measured and "(实测)" or "(数据库)", r.score))
    end
    print("  选定: /il routesel " .. (rank[1].lineKey .. ":" .. rank[1].index) ..
        "    回到自动: /il routeauto")
end

-- ============================================================
-- 路线选择窗口：上层选线路，下层列出该线路的等级段。
-- ============================================================
local routePicker, routeListFrame
local routeBtns = {}
local pickerLineKey
local filterNear = true
local ROUTE_BTN_H, ROUTE_BTN_W = 28, 538

local function PickerLabel(parent, x, y, width, size, role, text)
    local label = parent:CreateFontString(nil, "OVERLAY")
    IL.SetFont(label, size)
    if role then IL.ThemeText(label, role) end
    label:SetPoint("TOPLEFT", x, y)
    label:SetWidth(width)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    label:SetText(text or "")
    return label
end

local function PickerButton(parent, text, x, y, width, click)
    local b = IL.ActionButton(parent, text)
    b:SetSize(width, 28)
    b:SetPoint("TOPLEFT", x, y)
    b:SetScript("OnClick", click)
    return b
end

local function RouteBand(seg)
    return seg.minL == seg.maxL and tostring(seg.minL) or string.format("%d–%d", seg.minL, seg.maxL)
end

local function BrowsedPlanOptions(def)
    return { startLine = def.key, faction = IL.DB.faction, routeMode = "optimal", hardcore = def.hardcore == true }
end

local function WriteBrowsedLine()
    local def = IL.Core.GetLineDef(pickerLineKey)
    if def then IL.Core.PrintPlan(IL.DB.faction, BrowsedPlanOptions(def)) end
end

local function ApplyBrowsedLine()
    ApplyLine(pickerLineKey)
end

local function RefreshLineList()
    routePicker.listScroll:SetVerticalScroll(0)
    UI.RefreshRoutePicker()
    IL.FadeIn(routeListFrame)
end

local function EnsureRoutePicker()
    if routePicker then return end
    routePicker = CreateFrame("Frame", "IL_RoutePicker", UIParent)
    RouteEscapeTarget("IL_RoutePicker")
    routePicker:SetSize(600, 456)
    routePicker:SetPoint("CENTER")
    routePicker:SetMovable(true)
    routePicker:EnableMouse(true)
    routePicker:SetFrameStrata("FULLSCREEN_DIALOG")
    routePicker:SetScript("OnShow", function()
        if not frame or not frame:IsShown() then return end
        if not layoutRefs.shade then
            local shade = CreateFrame("Button", nil, frame)
            shade:SetAllPoints(frame)
            shade:SetFrameLevel(frame:GetFrameLevel() + 60)
            local bg = shade:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints()
            bg:SetColorTexture(0, 0, 0, 0.64)
            shade:SetScript("OnClick", function() routePicker:Hide() end)
            layoutRefs.shade = shade
        end
        layoutRefs.shade:Show()
    end)
    routePicker:SetScript("OnHide", function()
        if routeMenu and routeMenu.owner == routePicker.lineSelect then routeMenu:Hide() end
        if layoutRefs.shade then layoutRefs.shade:Hide() end
    end)
    IL.BindWindowPosition(routePicker, "routePickerPos")

    local bg = routePicker:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(routePicker)
    IL.ThemeSurface(bg, "header")
    local bd = routePicker:CreateTexture(nil, "BORDER")
    bd:SetPoint("TOPLEFT")
    bd:SetPoint("TOPRIGHT")
    bd:SetHeight(2)
    IL.ThemeSurface(bd, "progress")

    local close = IL.CloseButton(routePicker)
    close:SetPoint("TOPRIGHT", -8, -8)
    close:SetScript("OnClick", function() routePicker:Hide() end)
    PickerLabel(routePicker, 20, -14, 400, 18, "ink", "路线库")

    local statusBG = routePicker:CreateTexture(nil, "BACKGROUND", nil, 1)
    statusBG:SetPoint("TOPLEFT", 20, -46)
    statusBG:SetSize(560, 30)
    IL.ThemeSurface(statusBG, "control")
    routePicker.activeLabel = PickerLabel(routePicker, 30, -54, 462, 12, "ink")
    routePicker.levelLabel = PickerLabel(routePicker, 500, -54, 66, 12, "ink")
    routePicker.levelLabel:SetJustifyH("RIGHT")

    routePicker.lineSelect = RouteSelect(routePicker, "IL_PickerLineSelect", "正在浏览", 20, -90, 363, function(owner)
        OpenChoices(owner, LineChoices(), pickerLineKey, function(key)
            if key ~= pickerLineKey then
                pickerLineKey = key
                RefreshLineList()
            end
        end)
    end)
    local scroll = IL.ScrollFrame(routePicker, "$parentScroll")
    scroll:SetPoint("TOPLEFT", 20, -159)
    scroll:SetPoint("BOTTOMRIGHT", -42, 76)
    routeListFrame = CreateFrame("Frame", nil, scroll)
    routeListFrame:SetSize(ROUTE_BTN_W, ROUTE_BTN_H)
    scroll:SetScrollChild(routeListFrame)
    routePicker.listScroll = scroll

    local near = PickerButton(routePicker, "等级附近", 397, -92, 87, function()
        if not filterNear then filterNear = true; RefreshLineList() end
    end)
    local all = PickerButton(routePicker, "全部路段", 490, -92, 90, function()
        if filterNear then filterNear = false; RefreshLineList() end
    end)
    routePicker.nearBtn, routePicker.allBtn = near, all
    PickerLabel(routePicker, 30, -137, 68, 11, "muted", "适合等级")
    PickerLabel(routePicker, 105, -137, 94, 11, "muted", "地图")
    PickerLabel(routePicker, 216, -137, 232, 11, "muted", "目标怪物")
    PickerLabel(routePicker, 475, -137, 72, 11, "muted", "状态")
    routePicker.emptyLabel = PickerLabel(routeListFrame, 10, -8, 500, 12, "ink")

    near.outlineSelection, all.outlineSelection = true, true
    routePicker.hint = PickerLabel(routePicker, 20, -389, 560, 12, "muted")
    routePicker.printBtn = PickerButton(routePicker, "在聊天框查看完整路线", 20, -415, 162, WriteBrowsedLine)
    routePicker.autoBtn = PickerButton(routePicker, "恢复自动升级", 190, -415, 130, function() UI.SetRouteAuto() end)
    routePicker.setLineBtn = PickerButton(routePicker, "", 407, -415, 173, ApplyBrowsedLine)
    if IL.GetUIScale then routePicker:SetScale(FinalScale(IL.GetUIScale())) end
    routePicker:Hide()
end

function UI.ApplyRoutePickerScale(s)
    if routePicker then routePicker:SetScale(FinalScale(s)) end
end

local function AddRouteRow(index)
    local b = IL.ActionButton(routeListFrame, "")
    b:SetSize(ROUTE_BTN_W, ROUTE_BTN_H)
    b:SetPoint("TOPLEFT", 0, -(index - 1) * (ROUTE_BTN_H + 4))
    b.level = PickerLabel(b, 10, -6, 70, 12)
    b.map = PickerLabel(b, 85, -6, 102, 12)
    b.target = PickerLabel(b, 196, -6, 248, 12)
    b.status = PickerLabel(b, 455, -6, 78, 11)
    b:SetScript("OnEnter", function(self)
        if not IL.TipOK() or not self.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.tip, 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    b:HookScript("OnLeave", function() if IL.TipOK() then GameTooltip:Hide() end end)
    function b:PaintLabels(palette)
        local ink = self.ilSelected and palette.on or palette.ink
        self.level:SetTextColor(unpack(ink))
        self.map:SetTextColor(unpack(ink))
        self.target:SetTextColor(unpack(ink))
        self.status:SetTextColor(unpack(ink))
    end
    IL.OnPalette(b.level, function(palette) b:PaintLabels(palette) end)
    return b
end

function UI.RefreshRoutePicker()
    EnsureRoutePicker()
    local db = IL.DB
    local state = IL.Core.GetPlayerState()
    local level = (state and state.level) or (IL.PlayerLevel and IL.PlayerLevel()) or 1
    local active = UI.CurrentSeg()
    local automatic = db.routeMode == "optimal" and not db.forceMap and not db.routeKey
    local activeMode = IL.Core.RouteModeName(db)
    if not active then
        routePicker.activeLabel:SetText("当前生效 · " .. activeMode
            .. (IL.Core.IsHardcore(db) and (level < 6 and " · 6 级解锁路段" or " · 暂无安全路段") or " · 暂无路段"))
    else
        IL.Truncate(routePicker.activeLabel, "当前生效 · " .. activeMode .. " · " .. (active.map or "未知地图"), 462)
    end
    routePicker.levelLabel:SetText(string.format("%d 级", level))
    local standard = automatic and not IL.Core.IsHardcore(db) and not IL.Core.IsSpecialLine(db.startLine)
    routePicker.autoBtn:SetEnabled(not standard)
    routePicker.autoBtn:SetAlpha(standard and 0.55 or 1)

    local def = IL.Core.GetLineDef(pickerLineKey)
    if not def or (def.faction ~= "All" and def.faction ~= db.faction) then
        local _, key = IL.Core.BuildOptimalPlan(db.faction, db)
        pickerLineKey = key
        def = IL.Core.GetLineDef(key)
    end

    routePicker.lineSelect:SetValue(def and def.name or "暂无线可选", not def)
    routePicker.nearBtn:SetSelected(filterNear)
    routePicker.allBtn:SetSelected(not filterNear)
    local lineApplied = automatic and def and ((def.hardcore and IL.Core.IsHardcore(db))
        or (not def.hardcore and not db.hardcore and db.startLine == def.key))
    local applyText = def and (def.hardcore and "启用一命安全线" or def.gold and "启用打钱路线"
        or def.mining and "启用采矿打怪线"
        or def.key == "Shared" and "启用通用主线" or "设为自动起手线") or "无线可用"
    routePicker.setLineBtn:SetText(lineApplied and "此线路已启用" or applyText)
    routePicker.setLineBtn:SetEnabled(not not (def and not lineApplied))
    routePicker.setLineBtn:SetSelected(not not (def and not lineApplied))
    routePicker.setLineBtn:SetAlpha(lineApplied and 0.76 or 1)
    routePicker.printBtn:SetEnabled(def ~= nil)
    routePicker.hint:SetText(def and def.hardcore and "一命安全线从 6 级开始，等级差至少为 4 级，无法手动固定。"
        or def and def.mining and (def.startHint .. "。点击路段可固定，路标指向矿区，矿脉需沿途寻找。")
        or "点击路段立即固定。启用整条路线后，将随等级自动换段。")

    local used = 0
    local plan = def and IL.Core.BuildOptimalPlan(db.faction, BrowsedPlanOptions(def)) or {}
    for _, seg in ipairs(plan) do
        local near = seg.maxL >= level - 4 and seg.minL <= level + 8
        if near or not filterNear then
            used = used + 1
            local b = routeBtns[used] or AddRouteRow(used)
            routeBtns[used] = b
            local current = active == seg
            local hardcore = def and def.hardcore
            local inRange = level >= seg.minL and level <= seg.maxL
            local status
            if current then status = "当前路段"
            elseif hardcore then status = "自动选段"
            elseif inRange then status = "等级匹配"
            else status = "点击固定" end
            b.level:SetText(RouteBand(seg))
            IL.Truncate(b.map, seg.map or "未知地图", 102)
            local target = seg.mining and (seg.spots .. " · " .. seg.mob) or seg.mob
            IL.Truncate(b.target, target or "未知目标", 248)
            b.status:SetText(status)
            b.tip = string.format("%s  ·  %s级\n%s\n%s", seg.map or "未知地图", RouteBand(seg), seg.mob or "未知目标",
                hardcore and "按角色等级和已知怪物等级自动安排" or seg.mining and seg.note or "点击固定此路段")
            b:SetSelected(current)
            b:PaintLabels(IL.Palette())
            local key = IL.Core.GetSegKey(seg)
            if hardcore then
                b:SetScript("OnClick", nil)
            else
                b:SetScript("OnClick", function() UI.SetRouteKey(key) end)
            end
            b:Show()
        end
    end
    for i = used + 1, #routeBtns do routeBtns[i]:Hide() end
    routePicker.emptyLabel:SetText(used == 0 and (filterNear
        and "当前等级附近没有路段。选择「全部路段」继续浏览。"
        or "这条线路暂无可浏览的路段。") or "")
    routeListFrame:SetHeight(math.max(1, used) * (ROUTE_BTN_H + 4))
end

local function SelectActiveLine()
    local db = IL.DB
    pickerLineKey = CurrentLine(db)
    if routePicker then routePicker.listScroll:SetVerticalScroll(0) end
end

function UI.ShowRoutePicker()
    if IL.instancePaused then return end
    if routeMenu then routeMenu:Hide() end
    EnsureRoutePicker()
    SelectActiveLine()
    UI.RefreshRoutePicker()
    routePicker:Show()
    IL.FadeIn(routePicker)
end

-- 仅在主动选路线时恢复该段推荐，刷新、翻页和扫描不能覆盖手选怪。
function UI.ApplyRoute(seg, startingNav, keepMobPick)
    if routeMenu then routeMenu:Hide() end
    mobPage = 1
    if IL.Nav and IL.Nav.ClearHold then IL.Nav.ClearHold() end
    if seg and not keepMobPick then IL.Core.SetMobPick(seg, nil) end
    if not startingNav and IL.Nav and IL.Nav.FollowActive then
        IL.Nav.FollowActive(seg, IL.DB.faction)
    end
    if seg then
        UI.FocusRoute(seg)
    elseif IL.WorldMap then
        if IL.WorldMap.RequestMap then IL.WorldMap.RequestMap(nil) end
        if IL.WorldMap.RefreshPinsNow then IL.WorldMap.RefreshPinsNow() end
    end
    RefreshRouteViews()
end

function UI.ApplyCurrentRoute(keepMobPick)
    SelectActiveLine()
    if keepMobPick and IL.Efficiency then IL.Efficiency.Refresh(IL.PlayerLevel(), "route") end
    local seg = UI.CurrentSeg()
    UI.ApplyRoute(seg, false, keepMobPick)
    return seg
end

function UI.SetRouteAuto()
    IL.Core.UseOptimalRoute()
    UI.ApplyCurrentRoute(true)
end

function UI.SetSpecialRoute(mode, key)
    IL.Core.SyncIdentity()
    local ok
    if mode == "hardcore" then
        ok = IL.Core.SetHardcore(true)
    elseif mode == "gold" then
        ok = IL.Core.SetGoldLine()
    elseif mode == "mining" then
        ok = IL.Core.SetSpecialLine(key or "Mining")
    end
    if not ok then UI.NoRoute(); return false end
    local seg = UI.ApplyCurrentRoute(true)
    if not seg then UI.NoRoute() end
    return true
end

function UI.SetRouteKey(key)
    local seg = IL.Core.GetRouteByKey(key)
    if not seg then print("[纯打怪升级] 无效的路线编号:" .. tostring(key)) return false end
    local line = IL.Core.GetLineDef(key:match("^([^:]+):"))
    if line and line.hardcore then
        if IL.DB.faction ~= line.faction then
            print("[纯打怪升级] 一命安全线只使用本阵营路线")
            return false
        end
        return UI.SetSpecialRoute("hardcore")
    end
    if line and IL.Core.IsSpecialLine(line.key) then
        if not IL.Core.SetSpecialLine(line.key) then return false end
    elseif IL.Core.IsHardcore() or IL.Core.IsSpecialLine(IL.DB.startLine) then
        IL.Core.UseOptimalRoute()
    end
    IL.DB.routeMode = "manual"; IL.DB.routeKey = key; IL.DB.forceMap = nil
    pickerLineKey = line and line.key
    UI.ApplyRoute(seg, false, true)
    print(string.format("[纯打怪升级] 已选路线:%d-%d 级 %s(%s)",
        seg.minL, seg.maxL, seg.map, seg.mob))
    return true
end

-- 调试/自动化入口:只读访问构建后的输入控件,业务代码不依赖.
UI._inputs = inputs

function UI.Refresh()
    if IL.instancePaused then return end
    if routePicker and routePicker:IsShown() then UI.RefreshRoutePicker() end
    if not frame then return end
    local state = IL.Core.GetPlayerState()
    if not state then
        fs.identity:SetText("等待读取角色")
        layoutRefs.navToggle:Disable()
        return
    end

    -- 阵营 / 种族 / 起手线 全部按角色自动同步,不需要玩家手选
    if IL.Core.SyncIdentity then IL.Core.SyncIdentity() end

    local db = IL.DB
    local seg, _, _, _, segRisk = IL.Core.GetActiveRoute(state.level, db.faction, db)
    local sources = {learn="自动学习 · 根据最近击杀更新", manual="手动输入 · 使用设定的每只经验", estimate="公式估算 · 根据角色与怪物等级计算"}
    fs.modeState:SetText(sources[db.mode] or sources.learn)
    modeButtons.learn:SetSelected(db.mode == "learn")
    modeButtons.manual:SetSelected(db.mode == "manual")
    modeButtons.estimate:SetSelected(db.mode == "estimate")
    if inputs.hudShow then inputs.hudShow:SetChecked(db.hudShow ~= false) end
    if inputs.killAlert then inputs.killAlert:SetChecked(db.killAlert ~= false) end
    if inputs.restAlert then inputs.restAlert:SetChecked(db.restAlert ~= false) end
    if inputs.buffAlert then inputs.buffAlert:SetChecked(db.buffAlert ~= false) end
    if inputs.dragonAlert then inputs.dragonAlert:SetChecked(db.dragonAlert ~= false) end
    if inputs.targetShow then inputs.targetShow:SetChecked(db.targetShow ~= false) end
    if inputs.mapFocus then inputs.mapFocus:SetChecked(db.autoMapFocus ~= false) end
    -- 自动标记骷髅(导航页下半)
    if inputs.skullOn then inputs.skullOn:SetChecked(db.autoSkull ~= false) end
    if inputs.skullLevel then inputs.skullLevel:SetChecked(db.skullLevelFilter ~= false) end
    if inputs.skullSkin then inputs.skullSkin:SetChecked(db.skullSkinOnly == true) end
    if inputs.skullRoute then inputs.skullRoute:SetChecked(db.skullRouteOnly == true) end
    if fs.skullStatus and IL.AutoMark and IL.AutoMark.StatusText then
        local txt, kind = IL.AutoMark.StatusText()
        local cmap = { ok = C.ok, warn = C.warn, dim = C.dim, danger = C.danger, text = C.text }
        local cc = cmap[kind] or C.text
        PanelColor(fs.skullStatus, cc[1], cc[2], cc[3])
        IL.FitText(fs.skullStatus, txt, CONTENT_W - 24)
    end

    -- 编辑过程中保持输入；取消、确认和外部修改后回显实际设置。
    local function initText(box, val)
        if not box or box:HasFocus() then return end
        local text = val ~= nil and tostring(val) or ""
        if box:GetText() ~= text then box:SetText(text) end
    end
    local seconds = IL.KillAlert and IL.KillAlert.GetDisplaySecs() or (db.killAlertSecs or 2)
    initText(inputs.killSecs, seconds)
    initText(inputs.levelGap, IL.Core.LevelGapSetting(db))
    layoutRefs.savedGap:SetText(tostring(IL.Core.LevelGapSetting(db)))
    inputs.useLevelGap:SetChecked(db.useLevelGap == true)
    inputs.preferHumanoid:SetChecked(db.preferHumanoid == true)
    layoutRefs.savedSeconds:SetText(tostring(seconds))
    initText(inputs.manual, db.manualXP)
    initText(inputs.mobLevel, db.mobLevel or (state and state.level))

    -- 滑块:把存档值同步到滑块位置(SetValue 会触发 OnValueChanged,回调都是静默应用,不会刷屏)
    local function initSlider(s, val)
        if not s then return end
        val = tonumber(val) or 1
        if s.Snap then val = s.Snap(val) end
        if math.abs((s:GetValue() or 0) - val) > 0.001 then
            s.syncing = true
            s:SetValue(val)
            s.syncing = nil
        elseif s.valText then
            s.valText:SetText(s.FormatValue(val))
        end
    end
    initSlider(sliders.hudOpacity, db.hudOpacity or 1)
    for key, button in pairs(layoutRefs.palettes or {}) do
        local selected = IL.Palettes[key] == IL.Palette()
        button:SetSelected(selected)
        button.swatch:SetColorTexture(unpack(selected and IL.Palette().on or IL.Palettes[key].progress))
    end
    initSlider(sliders.targetScale, db.targetScale or 1)
    initSlider(sliders.targetFontScale, db.targetFontScale or 1)
    initSlider(sliders.arrowScale, db.arrowScale or 1)
    initSlider(sliders.arrowFontScale, db.arrowFontScale or 1)
    initSlider(sliders.skullRange, db.skullRange or 30)
    initSlider(sliders.uiFontScale, (IL.UI and IL.UI.GetFontScale and IL.UI.GetFontScale()) or 1)
    initSlider(sliders.hudTextScale, (IL.HUD and IL.HUD.GetTextScale and IL.HUD.GetTextScale()) or 1)
    initSlider(sliders.hudZoom, (IL.HUD and IL.HUD.GetZoom and IL.HUD.GetZoom()) or 1)

    local mine = IL.Core.ActiveMine(seg)
    local myRace = IL.Core.GetRaceInfo()
    local faction = db.faction == "Alliance" and "联盟" or "部落"
    local line = IL.Core.GetLineDef(db.startLine)
    local route = (db.routeMode == "optimal" and not IL.Core.IsHardcore(db) and not db.forceMap
        and line and line.name) or (db.forceMap and db.routeKey and "固定路段") or IL.Core.RouteModeName(db)
    IL.Truncate(fs.identity, string.format("%d 级  ·  %s  ·  %s", state.level, faction, mine and mine.mapName or seg and seg.map or route), 242)
    IL.FitBox(fs.faction, string.format("%s  ·  %s  ·  %s", faction, myRace or "?", route), CONTENT_W - 24, 18, 10)
    UpdateNavigation(seg)
    if state.isMax then
        fs.xp:SetText("等级 " .. state.level .. "  |  已满级")
        fs.rest:SetText("")
        fs.result:SetText("已满级")
        fs.mobxp:SetText("满级后无需升级计算")
    else
        fs.xp:SetText(string.format("当前经验: %d / %d  (%.1f%%)  还需 %d",
            state.curXP, state.maxXP,
            state.maxXP > 0 and (state.curXP / state.maxXP * 100) or 0, state.need))
        local calc = IL.Core.KillEstimate(state, db, seg)
        local mobXP = calc.base
        local bonus = state.rest > 0 and ("    双倍余额 " .. state.rest .. " XP") or ""
        if db.mode == "learn" and calc.approx then
            fs.modeState:SetText(calc.source == "history" and "自动学习 · 暂用本级均值" or "自动学习 · 首杀前按等级估算")
        end
        fs.rest:SetText((mobXP > 0 and ((calc.approx and "≈" or "") .. mobXP .. " XP/只") or "每只经验待获取") .. bonus)

        if mobXP and mobXP > 0 then
            fs.result:SetText(string.format("还需击杀 %d 只", calc.kills))
            PanelColor(fs.result, C.gold[1], C.gold[2], C.gold[3])
            local doubled = calc.doubled > 0 and ("    双倍 " .. calc.doubled .. " 只") or ""
            fs.mobxp:SetText(string.format("预计 %.1f 分钟", calc.minutes or 0) .. doubled)
        else
            fs.result:SetText("等待怪物经验...")
            PanelColor(fs.result, C.warn[1], C.warn[2], C.warn[3])
            fs.mobxp:SetText("先打几只怪自动学习,或手输经验 / 用公式估算.")
        end
    end

    -- 路线区

    local hardcore = IL.Core.IsHardcore(db)
    local mode = RouteMode(db)
    local isMapMode = mode == "map"
    local modeName = "自动升级"
    for _, entry in ipairs(modeChoices) do
        if mode == entry[1] then modeName = entry[2]; break end
    end
    local def = IL.Core.GetLineDef(CurrentLine(db))
    local lineName = def and def.name or "按角色推荐"
    if db.routeKey and mode == "optimal" then modeName = "固定路段" end
    layoutRefs.modeSelect:SetValue(modeName)
    layoutRefs.lineSelect:SetValue(isMapMode and "切换至其他线路" or lineName)
    local segMap = mine and mine.mapID or seg and (seg.mapID or (seg.steps[1] and seg.steps[1].mapID))
    local mapName = mine and mine.mapName or seg and (seg.mining and seg.map or IL.ZoneData.GetName(segMap) or seg.map)
    local segment = mapName and string.format("%s   %d–%d 级", mapName, seg.minL, seg.maxL) or "暂无合适路段"
    layoutRefs.segmentSelect:SetValue(segment, hardcore)
    local mining = seg and seg.mining
    local canRecommend = not mining and not hardcore and db.routeMode == "optimal" and seg and IL.Efficiency and IL.Strategy
    local style = "智能"
    if IL.Strategy then
        for _, spec in ipairs(IL.Strategy.modes) do
            if spec[1] == db.grindStyle then style = spec[2]; break end
        end
    end
    local chooseMine = mining and seg.autoSteps
    if chooseMine then
        style = mine and mine.alternate or "跟随主线"
    elseif mining then style = segMap == 2482 and "任务区采矿" or "沿矿区路线"
    elseif not canRecommend then style = hardcore and "只选安全目标" or "线路默认"
    elseif db.dynamicMobs == false then style = "动态推荐已关闭" end
    layoutRefs.styleSelect:SetValue(style, not (canRecommend or chooseMine), mining and "矿区")
    layoutRefs.restore:SetShown(not not (canRecommend and db.dynamicMobs ~= false and IL.Strategy.HasSkip(segMap)))
    local risk = segRisk == "enemy" and "  ·  敌对领地" or segRisk == "contested" and "  ·  争夺区" or ""
    local status = isMapMode and "已固定地图" or db.routeKey and "已固定路段" or hardcore and "按安全等级自动换段" or "按等级自动换段"
    local gap = IL.Core.RequiredLevelGap(db)
    if gap > 0 and seg and segMap ~= 2482 then
        status = status .. "  ·  " .. (state.level > gap and ("最高 " .. (state.level - gap) .. " 级") or "暂无符合等级的怪物")
    end
    fs.routeSummary:SetText(seg and status .. risk or "等待可用路段")
    fs.emptyHint:SetText(hardcore and "满足条件后自动更新。切换到普通路线将退出一命安全线。"
        or "选择自选地图查看其他区域，或打开路线库浏览可用路段。")
    layoutRefs.resume:SetShown(not not (hardcore or db.forceMap or db.routeKey))

    if seg then
        local planName3 = IL.Core.RouteModeName(db)
        -- 模式提示放到"本段可打怪"卡片标题里(原来单独一行会把地图按钮压住)
        local rc2 = layoutRefs.routeCard2
        if rc2 and rc2.title then
            local titleTxt
            if isMapMode then
                titleTxt = "可打怪物 · 自选地图"
            elseif db.forceMap and IL.ZoneData and IL.ZoneData.GetName then
                local mn = IL.ZoneData.GetName(db.forceMap)
                titleTxt = "固定路段  ·  " .. tostring(mn or db.forceMap)
            else
                titleTxt = "可打怪物 · " .. planName3
            end
            local target = IL.Efficiency and IL.Efficiency.Get(seg)
            local key = IL.Core.MobPickKey(seg)
            if hardcore then
                titleTxt = string.format("一命可选目标  ·  怪物最高 %d 级", state.level - IL.Core.RequiredLevelGap(db))
            end
            if db.mobPick and db.mobPick[key] then
                titleTxt = "可打怪物 · 已锁定，再点解锁"
            elseif IL.Efficiency and IL.Efficiency.Locked(seg) then
                titleTxt = "可打怪物 · 自定义坐标"
            elseif mining then
                titleTxt = "采矿打怪 · " .. (mine and mine.alternate or seg.spots) .. " · 路标为区域参考点"
            elseif not hardcore and IL.Efficiency and IL.Efficiency.Pending() and db.dynamicMobs ~= false and db.routeMode == "optimal" then
                titleTxt = "可打怪物 · 脱战后更新"
            elseif target then
                local source = target.samples > 0 and (" · 已学 " .. target.samples .. " 只") or ""
                local detail = (target.intel and target.intel.name) or target.reason
                local why = detail and detail ~= "预计效率" and (" · "..detail) or ""
                titleTxt = string.format("可打怪物 · %s%s · 约 %d 经验/小时",style,why,target.rate)..source
            elseif not hardcore and IL.Efficiency and db.dynamicMobs ~= false and db.routeMode == "optimal" then
                titleTxt = "可打怪物 · 暂无合适目标，沿用路线"
            end
            IL.Truncate(rc2.title,IL.Clean(titleTxt),rc2.w-TEXT_LEFT-6)
        end
    else
        local card = layoutRefs.routeCard2
        if card and card.title then
            local message = "暂无推荐路线，请选择地图"
            if hardcore then
                message = state.level < 6 and "一命安全线从 6 级开始提供安全怪点" or "一命安全线暂无安全怪点"
            end
            card.title:SetText(state.isMax and "已满级" or message)
        end
    end

    -- 本级用时
    local elapsed = IL.Leveling and IL.Leveling.GetElapsed and IL.Leveling.GetElapsed() or 0
    local nk, kxp, _, ksecs, kph = 0, 0, 0, 0, 0
    if IL.Core.GetKillStat then nk, kxp, _, ksecs, kph = IL.Core.GetKillStat() end
    local killTxt = ""
    if IL.Records and IL.Records.GetCurrent then
        local cur = IL.Records.GetCurrent()
        if cur then killTxt = string.format("  |  本级已打 %d 只", cur.kills or 0) end
    end
    fs.xpTip:SetText("本级战斗 " .. (IL.Leveling and IL.Leveling.FormatDuration(elapsed) or "-") .. killTxt)
    IL.FitBox(fs.hint, string.format("本次 %d 只    %d XP    %d XP/小时", nk, kxp, kph),
        CONTENT_W - 24, 30, 9)

    -- 记录页数据(切到该页或刷新时同步)
    if currentTab == 4 then UI.RefreshRecords()
    elseif currentTab == 2 then UI.RefreshMobPick()
    elseif currentTab == 5 then UI.RefreshStatsPage()
    elseif currentTab == 6 then UI.RefreshSkinPage()
    elseif currentTab == 7 then UI.RefreshDestroyPage()
    elseif currentTab == 8 then UI.RefreshScanPage() end
end
