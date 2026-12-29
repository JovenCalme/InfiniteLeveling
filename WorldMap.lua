-- InfiniteLeveling / WorldMap.lua
-- 大地图增强:底部菜单 + 当前路线刷怪点 + 当前目标醒目大标记.
--
-- 原生地图使用地图坐标或 HBD 投影，OpenMap 拼接模式优先使用其世界坐标。
-- 图钉挂在地图画布上，反向缩放保持屏幕尺寸不变。

local addonName, IL = ...

IL.WorldMap = {}
local WM = IL.WorldMap

local HBD = LibStub("HereBeDragons-2.0")
local HBDPins = LibStub("HereBeDragons-Pins-2.0")

local TEX_RING = "Interface\\AddOns\\InfiniteLeveling\\Media\\pin_ring"
local TEX_GLOW = "Interface\\AddOns\\InfiniteLeveling\\Media\\pin_glow"

local infoBar, zoneList, campList
local mapPaused, reopenZoneList
local lastMapID = nil
local enabled = true
local showMobs = true
local stepPins = {}      -- 路线步骤图钉
local miniPins = {}      -- 小地图图钉(独立 frame)
local focusPin
local focusTicker
local refreshTicker
local campSig
local campPins
local mobPin              -- 玩家在"本段可打怪"里点选的那只怪(专属金色图钉)
local spawnPins, spawnPinCount = {}, 0
local preview, returnPanel
local pendingMobMap       -- 点选时地图没开:记下怪在图几,下次打开直接切过去

local function AutoFocusEnabled()
    return not (IL.DB and IL.DB.autoMapFocus == false)
end

local function Notify(msg)
    print("|cff8fbad1[纯打怪升级]|r " .. tostring(msg))
end

local function Canvas()
    local wmf = WorldMapFrame
    if not wmf then return nil end
    local ok, c = pcall(function() return wmf:GetCanvas() end)
    if ok and c and c.GetWidth then return c end
    return nil
end

local function HostMapID()
    local wmf = WorldMapFrame
    if not wmf or not wmf.GetMapID then return nil end
    local ok, id = pcall(wmf.GetMapID, wmf)
    if ok and type(id) == "number" and id > 0 then return id end
    return nil
end

-- ============================================================
-- 玩家当前所在地图 / 是否在主城·副本·旅店这类"不该被拉走"的地方
--   问题:以前只要打开 M 就强制切到刷怪地图,人在主城想看拍卖行/银行位置时
--         也会被拽到贫瘠之地,很烦.现在城里/副本里按 M 一律保留本地图.
-- ============================================================
-- 无限服主城和野外都使用 Zone 类型，先按主城地图 ID 判断，再匹配城镇名称。
local CAPITAL_MAPS = IL.Data and IL.Data.Load("Travel-Capitals") or {}
local CITY_ZONES = {
    ["暴风城"] = true, ["铁炉堡"] = true, ["达纳苏斯"] = true, ["埃索达"] = true,
    ["奥格瑞玛"] = true, ["雷霆崖"] = true, ["幽暗城"] = true, ["银月城"] = true,
    ["沙塔斯城"] = true, ["达拉然"] = true, ["藏宝海湾"] = true, ["加基森"] = true,
    ["永望镇"] = true, ["棘齿城"] = true, ["塞拉摩"] = true, ["斯通纳德"] = true,
    ["夜色镇"] = true, ["湖畔镇"] = true, ["米奈希尔港"] = true, ["奥伯丁"] = true,
    ["十字路口"] = true, ["碎石怪"] = false,
}

-- 玩家所在地图 ID(优先 C_Map,再退回 UnitPosition/GetMapInfo 猜)
local function PlayerMapID()
    if C_Map and C_Map.GetBestMapForUnit then
        local ok, id = pcall(C_Map.GetBestMapForUnit, "player")
        if ok and type(id) == "number" and id > 0 then return id end
    end
    if UnitMapID then
        local ok, id = pcall(UnitMapID, "player")
        if ok and type(id) == "number" and id > 0 then return id end
    end
    return nil
end

-- 返回 "city" / "instance" / nil(野外)
function WM.PlayerArea()
    -- 副本/战场/竞技场:不要切图,让玩家看副本位置
    local inInstance, instType = false, nil
    if IsInInstance then
        local ok, a, b = pcall(IsInInstance)
        if ok then inInstance, instType = a, b end
    end
    if inInstance then return "instance", instType end

    local id = PlayerMapID()
    if id and CAPITAL_MAPS[id] then return "city" end
    if id and C_Map and C_Map.GetMapInfo then
        local ok, info = pcall(C_Map.GetMapInfo, id)
        if ok and type(info) == "table" then
            local t = info.mapType
            if t == "city" or t == "cradle" or CITY_ZONES[info.name] then return "city" end
        end
    end

    local zone = GetZoneText and GetZoneText() or nil
    if zone and CITY_ZONES[zone] then return "city" end
    local sub = GetSubZoneText and GetSubZoneText() or nil
    if sub and CITY_ZONES[sub] then return "city" end
    return nil
end

-- 主城地图:优先按区域名查硬编码表(比 GetBestMapForUnit 更准,不会被落到父图上),
-- 查不到才退回玩家所在地图.
local function HomeMapID()
    local zone = GetZoneText and GetZoneText() or nil
    if zone and IL.Nav and IL.Nav.ResolveMapID then
        local id = IL.Nav.ResolveMapID(zone)
        if id then return id end
    end
    return PlayerMapID()
end

-- 原生地图的探索遮罩、任务和单位图层都可能高于旧的固定层级。
-- 图钉仍挂在滚动画布上，随地图区域裁切。
local function PinLevel(canvas)
    local map = WorldMapFrame
    local manager = map.GetPinFrameLevelsManager and map:GetPinFrameLevelsManager()
    local top = manager and manager.GetValidFrameLevel and manager:GetValidFrameLevel("PIN_FRAME_LEVEL_TOPMOST")
    if type(top) ~= "number" then top = 3000 end
    local api = _G.OpenMapAPI
    if type(api) == "table" and api.IsStitched and api.ArtTopLevel then
        local ok, stitched = pcall(api.IsStitched)
        if ok and stitched then
            local valid, artTop = pcall(api.ArtTopLevel)
            if valid and type(artTop) == "number" then top = math.max(top, artTop) end
        end
    end
    return math.max(top, canvas:GetFrameLevel()) + 1
end

-- 画布坐标 -> 画布像素定位（与 DungeonsForever 同款算法）
local function PlaceOnCanvas(pin, cx, cy)
    local canvas = Canvas()
    if not canvas then return false end
    local cw, ch = canvas:GetWidth(), canvas:GetHeight()
    if not cw or cw <= 1 or not ch or ch <= 1 then return false end
    local cs = canvas:GetScale() or 1
    local s = (cs > 0) and (1 / cs) or 1
    if pin:GetParent() ~= canvas then
        pin:SetParent(canvas)
        pin.__p = nil
    end
    -- 即使坐标没变，切换底图或插件重排也可能改变实际层级。
    -- 第三方任务图标使用 HIGH，单纯提高 MEDIUM 内的层级仍会盖住等级。
    local strata = canvas:GetFrameStrata()
    if strata == "MEDIUM" or strata == "LOW" or strata == "BACKGROUND" then strata = "HIGH" end
    if pin:GetFrameStrata() ~= strata then pin:SetFrameStrata(strata) end
    local level = PinLevel(canvas) + (pin.pinIndex or 0)
    if pin:GetFrameLevel() ~= level then
        -- 固定层级时客户端会忽略 SetFrameLevel，必须先解锁再设置。
        if pin.SetFixedFrameLevel then pin:SetFixedFrameLevel(false) end
        pin:SetFrameLevel(level)
        if pin.SetFixedFrameLevel then pin:SetFixedFrameLevel(true) end
    end
    if pin.__p == canvas and pin.cx == cx and pin.cy == cy and pin.__s == s
        and pin.__cw == cw and pin.__ch == ch then
        return true
    end
    pin.__p, pin.__cw, pin.__ch = canvas, cw, ch
    pin.cx, pin.cy, pin.__s = cx, cy, s
    pin:SetScale(s)
    pin:ClearAllPoints()
    pin:SetPoint("CENTER", canvas, "TOPLEFT", cw * cx / s, -ch * cy / s)
    return true
end

local function RelayoutPins()
    if IL.instancePaused or mapPaused then return end
    for _, p in ipairs(stepPins) do
        if p.cx then PlaceOnCanvas(p, p.cx, p.cy) end
    end
    if focusPin and focusPin.cx then PlaceOnCanvas(focusPin, focusPin.cx, focusPin.cy) end
    if mobPin and mobPin.cx then PlaceOnCanvas(mobPin, mobPin.cx, mobPin.cy) end
    for i = 1, spawnPinCount do
        local pin = spawnPins[i]
        PlaceOnCanvas(pin, pin.cx, pin.cy)
    end
    for _, p in ipairs(campPins) do
        if p.cx then PlaceOnCanvas(p, p.cx, p.cy) end
    end
end

-- (uiMapID, 0-100 坐标) -> 当前画布坐标 (0-1,可能超出 0..1)
function WM.ToCanvas(x, y, mapID)
    local host = HostMapID()
    if not host or not mapID then return nil end
    if host == mapID then return x / 100, y / 100 end

    -- 1) OpenMap 拼接地图:地图坐标 -> 世界(拼接) -> 当前显示图
    local api = _G.OpenMapAPI
    local stitched = false
    if type(api) == "table" and api.IsStitched then
        local ok, value = pcall(api.IsStitched); stitched = ok and value == true
    end
    if stitched and api.WorldFromMap and api.MapFromWorld then
        local ok, u, v = pcall(api.WorldFromMap, mapID, x / 100, y / 100)
        if ok and type(u) == "number" and type(v) == "number" then
            local ok2, cx, cy = pcall(api.MapFromWorld, host, u, v)
            if ok2 and type(cx) == "number" and type(cy) == "number" then
                return cx, cy
            end
        end
    end

    -- 2) 兜底:HereBeDragons 世界坐标
    if HBD and HBD.GetWorldCoordinatesFromZone then
        local wx, wy, inst = HBD:GetWorldCoordinatesFromZone(x / 100, y / 100, mapID)
        if wx and inst and HBD.GetZoneCoordinatesFromWorldInstance then
            local ok3, cx, cy = pcall(HBD.GetZoneCoordinatesFromWorldInstance,
                HBD, wx, wy, inst, host)
            if ok3 and type(cx) == "number" and type(cy) == "number" then
                return cx, cy
            end
        end
    end
    return nil
end

-- ============================================================
-- 菜单跟随地图视口，不占用顶部路径和右侧任务栏，也不随地图缩放。
local MENU_LEFT, MENU_RIGHT, MENU_BUTTON = 40, 330, 68

local function PositionMapList(list, maxHeight)
    if not list or (list == zoneList and IL.DB and IL.DB.zoneListPos) then return end
    local view = WorldMapFrame and WorldMapFrame.ScrollContainer
    list:ClearAllPoints()
    if infoBar and infoBar:IsVisible() and view then
        local ratio = view:GetEffectiveScale() / UIParent:GetEffectiveScale()
        local room = (view:GetHeight() - (infoBar.offsetY or 8) - 36) * ratio
        local scale = math.min(1, (view:GetWidth() - MENU_LEFT - 10) * ratio / list:GetWidth(),
            room / math.min(350, maxHeight))
        if scale > 0 then
            list:SetScale(scale)
            list:SetHeight(math.min(maxHeight, room / scale))
            list:SetPoint("BOTTOMLEFT", infoBar, "TOPLEFT", 0, 6)
            return
        end
    end
    list:SetScale(1)
    list:SetHeight(maxHeight)
    list:SetPoint("CENTER", UIParent, "CENTER")
end

local difficulty = {gray="过低", green="偏低", yellow="适合", orange="偏高", red="过高"}
local difficultyHex = {gray="b1b6bf", green="8ee6a0", yellow="ffed73", orange="ffac59", red="ff9199"}

local function UpdateInfoBar(mapID)
    if not infoBar or not IL.ZoneData then return end
    local view, txt = infoBar.view, infoBar.text
    local ZD = IL.ZoneData
    local name = mapID and ZD.GetName(mapID) or ""
    local lo, hi
    if mapID then lo, hi = ZD.GetLevel(mapID) end
    local detail, levels = "", ""
    if lo and hi then
        levels = string.format("  %d-%d级", lo, hi)
        local level = IL.PlayerLevel and IL.PlayerLevel()
        local color = ZD.ZoneDifficulty and ZD.ZoneDifficulty(lo, hi, level)
        if color then
            local label = level < lo and string.format("差%d级", lo-level) or difficulty[color]
            detail = "  |cff"..difficultyHex[color]..label.."|r"
        end
    end
    local camps = mapID and ZD.GetCamps and ZD.GetCamps(mapID)
    if campList and campList.mapID ~= mapID then campList:Hide() end
    local buttonsWidth = MENU_BUTTON
    if camps and #camps > 0 then
        infoBar.campBtn:SetText(#camps .. "处营地")
        infoBar.campBtn:Show()
        buttonsWidth = MENU_BUTTON * 2 + 1
    else
        infoBar.campBtn:Hide()
    end

    -- 左侧避开缩放手柄和图层按钮，右侧始终为鼠标、玩家两块坐标留空。
    local available = view:GetWidth() - MENU_LEFT - MENU_RIGHT
    local y = available < buttonsWidth and 38 or 8
    if infoBar.offsetY ~= y then
        infoBar.offsetY = y
        infoBar:ClearAllPoints()
        infoBar:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", MENU_LEFT, y)
    end
    local width = buttonsWidth
    txt:Hide()
    if name ~= "" then
        for _,value in ipairs({name..levels..detail, name..levels, name}) do
            txt:SetText(value)
            local need = math.ceil(txt:GetStringWidth()) + buttonsWidth + 20
            if need <= available then
                width = need
                txt:Show()
                break
            end
        end
    end
    infoBar:SetWidth(width)
    if campList and campList:IsShown() then PositionMapList(campList, campList.maxHeight) end
    if zoneList and zoneList:IsShown() then PositionMapList(zoneList, zoneList.maxHeight) end
end

local function MenuButton(text, action)
    local btn = CreateFrame("Button", nil, infoBar)
    btn:SetSize(MENU_BUTTON, 23)
    local label = IL.Text(btn, 12)
    btn:SetFontString(label)
    label:SetPoint("CENTER")
    label:SetTextColor(1, 0.82, 0.16)
    btn:SetText(text)
    local tint = btn:CreateTexture(nil, "BACKGROUND")
    tint:SetAllPoints()
    tint:SetColorTexture(1, 0.75, 0.15, 0.12)
    local hover = btn:CreateTexture(nil, "HIGHLIGHT")
    hover:SetAllPoints()
    hover:SetColorTexture(1, 0.8, 0.25, 0.18)
    btn:SetScript("OnClick", action)
    return btn
end

local function BuildInfoBar()
    if IL.instancePaused or mapPaused or infoBar or not WorldMapFrame then return end
    local view = WorldMapFrame.ScrollContainer or WorldMapFrame
    infoBar = CreateFrame("Frame", "IL_WorldMapInfoBar", WorldMapFrame)
    infoBar.view = view
    infoBar:SetSize(MENU_BUTTON, 23)
    infoBar:SetFrameStrata("HIGH")
    local bg = infoBar:CreateTexture(nil, "BACKGROUND")
    bg:SetColorTexture(0.035, 0.031, 0.026, 0.89)
    bg:SetAllPoints()
    local txt = IL.Text(infoBar, 12)
    txt:SetPoint("LEFT", infoBar, "LEFT", 10, 0)
    txt:SetJustifyH("LEFT")
    txt:SetWordWrap(false)
    txt:SetTextColor(0.96, 0.95, 0.91)
    infoBar.text = txt

    infoBar.zoneBtn = MenuButton("全部地图", function() WM.ShowZoneList() end)
    infoBar.zoneBtn:SetPoint("RIGHT", infoBar, "RIGHT")
    infoBar.campBtn = MenuButton("营地", function() WM.ShowCampList() end)
    infoBar.campBtn:SetPoint("RIGHT", infoBar.zoneBtn, "LEFT", -1, 0)
    view:HookScript("OnSizeChanged", function()
        if infoBar:IsVisible() then UpdateInfoBar(HostMapID()) end
    end)
    UpdateInfoBar(HostMapID())
end

-- ============================================================
-- 图钉:金色圆环 + 深色圆心 + 数字
-- ============================================================
-- 图钉上写的字:用"这一段路线打几级"(如 8-12),而不是步骤号 1/2/3
--   作者要求:点路线切大地图时,看圈里的等级就知道这个点该几级来
local function BandLabel(seg)
    local lo, hi = tonumber(seg and seg.minL), tonumber(seg and seg.maxL)
    if not lo or not hi then return "?" end
    if lo == hi then return tostring(lo) end
    return string.format("%d-%d", lo, hi)
end

local function NewPin(size, glowSize, tint, text)
    local f = CreateFrame("Button", nil, UIParent)
    f:SetSize(size, size)
    f:Hide()

    local glow = f:CreateTexture(nil, "BACKGROUND", nil, -2)
    glow:SetTexture(TEX_GLOW)
    glow:SetBlendMode("ADD")
    glow:SetVertexColor(tint[1], tint[2], tint[3], 0.55)
    glow:SetPoint("CENTER", f, "CENTER", 0, 0)
    glow:SetSize(glowSize, glowSize)
    f.glow = glow

    local ring = f:CreateTexture(nil, "ARTWORK")
    ring:SetTexture(TEX_RING)
    ring:SetAllPoints(f)
    ring:SetVertexColor(tint[1], tint[2], tint[3], 1)
    f.ring = ring

    if text then
        local t = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        t:SetPoint("CENTER", f, "CENTER", 0, 0)
        t:SetJustifyH("CENTER")
        t:SetJustifyV("MIDDLE")
        t:SetTextColor(IL.Theme.title[1], IL.Theme.title[2], IL.Theme.title[3], 1)
        t:SetShadowColor(0, 0, 0, 1)
        t:SetShadowOffset(1, -1)
        t:SetText(text)
        f.label = t
        -- "8-12" 比单个数字长,字号调小一点才塞得进圈里
        if tostring(text):len() > 1 then
            local okF, font, _, flags = pcall(t.GetFont, t)
            if okF and font then pcall(t.SetFont, t, font, 10, flags or "") end
        end
    end

    f:SetScript("OnEnter", function(self)
        self.glow:SetAlpha(1)
        if IL.TipOK() then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:ClearLines()
            local T = IL.Theme
            GameTooltip:AddLine(self.tipTitle or "刷怪点", T.title[1], T.title[2], T.title[3])
            if self.tipBody then GameTooltip:AddLine(self.tipBody, T.text[1], T.text[2], T.text[3]) end
            if self.tipHint then GameTooltip:AddLine(self.tipHint, T.dim[1], T.dim[2], T.dim[3]) end
            GameTooltip:Show()
        end
    end)
    f:SetScript("OnLeave", function(self)
        self.glow:SetAlpha(0.55)
        if IL.TipOK() then GameTooltip:Hide() end
    end)
    return f
end

local function ClearWorldStepPins()
    for _, p in ipairs(stepPins) do p:Hide(); p:SetParent(nil) end
    wipe(stepPins)
end

local function ClearStepPins()
    ClearWorldStepPins()
    for _, p in ipairs(miniPins) do
        HBDPins:RemoveMinimapIcon("IL_MiniRoutes", p)
        p:Hide(); p:SetParent(nil)
    end
    wipe(miniPins)
end

local function ClearFocusPin()
    if focusTicker then focusTicker:Cancel(); focusTicker = nil end
    if focusPin then
        focusPin:Hide()
        focusPin:SetParent(nil)
        focusPin = nil
    end
end

-- 当前路线段的 3 个点 + 当前目标
local pinSig = nil

-- 外部(点选怪/换路线)让图钉失效:下次 RefreshPins 一定重画
function WM.InvalidatePins()
    pinSig = nil
end

local function RefreshPins()
    if IL.instancePaused or mapPaused then return end
    local canvas = Canvas()
    if not canvas or (canvas:GetWidth() or 0) <= 1 or (canvas:GetHeight() or 0) <= 1 then return end
    if IL.Nav and IL.Nav.IsMarksHidden and IL.Nav.IsMarksHidden() then
        if #stepPins > 0 then ClearStepPins() end
        pinSig = nil
        return
    end
    if not enabled or not showMobs or not WorldMapFrame or not WorldMapFrame:IsShown() then
        if #stepPins > 0 then ClearStepPins() end
        pinSig = nil
        return
    end
    local seg = IL.UI and IL.UI.CurrentSeg and IL.UI.CurrentSeg() or nil
    if not seg or type(seg.steps) ~= "table" then
        if #stepPins > 0 then ClearStepPins() end
        pinSig = nil
        return
    end
    local faction = IL.DB and IL.DB.faction
    local autoStep = IL.Nav and IL.Nav.GetAutoStep and IL.Nav.GetAutoStep() or nil
    local segKey = (IL.Core.GetSegKey and IL.Core.GetSegKey(seg)) or "?"
    local keys = {tostring(HostMapID()), segKey, tostring(autoStep)}
    local points = {}
    for i = 1, math.min(#seg.steps, 4) do
        local p = IL.Nav.GetPoint(seg, i, faction)
        if p and p.mapID and type(p.x) == "number" and type(p.y) == "number" then
            points[i] = p
            keys[#keys + 1] = table.concat({i, p.mapID, p.x, p.y, p.name or ""}, ":")
        end
    end
    local sig = table.concat(keys, "|")
    if sig == pinSig and #stepPins > 0 then
        RelayoutPins()          -- 只是平移/缩放变化,重新定位即可,避免闪烁
        return
    end
    pinSig = sig
    ClearStepPins()

    for i = 1, math.min(#seg.steps, 4) do
        local p = points[i]
        if p then
            local cx, cy = WM.ToCanvas(p.x, p.y, p.mapID)
            if cx and cx > -0.6 and cx < 1.6 and cy > -0.6 and cy < 1.6 then
                local isCur = (autoStep == i)
                local bandTxt = BandLabel(seg)
                local pin = NewPin(isCur and 36 or 30, isCur and 58 or 46,
                    isCur and { 0.40, 0.95, 0.86 } or { 0.55, 0.85, 1 }, bandTxt)
                pin.pinIndex = i
                pin.tipTitle = string.format("%d. %s", i, IL.Clean(p.name or ("怪点" .. i)))
                pin.tipBody = IL.Clean(string.format("%s  坐标 %.1f, %.1f",
                    IL.Nav.GetStepMapName(seg, i, faction) or "?", p.x, p.y))
                pin.tipHint = "点击导航到这里"
                local idx = i
                pin:SetScript("OnClick", function()
                    IL.Nav.GoToStep(seg, idx)
                end)
                if PlaceOnCanvas(pin, cx, cy) then
                    pin:Show()
                    stepPins[#stepPins + 1] = pin
                end

                -- 小地图也标一个(HBD 小地图图钉在原生小地图上是准的)
                -- 小地图图钉只有 18px,塞不下 8-12,只写起始等级
                local mp = NewPin(18, 0, isCur and { 0.40, 0.95, 0.86 } or { 0.55, 0.85, 1 },
                    tostring(tonumber(seg.minL) or "?"))
                mp.glow:Hide()
                mp.tipTitle = pin.tipTitle
                mp.tipBody = pin.tipBody
                if HBDPins:AddMinimapIconMap("IL_MiniRoutes", mp, p.mapID,
                        p.x / 100, p.y / 100, true, false) then
                    miniPins[#miniPins + 1] = mp
                else
                    mp:Hide()
                end
            end
        end
    end
end

-- 当前目标:青绿色圆环 + 光晕 + 名称标签
local function MakeFocusPin(focus)
    -- 用户要求:大地图只显示"圆圈 + 等级段",不要骷髅图标.
    -- 等级段取焦点所属路线段(手动点的怪/营地 focus.seg 为空 -> 只画圈,不写字)
    local band = (focus.seg and BandLabel(focus.seg)) or ""
    if band == "" then band = nil end
    local f = NewPin(56, 96, { 0.35, 0.92, 0.88 }, band)
    f.pinIndex = 20

    local label = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    label:SetPoint("BOTTOM", f, "TOP", 0, 2)
    label:SetTextColor(IL.Theme.accent[1], IL.Theme.accent[2], IL.Theme.accent[3], 1)
    label:SetShadowColor(0, 0, 0, 1)
    label:SetShadowOffset(2, -2)
    label:SetText(IL.Clean(focus.name or "当前刷怪点"))
    f.nameLabel = label

    f.tipTitle = ">> 当前刷怪点 <<"
    f.tipBody = IL.Clean(string.format("%s  坐标 %.1f, %.1f", focus.name or "?", focus.x, focus.y))
    f.tipHint = "跟着屏幕上的箭头跑过来"

    local phase = 0
    focusTicker = C_Timer.NewTicker(0.06, function()
        if not f or not f:IsShown() then return end
        phase = phase + 0.06
        local a = 0.55 + 0.35 * (0.5 + 0.5 * math.sin(phase * 4))
        f.glow:SetAlpha(a)
        local s = 1 + 0.08 * math.sin(phase * 4)
        f.glow:SetSize(96 * s, 96 * s)
        f.ring:SetVertexColor(0.35, 0.92 + 0.08 * math.sin(phase * 4), 0.88, 1)
    end)
    return f
end

local focusPinKey = nil

local function RefreshFocusPin()
    if IL.instancePaused or mapPaused then return end
    local focus = IL.Nav and IL.Nav.GetFocus and IL.Nav.GetFocus()
    if not focus or not focus.mapID or not showMobs then
        ClearFocusPin()
        focusPinKey = nil
        return
    end
    if not WorldMapFrame or not WorldMapFrame:IsShown() then return end
    local cx, cy = WM.ToCanvas(focus.x, focus.y, focus.mapID)
    if not cx then ClearFocusPin(); return end
    -- 同一个导航点:只挪位置,不重建 —— 之前每次地图平移/缩放都重新
    -- 建 frame + 纹理 + 0.06s 动画 ticker,会一直堆对象和闭包
    local fkey = string.format("%s|%.2f|%.2f", tostring(focus.mapID), focus.x, focus.y)
    if focusPin and focusPinKey == fkey then
        if focusPin.nameLabel then
            pcall(function() focusPin.nameLabel:SetText(IL.Clean(focus.name or "当前刷怪点")) end)
        end
        if focusPin.label then
            local band = (focus.seg and BandLabel(focus.seg)) or ""
            pcall(function() focusPin.label:SetText(band) end)
        end
        focusPin.tipBody = IL.Clean(string.format("%s  坐标 %.1f, %.1f",
            focus.name or "?", focus.x, focus.y))
        if PlaceOnCanvas(focusPin, cx, cy) then focusPin:Show() else focusPin:Hide() end
        return
    end
    ClearFocusPin()
    focusPin = MakeFocusPin(focus)
    focusPinKey = fkey
    if PlaceOnCanvas(focusPin, cx, cy) then
        focusPin:Show()
    end
end

-- ============================================================
-- "我要打这只怪":玩家在"本段可打怪"里点选后,大地图上标一个专属金色图钉
--   和路线图钉分开 —— 路线图钉表示路线点,这个表示"你当前选中的怪"
-- ============================================================
local mobPinKey = nil

local function ClearMobPin()
    for i = 1, spawnPinCount do
        local pin = spawnPins[i]
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(pin) then GameTooltip:Hide() end
        pin:Hide()
        pin.point = nil
    end
    spawnPinCount = 0
    if mobPin then
        pcall(function() mobPin:Hide() end)
        if mobPin.glow then pcall(function() mobPin.glow:Hide() end) end
        -- 只 Hide 不够:旧图钉还挂在画布下,反复点选/切图会不停堆隐藏 frame
        pcall(function() mobPin:SetParent(nil) end)
    end
    mobPin = nil
    mobPinKey = nil
end

-- 当前选中的怪(带坐标才返回)
local function CurrentMobPick()
    local seg = IL.UI and IL.UI.CurrentSeg and IL.UI.CurrentSeg() or nil
    if not seg then return nil end
    local key = IL.Core.MobPickKey(seg)
    if not key then return nil end
    local pick = IL.DB and IL.DB.mobPick and IL.DB.mobPick[key] or nil
    if pick and pick ~= "" then
        local mp = IL.Core.GetMobPoint and IL.Core.GetMobPoint(seg, pick)
        if mp and mp.x and mp.y and not mp.noPos then return mp, pick, true end
        return nil
    end
    local target = IL.Efficiency and IL.Efficiency.Get(seg)
    if target and IL.Nav.CanGuideMob(target.hi, seg, target.mapID, target.npcID) then
        return target, IL.MobDisplayName(target.name, target.clientName)
    end
end

local function NavigateMobPin(self)
    if self.point and not (InCombatLockdown and InCombatLockdown()) then
        IL.Nav.GoToCamp(IL.UI.CurrentSeg(), self.point)
    end
end

local function ShowSpawnPins(mp, title, spawns)
    if not spawns or #spawns == 0 or (#spawns == 2 and spawns[1] == mp.x and spawns[2] == mp.y) then return end
    -- 只为当前选中的怪加载图钉。切换时复用按钮，避免地图画布累积隐藏框体。
    for i = 1, #spawns - 1, 2 do
        local x, y = spawns[i], spawns[i + 1]
        local index = spawnPinCount + 1
        local pin = spawnPins[index]
        if not pin then
            pin = CreateFrame("Button", nil, Canvas())
            pin:SetSize(7, 7)
            pin.pinIndex = 8
            local mark = pin:CreateTexture(nil, "ARTWORK")
            mark:SetAllPoints()
            mark:SetColorTexture(1, .82, .30, .85)
            pin:SetScript("OnEnter", function(self)
                if not IL.TipOK() then return end
                local p = self.point
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                GameTooltip:AddLine(p.name)
                GameTooltip:AddLine(string.format("刷点 %.1f, %.1f", p.x, p.y))
                GameTooltip:Show()
            end)
            pin:SetScript("OnLeave", function()
                if IL.TipOK() then GameTooltip:Hide() end
            end)
            pin:SetScript("OnClick", NavigateMobPin)
            spawnPins[index] = pin
        end
        if PlaceOnCanvas(pin, x / 100, y / 100) then
            pin.point = { mapID = mp.mapID, x = x, y = y, name = title,
                mobRoute = true, mobHi = mp.hi, npcID = mp.npcID, keepWaypoint = true }
            pin:Show()
            spawnPinCount = index
        end
    end
end

function WM.RefreshMobPin()
    if IL.instancePaused or mapPaused then return end
    local shown = WorldMapFrame and WorldMapFrame:IsShown()
    if not showMobs or not shown then
        ClearMobPin()
        return
    end
    local mp, pick, showSpawns
    if preview then
        mp, pick = preview, preview.name
        showSpawns = true
    else
        mp, pick, showSpawns = CurrentMobPick()
    end
    if not mp or not IL.Nav.CanGuideMob(mp.hi, nil, mp.mapID, mp.npcID) then
        ClearMobPin()
        return
    end
    local canvas = Canvas()
    if not canvas or (canvas:GetWidth() or 0) <= 1 or (canvas:GetHeight() or 0) <= 1 then return end
    local cx, cy = WM.ToCanvas(mp.x, mp.y, mp.mapID)
    if not cx then
        ClearMobPin()
        return
    end
    local host = HostMapID()
    local spawns = showSpawns and host == mp.mapID and IL.Core.GetMobSpawns(mp)
    local personal = spawns and mp.pts and "personal:" .. table.concat(spawns, ":") or ""
    local key = table.concat({pick, mp.mapID, mp.x, mp.y, mp.npcID or "", mp.lo or "", mp.hi or "",
        host or "", tostring(showSpawns), personal}, "|")
    if mobPin and mobPinKey == key then
        if PlaceOnCanvas(mobPin, cx, cy) then mobPin:Show() else mobPin:Hide() end
        return
    end
    ClearMobPin()
    local title = IL.MobDisplayName(IL.Clean(pick), mp.clientName) .. "  " .. IL.MobLevelText(mp.lo, mp.hi)
    ShowSpawnPins(mp, title, spawns)
    mobPin = NewPin(40, 62, { 1, 0.82, 0.30 }, "!")     -- 琥珀金,比路线图钉大一圈
    mobPin.pinIndex = 10  -- 路线点之上，当前导航目标之下
    mobPin.tipTitle = title
    mobPin.tipBody = string.format("%s  坐标 %.1f, %.1f  %d 个刷点",
        IL.Clean((IL.Nav.GetMapNameByID and IL.Nav.GetMapNameByID(mp.mapID)) or "?"),
        mp.x, mp.y, mp.n or 0)
    mobPin.tipHint = "点击导航到这只怪"
    mobPin.point = { mapID = mp.mapID, x = mp.x, y = mp.y, name = title,
        mobRoute = true, mobHi = mp.hi, npcID = mp.npcID, keepWaypoint = true }
    mobPin:SetScript("OnClick", NavigateMobPin)
    mobPinKey = key
    if PlaceOnCanvas(mobPin, cx, cy) then
        mobPin:Show()
    end
end

-- 点选怪后由 Core.SetMobPick 调用:
--   地图开着 -> 立刻重画(不重画的话图钉要等下次地图事件才动,看起来像"没反应")
--   地图没开 -> 记下怪所在的图,下次按 M 自动切过去
-- 外部请求:下次打开 M 地图时切到这张图(路线页点地图按钮时用)
function WM.RequestMap(mapID)
    if IL.instancePaused or mapPaused then return end
    pendingMobMap = tonumber(mapID) or nil
end

function WM.OnMobPick()
    if IL.instancePaused or mapPaused then return end
    pinSig = nil
    local mp = CurrentMobPick()
    local shown = WorldMapFrame and WorldMapFrame:IsShown()
    if not mp then
        -- 取消选择/选到没坐标的怪:上一次的"待切图"也作废,
        -- 否则下次打开 M 还会跳到已经取消的那只怪所在的地图
        pendingMobMap = nil
        ClearMobPin()
        if shown then pcall(WM.RefreshPinsNow) end
        return
    end
    if not shown then
        pendingMobMap = mp.mapID
        return
    end
    if HostMapID() ~= mp.mapID then
        WM.SwitchToMap(mp.mapID)          -- 怪在别的图:自动切过去
        if C_Timer and C_Timer.After then
            C_Timer.After(0.25, function() pcall(WM.RefreshPinsNow) end)
        end
        return
    end
    pcall(WM.RefreshPinsNow)
end

-- ============================================================
-- 切图 / 刷新
-- ============================================================
local pendingFocusMap

function WM.PauseForInstance()
    if mapPaused then return end
    mapPaused = true
    pendingMobMap, pendingFocusMap = nil, nil
    preview, returnPanel = nil, nil
    if refreshTicker then refreshTicker:Cancel(); refreshTicker = nil end
    ClearStepPins()
    ClearFocusPin()
    ClearMobPin()
    if campList then campList:Hide() end
    if infoBar then infoBar:Hide() end
    reopenZoneList = zoneList and zoneList:IsShown()
    if reopenZoneList then zoneList:Hide() end
    pinSig, campSig = nil, nil
end

local function TrackMapPan()
    if refreshTicker then return end
    refreshTicker = C_Timer.NewTicker(0.4, function()
        if not WorldMapFrame:IsShown() then return end
        if IL.Core.IsHardcore() then
            RefreshPins()
            WM.RefreshMobPin()
        end
        RelayoutPins()
        if zoneList and zoneList:IsShown() and zoneList.playerLevel ~= IL.PlayerLevel() then
            UpdateInfoBar(HostMapID())
            zoneList.refresh(zoneList)
        end
        if campList and campList:IsShown() then
            if campList.playerLevel ~= IL.PlayerLevel() then
                campList:Hide()
                UpdateInfoBar(HostMapID())
                WM.ShowCampList()
            elseif IL.Skin then
                campList.updateSkin(campList, IL.Skin.Get())
            end
        end
    end)
end

function WM.SwitchToMap(mapID)
    if IL.instancePaused or mapPaused then return end
    if not mapID or not WorldMapFrame then return end
    if InCombatLockdown and InCombatLockdown() then
        pendingFocusMap = mapID
        return
    end
    if C_Map and C_Map.OpenWorldMap then pcall(C_Map.OpenWorldMap, mapID) end
    if WorldMapFrame.SetMapID then pcall(WorldMapFrame.SetMapID, WorldMapFrame, mapID) end
end

local regenFrame = CreateFrame("Frame")
local function EnableRegenEvent(retry)
    retry = retry or 0
    if InCombatLockdown and InCombatLockdown() then
        if retry < 3 and C_Timer and C_Timer.After then
            C_Timer.After(1, function() EnableRegenEvent(retry + 1) end)
        end
        return
    end
    pcall(function() regenFrame:RegisterEvent("PLAYER_REGEN_ENABLED") end)
end
regenFrame:SetScript("OnEvent", function(_, event)
    if event == "ADDON_LOADED" then
        C_Timer.After(5, function() EnableRegenEvent(0) end)
        return
    end
    if pendingFocusMap then
        local id = pendingFocusMap
        pendingFocusMap = nil
        WM.SwitchToMap(id)
        RefreshPins()
        RefreshFocusPin()
    end
end)
if PLAYER_LOGIN then
    EnableRegenEvent(0)
else
    pcall(function() regenFrame:RegisterEvent("ADDON_LOADED") end)
end

local function RefreshAll()
    -- 关图后到达的延迟回调不能消耗下一次打开地图的定位请求。
    if IL.instancePaused or mapPaused or not WorldMapFrame or not WorldMapFrame:IsShown() then return end
    -- 点选怪时地图没开:打开后自动切到怪所在的那张图(否则图钉画不出来)
    if pendingMobMap and not preview then
        local mid = pendingMobMap
        pendingMobMap = nil
        if mid and HostMapID() ~= mid then
            WM.SwitchToMap(mid)
            if C_Timer and C_Timer.After then
                C_Timer.After(0.25, function() pcall(WM.RefreshPinsNow) end)
            end
            return
        end
    end
    local mapID = HostMapID()
    lastMapID = mapID
    if mapID then UpdateInfoBar(mapID) end
    RefreshPins()
    RefreshFocusPin()
    pcall(WM.RefreshMobPin)
    if WM.RefreshCampPins then WM.RefreshCampPins() end
end

-- 强制重画(路线切换/标记命令调用)
function WM.ResumeAfterInstance()
    mapPaused = nil
    if reopenZoneList then zoneList.refresh(zoneList); reopenZoneList = nil end
    if not WorldMapFrame or not WorldMapFrame:IsShown() then return end
    BuildInfoBar()
    if infoBar then infoBar:Show() end
    RefreshAll()
    TrackMapPan()
end

function WM.RefreshPinsNow()
    if IL.instancePaused or mapPaused then return end
    pinSig = nil
    campSig = nil
    RefreshPins()
    RefreshFocusPin()
    pcall(WM.RefreshMobPin)
    if WM.RefreshCampPins then WM.RefreshCampPins() end
end

function WM.OnFocusChanged()
    if IL.instancePaused or mapPaused then return end
    if preview or not WorldMapFrame then return end
    if not WorldMapFrame:IsShown() then return end
    local focus = IL.Nav and IL.Nav.GetFocus and IL.Nav.GetFocus()
    if not focus then
        RefreshPins()
        RefreshFocusPin()
        return
    end
    -- 在主城/副本时不因为"焦点变了"就把地图切走
    if WM.PlayerArea() then
        RefreshPins()
        RefreshFocusPin()
        return
    end
    if HostMapID() ~= focus.mapID then
        WM.SwitchToMap(focus.mapID)
        C_Timer.After(0.2, RefreshAll)
        return
    end
    RefreshPins()
    RefreshFocusPin()
end

-- 地图模块延迟启动，登录后立即从面板打开地图也需要能返回。
local hookedMap
local function EnsureMapCloseHook()
    if WorldMapFrame == hookedMap or not WorldMapFrame.HookScript then return end
    hookedMap = WorldMapFrame
    WorldMapFrame:HookScript("OnHide", function()
        if campList then campList:Hide() end
        if preview or returnPanel then
            preview = nil
            ClearMobPin()
            local panel = returnPanel
            returnPanel = nil
            if panel then panel:Show() end
        end
        -- 只清世界画布对象;小地图图钉在关图后仍要帮玩家跑路.
        ClearWorldStepPins()
        ClearFocusPin()
        campSig = nil
        if WM.RefreshCampPins then WM.RefreshCampPins() end
    end)
end

function WM.Init()
    if not WorldMapFrame then
        C_Timer.After(2, function() WM.Init() end)
        return
    end
    EnsureMapCloseHook()
    BuildInfoBar()

    if WorldMapFrame.HookScript then
        WorldMapFrame:HookScript("OnShow", function()
            if IL.instancePaused or mapPaused then return end
            if infoBar then infoBar:Show(); UpdateInfoBar(HostMapID()) end
            if preview then return end
            -- 先把焦点补上(地图上的距离标记需要有目标),但这不代表要切图.
            -- 焦点还停在"上一条路线"时也要按当前段刷新:否则换完路线按 M 还是旧图.
            local segNow = IL.UI and IL.UI.CurrentSeg and IL.UI.CurrentSeg()
            local focus = IL.Nav and IL.Nav.GetFocus and IL.Nav.GetFocus()
            if IL.Nav and IL.Nav.SetFocusStep
                and not (IL.Nav.IsMarksHidden and IL.Nav.IsMarksHidden()) and segNow then
                -- 只在"焦点绑在另一条路线段上"时纠正:
                --   * focus.seg == nil 是玩家手动点的怪/营地(/il go、地图怪图钉、PickCamp),不许抢
                --   * 手动选图模式每次 GetActiveRoute 都会现造一张段表,必须按 GetSegKey 比,不能比表身份
                local same = false
                if focus then
                    if focus.seg == nil then
                        same = true
                    elseif IL.Core and IL.Core.GetSegKey then
                        same = (IL.Core.GetSegKey(focus.seg) == IL.Core.GetSegKey(segNow))
                    else
                        same = (focus.seg == segNow)
                    end
                end
                if not same then
                    local step = (IL.Nav.GetAutoStep and IL.Nav.GetAutoStep()) or 1
                    IL.Nav.SetFocusStep(segNow, step, IL.DB and IL.DB.faction)
                    focus = IL.Nav.GetFocus and IL.Nav.GetFocus()
                end
            end

            local area = WM.PlayerArea()
            if area then
                -- 在主城 / 副本 / 旅店:保持本地图,绝不把人拽到刷怪地图去.
                -- (以前这里是无条件切图,在暴风城想看拍卖行都会被拉到贫瘠之地)
                local home = HomeMapID()
                if home and HostMapID() ~= home then
                    WM.SwitchToMap(home)
                end
            elseif AutoFocusEnabled() and focus and focus.mapID
                and HostMapID() ~= focus.mapID then
                WM.SwitchToMap(focus.mapID)
            end
            C_Timer.After(0.12, RefreshAll)
            C_Timer.After(0.45, RefreshAll)
            TrackMapPan()
        end)
    end

    if type(WorldMapFrame.OnMapChanged) == "function" and hooksecurefunc then
        pcall(hooksecurefunc, WorldMapFrame, "OnMapChanged", function()
            C_Timer.After(0.05, RefreshAll)
        end)
    end
    -- 缩放期间只更新现有标记的反向缩放和层级，避免每帧排队重建。
    if hooksecurefunc and type(WorldMapFrame.OnCanvasScaleChanged) == "function" then
        hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", function()
            if WorldMapFrame:IsShown() then RelayoutPins() end
        end)
    end
    local api = _G.OpenMapAPI
    if type(api) == "table" and api.RegisterCallback then
        pcall(api.RegisterCallback, WM, "OpenMap_ViewChanged", function()
            if WorldMapFrame:IsShown() then RelayoutPins() end
        end)
        pcall(api.RegisterCallback, WM, "OpenMap_StitchedChanged", function()
            if WorldMapFrame:IsShown() then WM.RefreshPinsNow() end
        end)
    end

    C_Timer.After(1, function()
        BuildInfoBar()
        if WorldMapFrame:IsShown() then RefreshAll() end
    end)
end

-- ============================================================
-- 命令
-- ============================================================
function WM.ToggleMobs()
    showMobs = not showMobs
    RefreshPins()
    RefreshFocusPin()
    if WM.RefreshMobPin then pcall(WM.RefreshMobPin) end
    if lastMapID then UpdateInfoBar(lastMapID) end
    Notify("大地图刷怪点标记: " .. (showMobs and "已开启" or "已关闭"))
end

function WM.ToggleAutoFocus()
    if not IL.DB then return end
    IL.DB.autoMapFocus = (IL.DB.autoMapFocus == false) and true or false
    Notify("打开大地图自动定位到当前刷怪点: " .. (AutoFocusEnabled() and "开" or "关"))
end

local function HidePanelForMap(panel)
    EnsureMapCloseHook()
    if panel and panel:IsShown() and WorldMapFrame:IsShown() then
        returnPanel = panel
        panel:Hide()
    end
end

-- 只预览当前行的坐标，保留原来的锁定、路线和导航焦点。
function WM.OpenPreview(point)
    if IL.instancePaused or mapPaused then return end
    if InCombatLockdown and InCombatLockdown() then
        Notify("请脱战后查看刷点")
        return
    end
    if not WorldMapFrame then Notify("地图尚未加载"); return end
    preview = point
    WM.SwitchToMap(point.mapID)
    if not WorldMapFrame:IsShown() then WorldMapFrame:Show() end
    if HostMapID() ~= point.mapID then WM.SwitchToMap(point.mapID) end
    if not WorldMapFrame:IsShown() or HostMapID() ~= point.mapID then
        preview = nil
        Notify("无法打开该地图")
        return
    end
    HidePanelForMap(IL_MainFrame)
    TrackMapPan()
    RefreshAll()
    C_Timer.After(0.25, function()
        if preview == point then RefreshAll() end
    end)
end

function WM.OpenFocus(panel)
    if IL.instancePaused or mapPaused then return end
    if not WorldMapFrame then Notify("地图尚未加载"); return end
    if InCombatLockdown and InCombatLockdown() then Notify("请脱战后查看刷点"); return end
    local focus = IL.Nav and IL.Nav.GetFocus and IL.Nav.GetFocus()
    if not focus or not focus.mapID then
        Notify("还没有刷怪点: 先点一条路线的导航/标记,再试.")
        return
    end
    pendingMobMap = nil
    WM.SwitchToMap(focus.mapID)
    if not WorldMapFrame:IsShown() then WorldMapFrame:Show() end
    if HostMapID() ~= focus.mapID then WM.SwitchToMap(focus.mapID) end
    if not WorldMapFrame:IsShown() or HostMapID() ~= focus.mapID then
        Notify("无法打开该地图")
        return
    end
    HidePanelForMap(panel)
    C_Timer.After(0.25, RefreshAll)
    Notify("已定位到当前刷怪点: " .. tostring(IL.Clean(focus.name)))
end

function WM.PrintRecommend()
    local ZD = IL.ZoneData
    if not ZD then return end
    local level = (IL.PlayerLevel and IL.PlayerLevel())
        or (IL.APINum and IL.APINum(UnitLevel, "player")) or 1
    local zones = ZD.FindZonesForLevel(level, 12)
    Notify(string.format("=== 适合 %d 级的刷怪区域(按怪点数排序)===", level))
    if #zones == 0 then
        print("  |cff878f9d暂无匹配区域|r")
        return
    end
    for _, z in ipairs(zones) do
        print(string.format("  |cffadd6e6%d-%d 级 %s|r(%d 个怪物点,地图ID %d)",
            z.minL, z.maxL, z.name, z.pointCount, z.id))
    end
end

-- 诊断:核对标记换算是否正确
function WM.CheckScale()
    local mapID = HostMapID() or lastMapID
    if not mapID then
        Notify("当前未打开地图,请按 M 打开后再试 /il mapcheck")
        return
    end
    print(string.format("[纯打怪升级] 当前显示地图 ID %d(%s)",
        mapID, IL.ZoneData and IL.ZoneData.GetName(mapID) or "?"))
    print("  画布: " .. (Canvas() and "WorldMapFrame:GetCanvas() 已就绪" or "未取到"))
    local stitched = false
    if _G.OpenMapAPI and OpenMapAPI.IsStitched then
        local ok, value = pcall(OpenMapAPI.IsStitched)
        stitched = ok and value == true
    end
    print("  OpenMap 拼接: " .. (stitched and "是" or "否"))
    local seg = IL.UI and IL.UI.CurrentSeg and IL.UI.CurrentSeg()
    if seg and seg.steps then
        for i, s in ipairs(seg.steps) do
            local p = IL.Nav.GetPoint(seg, i, IL.DB and IL.DB.faction)
            if p then
                local cx, cy = WM.ToCanvas(p.x, p.y, p.mapID)
                print(string.format("  点%d %s (%d,%.0f,%.0f) -> 画布 %s",
                    i, p.mapID == mapID and "本图" or "跨图", p.mapID, p.x, p.y,
                    cx and string.format("%.3f, %.3f", cx, cy) or "换算失败"))
            end
        end
    end
    print("  标记用画布定位(与地物同比例),不依赖 HBD-Pins 世界地图投影.")
end

function WM.PrintZone(nameOrID)
    local ZD = IL.ZoneData
    if not ZD then return end
    local id = tonumber(nameOrID)
    if id and ZD.LEVELS[id] then
        local minL, maxL = ZD.GetLevel(id)
        local pts = ZD.GetPoints(id) or {}
        Notify(string.format("%s(ID %d): 推荐 %d-%d 级,%d 个怪物点",
            ZD.GetName(id) or "?", id, minL, maxL, #pts))
        return
    end
    for mapID, zname in pairs(ZD.NAMES) do
        if zname == nameOrID or string.find(zname, nameOrID, 1, true) then
            local minL, maxL = ZD.GetLevel(mapID)
            local pts = ZD.GetPoints(mapID) or {}
            if minL then
                Notify(string.format("%s(ID %d): 推荐 %d-%d 级,%d 个怪物点",
                    zname, mapID, minL, maxL, #pts))
            else
                Notify(string.format("%s(ID %d): 城镇/副本,无等级数据,%d 个点",
                    zname, mapID, #pts))
            end
            return
        end
    end
    Notify("找不到地图: " .. tostring(nameOrID))
end

-- ============================================================
-- 全地图营地图层:任何一张地图都能看到全部刷怪营地 + 怪物等级
--   颜色 = 相对你当前等级是否合适(绿=正好,黄=略高,红=太高,灰蓝=太低)
--   点击任意圆点 = 把它设为当前目标并导航(不强制走插件给的路线)
-- ============================================================
campPins = {}

local function ClearCampPins()
    for i = 1, #campPins do
        local p = campPins[i]
        p:Hide()
        p:SetParent(nil)
    end
    wipe(campPins)
end

function WM.RefreshCampPins()
    -- 这个功能已经删掉了(用户要求):原来在地图上给每个营地画一个等级色圆点
    -- (可剥=草绿,其余灰蓝/绿/黄/红),一张图几十个彩点,和 Mob Level Map 的热力图
    -- 叠在一起完全看不清路线图钉。这里只负责把以前版本画过的点清掉。
    if #campPins > 0 then ClearCampPins() end
    campSig = nil
end

-- 营地是手动导航点，不改变路线、锁定的怪物或动态学习数据。
function WM.PickCamp(mapID, camp)
    if IL.instancePaused or mapPaused or not camp or mapID ~= HostMapID() then return false end
    if InCombatLockdown and InCombatLockdown() then
        Notify("请脱战后选择营地")
        return false
    end
    local seg = IL.UI and IL.UI.CurrentSeg and IL.UI.CurrentSeg()
    local hi, npcID = camp[7] or camp[3], nil
    if IL.Core.RequiredLevelGap() > 0 then
        for _, row in ipairs(IL.ZoneData.ALL[mapID] or {}) do
            if row[3] == camp[5] then
                if npcID then npcID = nil; break end
                npcID = row[7]
                hi = math.max(hi, row[2])
            end
        end
        if not npcID or not IL.Nav.CanGuideMob(hi, seg, mapID, npcID) then
            Notify("无法确认这处营地符合当前等级差要求")
            return false
        end
    end
    local label = string.format("[%s] %s %s", IL.ZoneData.GetName(mapID) or "营地",
        IL.MobDisplayName(camp[5]), IL.MobLevelText(camp[6] or camp[3], camp[7] or camp[3]))
    local point = {mapID=mapID, x=camp[1], y=camp[2], name=label, keepWaypoint=true, silent=true,
        mobRoute=true, mobHi=hi, npcID=npcID}
    if not IL.Nav.GoToCamp(seg, point) then
        Notify("无法导航到这处营地")
        return false
    end
    if preview then
        preview = nil
        ClearMobPin()
        RefreshFocusPin()
    end
    if IL.HUD and IL.HUD.Refresh then IL.HUD.Refresh() end
    return true
end

local LIST_WIDTH, ROW_HEIGHT = 394, 26
local ROW_WIDTH = LIST_WIDTH - 38
local campColumns = {
    {"代表怪物", 8, 119}, {"等级", 131, 50}, {"坐标", 185, 74}, {"刷点", 263, 30}, {"剥皮", 297, 52},
}
local zoneColumns = {
    {"地图", 8, 119}, {"等级", 131, 50}, {"营地", 190, 51}, {"怪点", 249, 46}, {"难度", 303, 46},
}

local function ListCells(parent, columns, y)
    local cells = {}
    for i, col in ipairs(columns) do
        local text = IL.Text(parent, 12)
        text:SetPoint("TOPLEFT", col[2], y)
        text:SetWidth(col[3])
        text:SetJustifyH(i==1 and "LEFT" or "RIGHT")
        text:SetWordWrap(false)
        text:SetTextColor(.89, .90, .92)
        cells[i] = text
    end
    return cells
end

local function BuildMapList(name, columns, hintText)
    local f = CreateFrame("Frame", name, UIParent)
    f:Hide()
    f:SetFrameStrata("DIALOG")
    f:SetSize(LIST_WIDTH, 65 + 11*ROW_HEIGHT)
    f:EnableMouse(true)
    local bg = f:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(.045, .05, .06, .98)
    f.title = IL.Text(f, 14)
    f.title:SetPoint("TOPLEFT", 16, -11)
    f.title:SetTextColor(1, .84, .34)
    local hint = IL.Text(f, 11)
    hint:SetPoint("TOPRIGHT", -34, -13)
    hint:SetTextColor(.76, .80, .85)
    hint:SetText(hintText)
    f.hint = hint
    local close = IL.CloseButton(f, true)
    close:SetPoint("TOPRIGHT", -2, -2)
    close:SetScript("OnClick", function() f:Hide() end)

    local head = CreateFrame("Frame", nil, f)
    head:SetPoint("TOPLEFT", 8, -34)
    head:SetSize(ROW_WIDTH, 23)
    for i, text in ipairs(ListCells(head, columns, -3)) do
        text:SetText(columns[i][1])
        text:SetTextColor(.66, .72, .79)
    end
    local scroll = IL.ScrollFrame(f, "$parentScroll")
    scroll:SetPoint("TOPLEFT", 8, -57)
    scroll:SetPoint("BOTTOMRIGHT", -30, 8)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetWidth(ROW_WIDTH)
    scroll:SetScrollChild(content)
    f.columns, f.content, f.scroll, f.rows = columns, content, scroll, {}
    return f
end

local function ListRow(f, index, click)
    local row = CreateFrame("Button", nil, f.content)
    row:SetSize(ROW_WIDTH, ROW_HEIGHT-1)
    row:SetPoint("TOPLEFT", 0, -(index-1)*ROW_HEIGHT)
    row.cells = ListCells(row, f.columns, -5)
    row.mark = IL.UI.RowMark(row, row.cells[1], -4, ROW_HEIGHT-1, false,
        {width=ROW_WIDTH, left=0, dark=true})
    -- 高亮独立叠加，滚动或关窗时也不会改写难度色。
    local hover = row:CreateTexture(nil, "HIGHLIGHT")
    hover:SetAllPoints()
    hover:SetColorTexture(1, 1, 1, .10)
    row:SetScript("OnClick", click)
    f.rows[index] = row
    return row
end

local function DisplayList(f, count)
    for i=count+1,#f.rows do f.rows[i]:Hide() end
    f.maxHeight = 65 + math.min(math.max(count,1), 11)*ROW_HEIGHT
    PositionMapList(f, f.maxHeight)
    f.content:SetHeight(math.max(1, count*ROW_HEIGHT))
    f.scroll:SetVerticalScroll(0)
    f:Show()
end

local function CampRow(f, index)
    local row = ListRow(f, index, function(self)
        if WM.PickCamp(f.mapID, self.camp) then f:Hide() end
    end)
    row.current = IL.Text(row, 11)
    row.current:SetPoint("RIGHT", row, "LEFT", 127, 0)
    row.current:SetTextColor(.55, .94, 1)
    row.current:SetText("当前")
    return row
end

-- 只判断代表怪物。采集或导入记录有类型时采用剥皮位，否则按怪物库判定。
local function CampSkinFlags(map)
    local scan = IL.ZoneData.SCAN and IL.ZoneData.SCAN[map]
    local flags = {}
    for _, mob in pairs(scan and scan.mobs or {}) do
        if mob[3] and type(mob[4]) == "string" and mob[4] ~= "" and tonumber(mob[5]) then
            flags[mob[3]] = tonumber(mob[5]) == 1
        end
    end
    return flags
end

local function SkinLabel(name, lo, hi, flags, skin)
    local canSkin = flags[name]
    if canSkin == nil then
        if not IL.MobType or not IL.MobType.Kind(name) then return "待确认", .72,.76,.81 end
        canSkin = IL.MobType.CanSkin(name)
    end
    if not canSkin then return "不可剥", .69,.73,.78 end
    if not skin or not skin.found then return "可剥", .49,.90,.99 end
    if skin.maxMob >= hi then return "可剥", .49,.94,.73 end
    if skin.maxMob >= lo then return "部分可剥", .99,.82,.46 end
    return "需"..IL.Skin.SkillForLevel(lo).."点", .99,.72,.46
end

local function UpdateCampSkin(f, skin)
    local rank = skin and skin.found and skin.skill or 0
    if f.skinRank == rank then return end
    f.skinRank = rank
    f.hint:SetText((rank > 0 and ("剥皮"..rank.."点") or "未学剥皮").."  ·  点击导航")
    for i=1,f.count do
        local row = f.rows[i]
        local c = row.camp
        local label, r, g, b = SkinLabel(c[5], c[6] or c[3], c[7] or c[3], f.skinFlags, skin)
        row.cells[5]:SetText(label)
        row.cells[5]:SetTextColor(r, g, b)
    end
end

function WM.ShowCampList()
    if IL.instancePaused or mapPaused or not infoBar or not infoBar:IsVisible() then return end
    if campList and campList:IsShown() then campList:Hide(); return end
    local map = HostMapID()
    local camps = map and IL.ZoneData.GetCamps(map)
    if not camps or #camps == 0 then return end
    if zoneList then zoneList:Hide() end
    if not campList then campList = BuildMapList("IL_CampList", campColumns, "点击营地导航") end
    local f = campList
    f.mapID = map
    f.updateSkin = UpdateCampSkin
    f.skinFlags = CampSkinFlags(map)
    f.skinRank = nil
    f.title:SetText((IL.ZoneData.GetName(map) or "本图") .. "  ·  " .. #camps .. "处营地")

    -- 只排序临时索引，保持地图原始数据与路线对应关系不变。
    local level = IL.PlayerLevel()
    f.playerLevel = level
    local focus = IL.Nav.GetFocus()
    local entries = {}
    for i, camp in ipairs(camps) do
        local selected = focus and focus.mapID == map and focus.x == camp[1] and focus.y == camp[2]
        entries[i] = {camp=camp, index=i, selected=not not selected, gap=level and math.abs(camp[3]-level) or 0}
    end
    table.sort(entries, function(a,b)
        if a.selected ~= b.selected then return a.selected end
        if a.gap ~= b.gap then return a.gap < b.gap end
        if a.camp[4] ~= b.camp[4] then return a.camp[4] > b.camp[4] end
        return a.index < b.index
    end)
    for i, entry in ipairs(entries) do
        local row = f.rows[i] or CampRow(f, i)
        local c = entry.camp
        row.camp = c
        local name = IL.MobDisplayName(c[5])
        local lo, hi = c[6] or c[3], c[7] or c[3]
        local _, color = IL.Core.MobLevelTier(lo, hi, level)
        row.mark(level and lo > 0 and color or nil, entry.selected)
        if entry.selected then row.current:Show() else row.current:Hide() end
        local nameWidth = campColumns[1][3] - (entry.selected and 28 or 0)
        row.cells[1]:SetWidth(nameWidth)
        IL.Truncate(row.cells[1], name, nameWidth)
        row.cells[2]:SetText(IL.MobLevelText(lo, hi))
        row.cells[3]:SetText(string.format("%.1f, %.1f", c[1], c[2]))
        row.cells[4]:SetText(c[4])
        row:Show()
    end
    f.count = #entries
    UpdateCampSkin(f, IL.Skin and IL.Skin.Get())
    DisplayList(f, #entries)
end

function WM.ToggleCamps()
    -- 地图营地等级色点这个功能已经整个删掉了(用户要求),这里只回一句说明
    if IL.DB then IL.DB.mapCamps = false end
    campSig = nil
    if WM.RefreshCampPins then WM.RefreshCampPins() end
    Notify("地图上的营地等级色点已经移除(红绿黄那圈).想彻底不看到热力图,"
        .. "再输 /il moblvl 把 Mob Level Map 的地图覆盖也关掉.")
end

-- ============================================================
-- 全部地图和营地共用行样式与滚动区域。

local function OpenZone(row)
    WM.SwitchToMap(row.mapID)
    C_Timer.After(0.3, function()
        campSig = nil
        WM.RefreshCampPins()
        if lastMapID then UpdateInfoBar(lastMapID) end
    end)
end

local function RefreshZones(f)
    local level = IL.PlayerLevel()
    local zones = IL.ZoneData.ZoneSummary(level)
    f.playerLevel = level
    f.title:SetText("全部地图  ·  "..#zones.."张")
    for i, z in ipairs(zones) do
        local row = f.rows[i] or ListRow(f, i, OpenZone)
        row.mapID = z.id
        row.mark(z.color, false)
        IL.Truncate(row.cells[1], z.name, zoneColumns[1][3])
        row.cells[2]:SetText(IL.MobLevelText(z.minL, z.maxL))
        row.cells[3]:SetText(z.camps)
        row.cells[4]:SetText(z.points)
        row.cells[5]:SetText(difficulty[z.color] or "—")
        row:Show()
    end
    DisplayList(f, #zones)
end

function WM.ShowZoneList()
    if IL.instancePaused or mapPaused then return end
    if campList then campList:Hide() end
    if zoneList and zoneList:IsShown() then zoneList:Hide(); return end
    if not zoneList then
        zoneList = BuildMapList("IL_ZoneList", zoneColumns, "点击查看地图")
        zoneList:SetMovable(true)
        zoneList:SetPoint("CENTER", UIParent, "CENTER")
        IL.BindWindowPosition(zoneList, "zoneListPos")
        zoneList.refresh = RefreshZones
    end
    RefreshZones(zoneList)
end
