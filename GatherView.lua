-- 升级追踪与专业页共用布局。图标和名称作为一个整体换行。
local _, IL = ...
local G = IL.Gather
local dark  = {red={1,.46,.46}, orange={1,.62,.28}, yellow={1,.89,.42}, green={.38,.86,.54}, gray={.69,.71,.75}}
local light = {red={.68,.12,.16}, orange={.6,.25,0}, yellow={.46,.35,0}, green={.04,.4,.22}, gray={.33,.37,.42}}

local function tint(color, palette)
    return (palette.light and light or dark)[color]
end

local function colored(text, color, palette)
    return "|cff" .. IL.ColorHex(tint(color, palette)) .. text .. "|r"
end

function G.Legend()
    local p = IL.Palette()
    return colored("红色", "red", p) .. " 点数不足    " .. colored("橙", "orange", p)
        .. " / " .. colored("黄", "yellow", p) .. " / " .. colored("绿", "green", p)
        .. " 升点机会依次降低    " .. colored("灰色", "gray", p) .. " 可采集，通常不升点"
end

function G.LeatherLabel(items, points)
    local parts = {}
    for _, item in ipairs(items) do
        local color = points and G.LeatherDifficulty(points, item.skill)
        local name = color and colored(item.name, color, IL.Palette()) or item.name
        parts[#parts+1] = "|T" .. item.icon .. ":13:13:0:0|t " .. name
    end
    return table.concat(parts, "   ")
end

local function tag(view, text, icon, size, rgb, alpha)
    view.used = view.used + 1
    local t = view[view.used]
    if not t then
        t = {label=IL.Text(view.frame, 11), icon=view.frame:CreateTexture(nil, "ARTWORK")}
        t.icon:SetTexCoord(.07,.93,.07,.93)
        t.label:SetWordWrap(false)
        view[view.used] = t
    end
    local height = math.ceil(size + 3)
    local pad = icon and height + 4 or 0
    if icon then
        t.icon:SetTexture(icon)
        t.icon:SetSize(height, height)
        t.icon:SetAlpha(alpha or 1)
        t.icon:Show()
    else
        t.icon:Hide()
    end
    IL.SetFont(t.label, size, view.flags)
    t.label:SetText(text)
    t.label:SetTextColor(rgb[1],rgb[2],rgb[3])
    t.label:Show()
    t.pad, t.w, t.h = pad, pad + math.ceil(t.label:GetStringWidth()), math.max(height, t.label:GetStringHeight())
    return t
end

local function place(view, t, x, y)
    if t.pad > 0 then
        t.icon:ClearAllPoints()
        t.icon:SetPoint("LEFT", view.frame, "TOPLEFT", x, y - t.h/2)
    end
    t.label:ClearAllPoints()
    t.label:SetPoint("LEFT", view.frame, "TOPLEFT", x+t.pad, y - t.h/2)
end

local function summary(row, showMap)
    local zone = showMap and row.zone and (row.zone .. "   ") or ""
    if row.maxMob then
        if row.reference then zone = "皮料参考   " end
        return zone .. "可剥至 " .. row.maxMob .. " 级"
    end
    if not row.mapID then return "正在定位" end
    if #row.items == 0 then return zone .. "暂无采集记录" end
    return zone .. "可采 " .. row.available .. "/" .. #row.items
end

local function layout(view, rows, scale, routeHigh)
    local width, p = view.frame:GetWidth(), IL.Palette()
    if rows == view.rows and width == view.width and p == view.palette and scale == view.scale and routeHigh == view.routeHigh then
        return view.height
    end
    view.rows, view.width, view.palette, view.scale = rows, width, p, scale
    view.routeHigh = routeHigh
    view.flags = (view.detail or p.light) and "" or "OUTLINE"
    view.used = 0
    local y = 0
    for i, row in ipairs(rows) do
        if i > 1 then y = y - 4 end
        local s = row.skill
        local bonus = s.bonus ~= 0 and string.format(" (%+d)", s.bonus) or ""
        local header = tag(view, s.name .. "  " .. s.skill .. "/" .. s.max .. bonus, s.icon, 12*scale, p.ink)
        local warning = row.maxMob and routeHigh and routeHigh > row.maxMob
        local note = summary(row, not view.detail and i == 1)
        local hint = tag(view, note, nil, 11*scale, warning and tint("orange", p) or p.muted)
        place(view, header, 0, y)
        if header.w + 8 + hint.w > width then y = y - header.h - 2 end
        place(view, hint, width-hint.w, y)
        y = y - math.max(header.h, hint.h) - 4
        local x, h = 0, 0
        for _, entry in ipairs(row.items) do
            local data, locked = entry.data, entry.color == "red"
            local need = (view.detail or locked) and (" " .. data.skill) or ""
            local t = tag(view, data.name .. need, data.icon,
                11*scale, tint(entry.color, p), locked and .65 or 1)
            if x > 0 and x+t.w > width then x, y, h = 0, y-h-3, 0 end
            place(view, t, x, y)
            x, h = x+t.w+(view.detail and 17 or 10), math.max(h, t.h)
        end
        if h > 0 then y = y - h - 5 end
    end
    for i=view.used+1,#view do
        view[i].label:Hide()
        view[i].icon:Hide()
    end
    view.height = -y
    view.frame:SetHeight(math.max(1, view.height))
    return view.height
end

function G.CreateView(parent, width, detail)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(width, 1)
    return {frame=frame, detail=detail, Layout=layout}
end
