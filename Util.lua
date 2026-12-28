-- InfiniteLeveling / Util.lua
-- 通用小工具:字符清洗(避免客户端缺字形显示成"口")+ 文字自适应(不出框).

local addonName, IL = ...

-- ============================================================
-- 零,统一暗黑主题:屏幕端(HUD/飘字/目标框)与后台端(面板/分享窗)
-- 共用同一套色板,避免两边各写一份、越改越花.
-- 规则:近黑底 + 冷灰钢边 + 银白正文;卡片一律同一种低饱和石板色,
-- 不再按功能分青绿/青蓝/琥珀/紫/草绿;只有语义色(危险/警告/成功)保留对比.
-- 新增界面直接用 IL.Theme.*,不要再写死 0.56,0.78,0.96 这类旧色值.
-- ============================================================
IL.Theme = {
    bg      = { 0.030, 0.034, 0.040, 0.97 },
    bg2     = { 0.055, 0.062, 0.074, 0.95 },
    header  = { 0.070, 0.078, 0.092, 0.98 },
    border  = { 0.160, 0.178, 0.203, 0.95 },
    sep     = { 0.125, 0.143, 0.166, 0.90 },
    card    = { 0.400, 0.455, 0.520 },   -- 统一卡色:低饱和冷石板蓝
    title   = { 0.840, 0.870, 0.910 },   -- 冷银白标题
    accent  = { 0.560, 0.730, 0.820 },   -- 冷钢蓝强调(不刺眼)
    accent2 = { 0.580, 0.750, 0.710 },
    text    = { 0.780, 0.805, 0.840 },
    dim     = { 0.530, 0.565, 0.615 },
    danger  = { 0.820, 0.370, 0.345 },
    warn    = { 0.800, 0.630, 0.330 },
    gold    = { 1.000, 0.843, 0.200 },   -- 金币收益(拾取/卖货):金色醒目
    ok      = { 0.470, 0.710, 0.540 },
    hilite  = { 0.680, 0.840, 0.900 },
}

-- 主题色转富文本用的 |cffRRGGBB 十六进制串(聊天栏/tooltip 别再写死旧青色).
function IL.ColorHex(c)
    if type(c) ~= "table" then return "d6dde4" end
    local function h(v)
        v = tonumber(v) or 0
        if v < 0 then v = 0 elseif v > 1 then v = 1 end
        return string.format("%02x", math.floor(v * 255 + 0.5))
    end
    return h(c[1]) .. h(c[2]) .. h(c[3])
end

-- ============================================================
-- 一,字符清洗
-- 本服客户端字体缺很多字形,遇到就显示成"口".下面这张表把所有
-- 非汉字/非 ASCII 的常见符号统一换成 ASCII,动态数据(怪名/地图名)也走一遍.
-- ============================================================
local CHAR_MAP = {
    ["\239\188\136"] = "(",      -- 全角左括号
    ["\239\188\137"] = ")",      -- 全角右括号
    ["\239\188\140"] = ",",      -- 全角逗号
    ["\239\188\154"] = ":",      -- 全角冒号
    ["\239\188\155"] = ";",      -- 全角分号
    ["\239\188\129"] = "!",      -- 全角感叹号
    ["\239\188\159"] = "?",      -- 全角问号
    ["\227\128\130"] = ".",      -- 句号
    ["\227\128\129"] = ",",      -- 顿号
    ["\239\189\158"] = "~",      -- 全角波浪
    ["\194\183"]     = "-",      -- 中点
    ["\226\128\148"] = "-",      -- 破折号
    ["\226\128\147"] = "-",      -- 连接号
    ["\226\128\156"] = '"',      -- 左双引号
    ["\226\128\157"] = '"',      -- 右双引号
    ["\226\128\152"] = "'",      -- 左单引号
    ["\226\128\153"] = "'",      -- 右单引号
    ["\226\128\166"] = "...",    -- 省略号
    ["\227\128\138"] = "<",      -- 书名号左
    ["\227\128\139"] = ">",      -- 书名号右
    ["\227\128\144"] = "[",      -- 方头括号左
    ["\227\128\145"] = "]",      -- 方头括号右
    ["\239\188\133"] = "%",      -- 全角百分号
    ["\226\152\133"] = "*",      -- 实心星
    ["\226\152\134"] = "*",      -- 空心星
    ["\226\151\143"] = "*",      -- 实心圆
    ["\226\151\139"] = "o",      -- 空心圆
    ["\226\150\134"] = "*",      -- 实心方块
    ["\226\150\161"] = "#",      -- 空心方块
    ["\226\150\182"] = ">",      -- 右三角
    ["\226\151\128"] = "<",      -- 左三角
    ["\226\150\141"] = "|",      -- 竖条
    ["\226\134\146"] = "->",     -- 右箭头
    ["\226\134\144"] = "<-",     -- 左箭头
    ["\226\137\136"] = "~",      -- 约等于
}

-- 只保留确实需要的替换键,避免每次刷新做全表扫描
local CHAR_LIST = {}
for k, v in pairs(CHAR_MAP) do CHAR_LIST[#CHAR_LIST + 1] = { k, v } end

-- 清洗一个字符串(nil / 数字安全)
function IL.Clean(s)
    if type(s) ~= "string" or s == "" then return s end
    local changed = false
    for i = 1, #CHAR_LIST do
        local k, v = CHAR_LIST[i][1], CHAR_LIST[i][2]
        if string.find(s, k, 1, true) then
            s = string.gsub(s, k, function() return v end)
            changed = true
        end
    end
    return s, changed
end

-- 清洗所有参数并按格式拼接(用于 string.format 的替代,防动态数据带乱码字符)
function IL.Fmt(fmt, ...)
    local n = select("#", ...)
    local t = { ... }
    for i = 1, n do
        if type(t[i]) == "string" then t[i] = IL.Clean(t[i]) end
    end
    return string.format(fmt, unpack(t, 1, n))
end

-- ============================================================
-- 二,文字自适应:先缩小字号,实在放不下再截断(UTF-8 安全)
-- ============================================================
local baseFont = {}   -- [fontstring] = {path, size, flags}

local function SplitChars(s)
    local out = {}
    for ch in string.gmatch(s, "[%z\1-\127\194-\244][\128-\191]*") do
        out[#out + 1] = ch
    end
    return out
end

-- fs: FontString / text: 内容 / maxW: 允许的最大宽度(content 坐标系)
-- minSize: 最小字号,默认 8
function IL.FitText(fs, text, maxW, minSize)
    if not fs then return end
    text = IL.Clean(text or "")
    fs:SetText(text)
    if not maxW then return end

    local path, size, flags = fs:GetFont()
    if not path or not size then return end
    -- 基准字号只记录一次：之后无论怎么缩，都从这里恢复，避免越缩越小
    local b = baseFont[fs]
    if not b then
        b = { path, size, flags }
        baseFont[fs] = b
    end
    minSize = minSize or 8

    -- 先恢复基准字号再量
    fs:SetFont(b[1], b[2], b[3])
    if (fs:GetStringWidth() or 0) <= maxW then return end

    local s = b[2] - 1
    while s >= minSize do
        fs:SetFont(b[1], s, b[3])
        if (fs:GetStringWidth() or 0) <= maxW then return end
        s = s - 1
    end

    -- 缩到最小还超宽:按字符截断
    local chars = SplitChars(text)
    local keep = #chars
    while keep > 3 do
        keep = keep - 1
        local cut = table.concat(chars, "", 1, keep) .. ".."
        fs:SetText(cut)
        if (fs:GetStringWidth() or 0) <= maxW then return end
    end
end

-- 保留原字号,只截断(用于标题等不希望变小的文字)
function IL.Truncate(fs, text, maxW)
    if not fs then return end
    text = IL.Clean(text or "")
    fs:SetText(text)
    if not maxW or (fs:GetStringWidth() or 0) <= maxW then return end
    local chars = SplitChars(text)
    local keep = #chars
    while keep > 3 do
        keep = keep - 1
        fs:SetText(table.concat(chars, "", 1, keep) .. "..")
        if (fs:GetStringWidth() or 0) <= maxW then return end
    end
end

-- ============================================================
-- 三,统一字体:内置一份完整中文字体,彻底解决"口"字
--
-- 为什么会出现"口":
--   本服客户端默认中文字体是老版 "AR Zhongkai GBK"(Fonts\ARKai_T.ttf),
--   它缺相当多字形 —— 全角标点,间隔号,破折号,中文引号,GBK 之外的汉字,
--   以及很多符号(箭头/方块/几何图形).缺字形时引擎就画一个方框,就是"口".
--   光靠替换字符治不干净(怪名/地图名来自数据库,没法全部预知).
-- 解决办法:
--   插件自带 Media\zh.ttf(黑体,覆盖 GB2312+GBK),所有文字强制用它.
--   若客户端不支持加载插件目录字体,则自动回退到模板字体,不会变空白.
-- ============================================================
IL.FONT_CANDIDATES = {
    "Interface\\AddOns\\InfiniteLeveling\\Media\\zh.ttf",
    "Fonts\\ARKai_T.ttf",
    "Fonts\\ARHei.ttf",
    "Fonts\\bKAI00M.ttf",
    "Fonts\\FRIZQT__.TTF",
}

local probed, fontPath
local function Probe()
    if fontPath then return fontPath end
    if probed then return nil end
    -- UIParent 还没建好时先不锁定结果,等下一帧再试
    if not (UIParent and UIParent.CreateFontString) then return nil end
    probed = true
    local probe = UIParent:CreateFontString()
    probe:Hide()
    for i = 1, #IL.FONT_CANDIDATES do
        local p = IL.FONT_CANDIDATES[i]
        local ok = pcall(probe.SetFont, probe, p, 12, "")
        local got = select(1, probe:GetFont())
        if ok and got == p then
            probe:SetText("等级")
            local w = probe:GetStringWidth()
            if w and w > 0 then
                fontPath = p
                break
            end
        end
    end
    return fontPath
end

-- 给任意 FontString 套上统一字体;失败时保留模板字体只改字号
function IL.SetFont(fs, size, flags)
    if not fs or not fs.SetFont then return false end
    size = tonumber(size) or 12
    flags = flags or ""
    -- GameFontNormal 的偏移阴影独立于字体描边，深色小字会被重复绘制。
    if flags == "" then
        if fs.SetShadowOffset then fs:SetShadowOffset(0, 0) end
        if fs.SetShadowColor then fs:SetShadowColor(0, 0, 0, 0) end
    end
    local p = Probe()
    if p then
        pcall(fs.SetFont, fs, p, size, flags)
        if select(1, fs:GetFont()) == p then return true end
    end
    local cur = { fs:GetFont() }
    if cur[1] then pcall(fs.SetFont, fs, cur[1], size, flags) end
    return false
end

-- 当前实际使用的字体路径(调试用)
function IL.GetFontPath()    return Probe() end

-- 新建一个套好字体的 FontString(所有模块统一走这里)
function IL.Text(parent, size, layer, template)
    local f = parent:CreateFontString(nil, layer or "OVERLAY",
        template or "GameFontNormal")
    IL.SetFont(f, size)
    return f
end

-- HUD 与页签使用同一套轻量按钮。按下和悬停只改变底色，文字位置不变。
-- 主色来自 VoltAgent/awesome-design-md 的各品牌 DESIGN.md。
-- 角色依次为主色、画布、卡片、正文、辅助文字、选中文字、普通按钮、描边。
local function rgb(hex)
    return { tonumber(hex:sub(1,2),16)/255, tonumber(hex:sub(3,4),16)/255, tonumber(hex:sub(5,6),16)/255 }
end
local function palette(accent, bg, card, ink, muted, on, control, border)
    return { progress = rgb(accent), background = rgb(bg), header = rgb(card),
        ink = rgb(ink), muted = rgb(muted), on = rgb(on), control = rgb(control),
        tint = rgb(border), light = tonumber(bg:sub(1,2),16) > 128 }
end
IL.Palettes = {
    class_auto  = palette("76B900","06080C","14161C","F5F5F7","BDC2CC","000000","30333A","6C737E"),
    nv          = palette("76B900","000000","1A1A1A","FFFFFF","B3B3B3","000000","262626","5E5E5E"),
    ferrari     = palette("DA291C","181818","303030","FFFFFF","B9B9B9","FFFFFF","414141","747474"),
    lamborghini = palette("FFC000","000000","202020","FFFFFF","DADADA","000000","303030","686868"),
    kraken      = palette("7132F5","FFFFFF","F8F7FD","101114","5F6276","FFFFFF","F0EDF8","AAA0B9"),
    voltagent   = palette("00D992","101010","1A1A1A","F2F2F2","BDBDBD","101010","292929","5F7066"),
    pinterest   = palette("E60023","F6F6F3","FFFFFF","211922","62625B","FFFFFF","E5E5E0","A3A398"),
    tesla       = palette("3E6AE1","FFFFFF","F4F4F4","171A20","393C41","FFFFFF","E5E7EB","9DA4AE"),
}

function IL.UpdateClassPalette()
    if not UnitClass or not RAID_CLASS_COLORS then return end
    local _, token = UnitClass("player")
    local color = RAID_CLASS_COLORS[token]
    if not color then return end
    local p = IL.Palettes.class_auto
    p.progress = {color.r, color.g, color.b}
    local function linear(v)
        return v <= 0.04045 and v/12.92 or ((v+0.055)/1.055)^2.4
    end
    local luminance = 0.2126*linear(color.r) + 0.7152*linear(color.g) + 0.0722*linear(color.b)
    p.on = luminance > 0.179 and {0,0,0} or {1,1,1}
end

function IL.Palette()
    return IL.Palettes[IL.DB and IL.DB.hudPalette] or IL.Palettes.nv
end

function IL.MobDisplayName(name, client)
    if client and client:find("[\228-\233]") then return client end
    local aliases = IL.ZoneData and IL.ZoneData.mobAliases or {}
    return aliases[name] or aliases[client] or name or client or "未知怪物"
end

function IL.MobLevelText(lo, hi)
    if not lo or lo <= 0 then return "等级未知" end
    return (hi and hi > lo and (lo .. "-" .. hi) or tostring(lo)) .. "级"
end

local themed = setmetatable({}, {__mode = "k"})
function IL.OnPalette(widget, paint)
    themed[widget] = paint
    paint(IL.Palette())
end

function IL.ThemeText(label, role)
    IL.OnPalette(label, function(p)
        label:SetTextColor(unpack(p[role or "ink"]))
        if label.SetShadowOffset then label:SetShadowOffset(0, 0) end
    end)
end

function IL.ThemeSurface(texture, role)
    IL.OnPalette(texture, function(p) texture:SetColorTexture(unpack(p[role])) end)
end

function IL.RefreshPalette()
    local palette = IL.Palette()
    for _, paint in pairs(themed) do paint(palette) end
    if IL.HUD and IL.HUD.ApplyAppearance then IL.HUD.ApplyAppearance() end
end

-- 关闭按钮只绘制叉号，热区独立于字形。地图与休息提醒使用固定深底。
function IL.CloseButton(parent, dark)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(24, 24)
    b.ilClose = true
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    local glyph = IL.Text(b, 17)
    glyph:SetPoint("CENTER", b, "CENTER", 0, 0)
    glyph:SetText("×")
    local function paint()
        local p = IL.Palette()
        local fg = dark and IL.Theme.title or p.ink
        if b.pressed then
            bg:SetColorTexture(unpack(p.progress))
            glyph:SetTextColor(unpack(p.on))
        else
            bg:SetColorTexture(fg[1], fg[2], fg[3], b.hovered and 0.15 or 0)
            glyph:SetTextColor(unpack(fg))
        end
    end
    local function clear()
        b.hovered, b.pressed = false, false
        paint()
    end
    IL.OnPalette(b, paint)
    b:SetScript("OnEnter", function() b.hovered = true; paint() end)
    b:SetScript("OnMouseDown", function() b.pressed = true; paint() end)
    b:SetScript("OnMouseUp", function() b.pressed = false; paint() end)
    b:SetScript("OnLeave", clear)
    b:SetScript("OnHide", clear)
    return b
end

-- 多行输入框把底色和边线固定在滚动视口，文字滚动时边线不移动。
function IL.EditBox(parent, multiline, size)
    local box = CreateFrame("EditBox", nil, parent)
    box:SetAutoFocus(false)
    box:SetFontObject("ChatFontNormal")
    IL.SetFont(box, size or 12)
    box:EnableMouse(true)
    if multiline then box:SetMultiLine(true) end
    local pad = multiline and 5 or 0
    box:SetTextInsets(7, 7, pad, pad)
    local host = multiline and parent or box
    local border = host:CreateTexture(nil, "BACKGROUND")
    border:SetAllPoints(host)
    local fill = host:CreateTexture(nil, "BORDER")
    fill:SetPoint("TOPLEFT", 1, -1)
    fill:SetPoint("BOTTOMRIGHT", -1, 1)
    local function paint()
        local p = IL.Palette()
        local focused = box:HasFocus()
        local line = focused and p.progress or (box.ilHover and p.ink or p.tint)
        border:SetColorTexture(unpack(line))
        fill:SetColorTexture(unpack(focused and p.background or p.control))
        box:SetTextColor(unpack(p.ink))
    end
    box:SetScript("OnEnter", function() box.ilHover = true; paint() end)
    box:SetScript("OnLeave", function() box.ilHover = false; paint() end)
    box:SetScript("OnEditFocusGained", paint)
    box:SetScript("OnEditFocusLost", paint)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    IL.OnPalette(box, paint)
    return box
end

function IL.ActionButton(parent, text, inset)
    local b = CreateFrame("Button", nil, parent)
    local edge = b:CreateTexture(nil, "BACKGROUND")
    edge:SetAllPoints()
    edge:SetColorTexture(0.32, 0.38, 0.44, 0.85)
    local bg = b:CreateTexture(nil, "BORDER")
    bg:SetPoint("TOPLEFT", 1, -1)
    bg:SetPoint("BOTTOMRIGHT", -1, 1)
    bg:SetColorTexture(0.15, 0.19, 0.23, 1)
    local glow = b:CreateTexture(nil, "HIGHLIGHT")
    glow:SetAllPoints(bg)
    glow:SetColorTexture(0.40, 0.72, 0.92, 0.24)
    local label = IL.Text(b, 12)
    b:SetFontString(label)
    label:ClearAllPoints()
    label:SetPoint("CENTER", b, "CENTER", inset or 0, 0)
    label:SetTextColor(unpack(IL.Theme.title))
    b:SetText(text)
    local function setInk(color)
        label:SetTextColor(unpack(color))
        if b.rightLabel then b.rightLabel:SetTextColor(unpack(color)) end
    end
    local function reset()
        local p = IL.Palette()
        local solid = b.ilSelected and not b.outlineSelection
        local c = solid and p.progress or p.control
        local line = solid and p.ink or b.ilSelected and p.progress or p.tint
        edge:SetColorTexture(line[1], line[2], line[3], 1)
        bg:SetColorTexture(c[1], c[2], c[3], 1)
        setInk(solid and p.on or p.ink)
        glow:SetColorTexture(p.ink[1], p.ink[2], p.ink[3], 0.09)
    end
    b:SetScript("OnMouseDown", function()
        local p = IL.Palette()
        bg:SetColorTexture(unpack(p.progress))
        setInk(p.on)
    end)
    function b:SetSelected(active)
        self.ilSelected = active == true
        reset()
    end
    IL.OnPalette(b, reset)
    b:SetScript("OnMouseUp", reset)
    b:SetScript("OnLeave", reset)
    return b
end

-- 按钮自带的 FontString 不会经过 IL.Text:模板字体仍可能是缺字形的客户端字体.
-- 所有自建按钮统一走这里换字体 + 统一文字色(传入 color 为 {r,g,b}).
function IL.SetButtonFont(btn, size, color)
    if not btn then return false end
    local ok, f = pcall(btn.GetFontString, btn)
    if not ok or not f then return false end
    IL.SetFont(f, size or 12)
    if not themed[btn] and color and type(color) == "table" then
        f:SetTextColor(color[1], color[2], color[3])
    end
    return true
end

-- ============================================================
-- 四,框内换行:文字必须完整落在给定宽高的框里
--   先换行(SetWordWrap),高度超了就缩字号,缩到最小还超才截断.
--   与 FitText 的区别:FitText 只看宽度,这里同时看高度.
-- ============================================================
local boxBase = {}   -- [fontstring] = {path, size, flags}

function IL.FitBox(fs, text, maxW, maxH, minSize)
    if not fs then return end
    text = IL.Clean(text or "")
    minSize = minSize or 8

    if maxW and maxW > 0 then fs:SetWidth(maxW) end
    if fs.SetWordWrap then fs:SetWordWrap(true) end
    fs:SetText(text)

    local path, size, flags = fs:GetFont()
    if not path or not size then return end
    local b = boxBase[fs]
    if not b then
        b = { path, size, flags }
        boxBase[fs] = b
    end

    local function H()
        local h = fs:GetStringHeight()
        return h or 0
    end

    fs:SetFont(b[1], b[2], b[3])
    if not maxH or H() <= maxH then return end

    local s = b[2] - 1
    while s >= minSize do
        fs:SetFont(b[1], s, b[3])
        if H() <= maxH then return end
        s = s - 1
    end

    -- 缩到最小仍超高:按字符截断
    local chars = {}
    for ch in string.gmatch(text, "[%z\1-\127\194-\244][\128-\191]*") do
        chars[#chars + 1] = ch
    end
    local keep = #chars
    while keep > 4 do
        keep = keep - 1
        fs:SetText(table.concat(chars, "", 1, keep) .. "..")
        if H() <= maxH then return end
    end
end

-- 让控件跟随父容器宽度换行并自动决定高度,返回渲染后的高度
function IL.WrapTo(fs, text, width, gap)
    if not fs then return 0 end
    text = IL.Clean(text or "")
    if width and width > 0 then fs:SetWidth(width) end
    if fs.SetWordWrap then fs:SetWordWrap(true) end
    fs:SetText(text)
    local h = fs:GetStringHeight() or 0
    return h + (gap or 0)
end

-- 工具提示是否可用:部分客户端(如本服 1.60.x)没有 IsForbidden 方法,
-- 直接调 GameTooltip:IsForbidden() 会在鼠标移上去时报错,这里统一兜住.
function IL.TipOK()
    local tt = GameTooltip
    if not tt then return false end
    if type(tt.IsForbidden) == "function" then
        local ok, forbidden = pcall(tt.IsForbidden, tt)
        if ok and forbidden then return false end
    end
    return true
end

-- ============================================================
-- 受保护数值(secret value)兼容
--   新版客户端会把一部分 API 返回值标成 secret:type(v) 仍然是 "number",
--   但插件(tainted 执行)一旦拿它做比较/算术就会抛
--   "attempt to compare ... a secret number value".
--   所以凡是可能来自 API 的数值,先过这里:secret 或非数字 -> nil,
--   调用方拿到 nil 就走各自的降级分支,绝不让它进入比较运算.
-- ============================================================
function IL.Num(v)
    if type(v) ~= "number" then return nil end
    if type(issecretvalue) == "function" then
        local ok, s = pcall(issecretvalue, v)
        if ok and s then return nil end
    end
    return v
end

-- 安全读一个"返回单个数值"的 API:内部 pcall,secret 直接丢弃.
function IL.APINum(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if not ok then return nil end
    return IL.Num(v)
end

-- 判断一个值是不是客户端保护值(给诊断/日志用)
function IL.IsSecret(v)
    if type(issecretvalue) ~= "function" then return false end
    local ok, s = pcall(issecretvalue, v)
    return ok and s == true
end

-- ============================================================
-- 玩家等级:唯一的读取入口
--   为什么不能各处直接 UnitLevel("player"):
--     * 某些客户端把 UnitLevel 的返回值标成 secret(IL.Num 会丢弃),
--       一丢就 fallback 到路线段的 minL,判色基准直接错一级到几级
--       (典型:23 级玩家按 20 级的段算,20 级怪被标成黄色,该绿不绿).
--     * 等级只在升级时变,所以缓存起来最稳:PLAYER_LEVEL_UP 的事件参数
--       一定可读(不走 secret 通道),拿它当主来源,UnitLevel 当校验.
--   取值优先级:UnitLevel 实时 > 本次会话缓存 > 存档里的上次等级 > nil
-- ============================================================
IL.playerLv = nil

function IL.SetPlayerLevel(lv, fromEvent)
    lv = tonumber(lv)
    if not lv or lv <= 0 then return nil end
    -- 事件给的等级最可信(升级瞬间 UnitLevel 可能还是旧值)
    if fromEvent or not IL.playerLv or lv ~= IL.playerLv then
        IL.playerLv = lv
    end
    if IL.DB and type(IL.DB) == "table" then IL.DB.playerLv = IL.playerLv end
    return IL.playerLv
end

function IL.PlayerLevel()
    local lv = IL.APINum and IL.APINum(UnitLevel, "player") or nil
    if lv and lv > 0 then
        -- 升级瞬间 UnitLevel 常常还是旧等级:如果它读出来比缓存低 1 级,
        -- 以缓存为准(等级只会升不会降),别把刚升级的 23 级又写回 22 级.
        -- 差 2 级以上才认为是真的降级/换号,这时尊重 API.
        if IL.playerLv and lv == IL.playerLv - 1 then
            return IL.playerLv
        end
        if IL.playerLv ~= lv then IL.SetPlayerLevel(lv) end
        return lv
    end
    if IL.playerLv and IL.playerLv > 0 then return IL.playerLv end
    local db = IL.DB
    local cached = db and tonumber(db.playerLv) or nil
    if cached and cached > 0 then
        IL.playerLv = cached
        return cached
    end
    return nil
end


-- ============================================================
-- NPC ID 相关:idTip 这类插件在 tooltip 上显示的就是这个 ID.
--   我们的怪库现在每项都带 NPC ID(ZD.ALL 第 7 个字段),
--   下面两个函数用来"跟客户端对账":
--     * NpcIdOf(unit) 从 UnitGUID 里取 ID(和 idTip 同一条正则)
--     * NpcName(id)   问客户端要本地化名字(私服可能改过名,以客户端为准)
-- ============================================================
-- pcall 成功只表示接口返回了结果，受保护的值不能比较、拼接或用作表键。
function IL.PublicValue(fn, ...)
    if type(fn)~="function" then return end
    local ok,value=pcall(fn,...)
    if ok and not IL.IsSecret(value) then return value end
end

function IL.NpcIdOf(unit)
    if type(UnitGUID) ~= "function" then return nil end
    local guid = IL.PublicValue(UnitGUID, unit or "target")
    if type(guid) ~= "string" then return nil end
    -- Creature-0-1234-0-0-12345-0000000000 -> 12345
    local id = guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)%-%x+$")
    return id and tonumber(id) or nil
end

function IL.NpcName(id)
    id = tonumber(id)
    if not id or id <= 0 then return nil end
    local ci = _G.C_CreatureInfo
    if type(ci) == "table" and type(ci.GetCreatureInfo) == "function" then
        local ok, info = pcall(ci.GetCreatureInfo, id)
        if ok and not IL.IsSecret(info) and type(info) == "table" and not IL.IsSecret(info.name) and type(info.name) == "string" and info.name ~= "" then
            return info.name
        end
    end
    if type(GetCreatureInfo) == "function" then
        local name = IL.PublicValue(GetCreatureInfo, id)
        if name then
            if type(name) == "string" and name ~= "" then return name end
            if type(name) == "table" and not IL.IsSecret(name.name) and type(name.name) == "string" and name.name ~= "" then
                return name.name
            end
        end
    end
    return nil
end

-- 带缓存版本:列表每次刷新会问上百个 ID,缓存之后基本零开销.
-- 返回 nil 表示"客户端查不到",也要缓存住(否则每次都白问一遍).
function IL.NpcNameCached(id)
    id = tonumber(id)
    if not id or id <= 0 then return nil end
    local c = IL._npcNameCache
    if not c then c = {}; IL._npcNameCache = c end
    local v = c[id]
    if v == false then return nil end
    if v ~= nil then return v end
    local n = IL.NpcName(id)
    if n and n ~= "" then
        c[id] = n
        return n
    end
    c[id] = false
    return nil
end

-- ============================================================
-- 怪物类型 / 分类(采集用)
--   idTip 只能给出 NPC ID;类型和分类要靠客户端 API:
--     * UnitCreatureType(unit) -> 本地化类型名(野兽/龙类/亡灵...)
--     * UnitClassification(unit) -> normal/elite/rare/rareelite/worldboss
--   两个都没有(比如只看过一眼、单位已消失)时,再问 C_CreatureInfo 生物表.
--   这两个字段是 MobType.lua 靠 faction 反推不出来的,采集到就能直接补库.
-- ============================================================
local CLASS_CN = {
    normal = "普通", trivial = "普通", minus = "普通",
    elite = "精英", rare = "稀有", rareelite = "稀有精英", worldboss = "首领",
}
local CLASS_NUM = { "普通", "精英", "稀有精英", "首领", "稀有" }   -- 旧客户端枚举 0..4
-- 分类代码(写进 ZD.SCAN 用,数值省空间):0普通 1精英 2稀有精英 3首领 4稀有
local CLASS_CODE = { normal = 0, trivial = 0, minus = 0, elite = 1,
                     rareelite = 2, worldboss = 3, rare = 4 }
local TYPE_CN = {
    ["Beast"] = "野兽", ["Dragonkin"] = "龙类", ["Demon"] = "恶魔",
    ["Elemental"] = "元素", ["Giant"] = "巨人", ["Undead"] = "亡灵",
    ["Humanoid"] = "人型", ["Critter"] = "小动物", ["Not specified"] = "未指定",
    ["Mechanical"] = "机械", ["Aberration"] = "畸变", ["Totem"] = "图腾",
    ["野兽"] = "野兽", ["龙类"] = "龙类", ["恶魔"] = "恶魔", ["元素"] = "元素",
    ["巨人"] = "巨人", ["亡灵"] = "亡灵", ["人型"] = "人型", ["小动物"] = "小动物",
    ["未指定"] = "未指定", ["机械"] = "机械", ["畸变"] = "畸变", ["图腾"] = "图腾",
    -- 本服 UnitCreatureType 实际返回"元素生物"/"人型生物"/"龙类生物"这类带后缀的名字,
    -- 不归一化的话界面显示四个字、MobKindOf 也认不出来(采集数据里有 14/20 丢类型)
    ["野兽生物"] = "野兽", ["龙类生物"] = "龙类", ["恶魔生物"] = "恶魔",
    ["元素生物"] = "元素", ["巨人生物"] = "巨人", ["亡灵生物"] = "亡灵",
    ["人型生物"] = "人型", ["小动物生物"] = "小动物", ["机械生物"] = "机械",
    ["畸变生物"] = "畸变", ["图腾生物"] = "图腾",
}
local TYPE_NUM = { [1] = "野兽", [2] = "龙类", [3] = "恶魔", [4] = "元素", [5] = "巨人",
                   [6] = "亡灵", [7] = "人型", [8] = "小动物", [9] = "未指定",
                   [10] = "机械", [11] = "畸变" }

-- 返回 类型中文, 分类中文, 分类数值(0普通 1精英 2稀有精英 3首领 4稀有)
function IL.MobMeta(unit, id)
    local ctype, cls, cnum
    if unit and type(UnitCreatureType) == "function" then
        local ok, v = pcall(UnitCreatureType, unit)
        if ok and type(v) == "string" and v ~= "" then ctype = TYPE_CN[v] or v end
    end
    if unit and type(UnitClassification) == "function" then
        local ok, v = pcall(UnitClassification, unit)
        if ok and type(v) == "string" and v ~= "" then
            cls = CLASS_CN[v]
            cnum = CLASS_CODE[v]
        end
    end
    if (not ctype or not cls) and id then
        local ci = _G.C_CreatureInfo
        if type(ci) == "table" and type(ci.GetCreatureInfo) == "function" then
            local ok, info = pcall(ci.GetCreatureInfo, id)
            if ok and type(info) == "table" then
                if not ctype then
                    local t = info.type or info.creatureType
                    if type(t) == "number" then ctype = TYPE_NUM[t]
                    elseif type(t) == "string" then ctype = TYPE_CN[t] or t end
                end
                if not cls then
                    local c = info.classification
                    if type(c) == "number" then
                        cls = CLASS_NUM[c + 1]; cnum = c
                    elseif type(c) == "string" then
                        cls = CLASS_CN[c] or c; cnum = CLASS_CODE[c]
                    end
                end
            end
        end
    end
    return ctype, cls, cnum
end

-- 类型中文 -> MobType.lua 的代码(b 野兽 / d 龙类 / c 小动物 / h 人型 /
--   u 亡灵 / m 恶魔 / e 元素 / k 机械);查不到返回 nil
local KIND_WORDS = {
    { "野兽", "b" }, { "龙", "d" }, { "小动物", "c" }, { "人型", "h" },
    { "亡灵", "u" }, { "恶魔", "m" }, { "元素", "e" }, { "机械", "k" },
}
function IL.MobKindOf(ctype)
    if not ctype or ctype == "" then return nil end
    local s2 = tostring(ctype)
    -- 先精确,再按关键字:"元素生物"/"人型生物"/"龙类生物"都能归到对应代码
    for i = 1, #KIND_WORDS do
        if string.find(s2, KIND_WORDS[i][1], 1, true) then return KIND_WORDS[i][2] end
    end
    return nil
end

-- 按角色保存相对屏幕的锚点，兼容旧存档 {point, x, y}。
local anchors = {TOPLEFT=true, TOP=true, TOPRIGHT=true, LEFT=true, CENTER=true,
                 RIGHT=true, BOTTOMLEFT=true, BOTTOM=true, BOTTOMRIGHT=true}
function IL.BindWindowPosition(frame, key, content, resize)
    frame:SetClampedToScreen(true)
    if frame.SetUserPlaced then frame:SetUserPlaced(false) end
    local p = IL.DB and IL.DB[key]
    if type(p) == "table" and anchors[p[1]] and anchors[p[4] or p[1]]
        and type(p[2]) == "number" and type(p[3]) == "number" then
        frame:ClearAllPoints()
        frame:SetPoint(p[1], UIParent, p[4] or p[1], p[2], p[3])
    end

    local moving = false
    local function start()
        if moving or (resize and resize.active) then return end
        frame:StartMoving()
        moving = true
    end
    local function stop()
        if not moving then return end
        moving = false
        frame:StopMovingOrSizing()
        local point, _, relative, x, y = frame:GetPoint(1)
        if IL.DB and anchors[point] and anchors[relative] and x and y then
            IL.DB[key] = {point, x, y, relative}
        end
        if frame.SetUserPlaced then frame:SetUserPlaced(false) end
    end
    local function bind(surface)
        surface:RegisterForDrag("LeftButton")
        surface:SetScript("OnDragStart", start)
        surface:SetScript("OnDragStop", stop)
    end
    bind(frame)
    if content then bind(content) end
    frame:HookScript("OnHide", stop)
end

-- 只在打开和切页时播放，常规数据刷新不重启动画。
function IL.FadeIn(widget, opacity)
    if not widget.CreateAnimationGroup then return end
    local group = widget.ilFade
    if not group then
        group = widget:CreateAnimationGroup()
        if not group then return end
        local fade = group:CreateAnimation("Alpha")
        widget.ilFadeAlpha = fade
        fade:SetDuration(0.12)
        fade:SetSmoothing("OUT")
        widget.ilFade = group
    end
    group:Stop()
    widget.ilFadeAlpha:SetFromAlpha(0.65 * (opacity or 1))
    widget.ilFadeAlpha:SetToAlpha(opacity or 1)
    group:Play()
end

-- 滚动范围由 ScrollFrame 提供，滚轮、滑块和程序定位共享同一偏移。
function IL.StyleThumb(slider, thumb)
    local function paint(p)
        thumb:SetColorTexture(p.progress[1], p.progress[2], p.progress[3], 1)
    end
    IL.OnPalette(slider, paint)
    slider:SetScript("OnEnter", function() thumb:SetColorTexture(unpack(IL.Palette().ink)) end)
    slider:SetScript("OnLeave", function() paint(IL.Palette()) end)
end

function IL.ScrollFrame(parent, name)
    local sf = CreateFrame("ScrollFrame", name, parent)
    local bar = CreateFrame("Slider", nil, sf)
    sf.ilBar = bar
    bar:SetOrientation("VERTICAL")
    bar:SetPoint("TOPLEFT", sf, "TOPRIGHT", 3, -1)
    bar:SetPoint("BOTTOMLEFT", sf, "BOTTOMRIGHT", 3, 1)
    bar:SetWidth(14)
    bar:SetMinMaxValues(0, 0)
    bar:Hide()

    local rail = bar:CreateTexture(nil, "BACKGROUND")
    rail:SetPoint("TOP", 0, 0)
    rail:SetPoint("BOTTOM", 0, 0)
    rail:SetWidth(6)
    IL.OnPalette(rail, function(p)
        rail:SetColorTexture(unpack(p.control))
    end)
    local thumb = bar:CreateTexture(nil, "ARTWORK")
    thumb:SetSize(6, 30)
    bar:SetThumbTexture(thumb)
    IL.StyleThumb(bar, thumb)

    local limit = 0
    local function scrollTo(value)
        local offset = math.max(0, math.min(limit, value))
        if math.abs(sf:GetVerticalScroll() - offset) > 0.01 then
            sf:SetVerticalScroll(offset)
        end
    end
    local function refresh()
        local height = sf:GetHeight()
        limit = math.max(0, sf:GetVerticalScrollRange())
        if limit < 0.5 or height <= 4 then
            bar:Hide()
            scrollTo(0)
            return
        end
        local track = height - 2
        thumb:SetSize(6, math.min(track * 0.85, math.max(22, track * height / (height + limit))))
        bar:SetMinMaxValues(0, limit)
        scrollTo(sf:GetVerticalScroll())
        bar:SetValue(sf:GetVerticalScroll())
        bar:Show()
    end
    local function wheel(_, delta)
        scrollTo(sf:GetVerticalScroll() - delta * 42)
    end
    bar:SetScript("OnValueChanged", function(_, value) scrollTo(value) end)
    sf:SetScript("OnVerticalScroll", function(_, offset)
        if math.abs(bar:GetValue() - offset) > 0.5 then bar:SetValue(offset) end
    end)
    sf:SetScript("OnScrollRangeChanged", refresh)
    sf:SetScript("OnSizeChanged", refresh)
    sf:SetScript("OnShow", refresh)
    sf:EnableMouseWheel(true)
    sf:SetScript("OnMouseWheel", wheel)
    bar:EnableMouseWheel(true)
    bar:SetScript("OnMouseWheel", wheel)
    return sf
end
