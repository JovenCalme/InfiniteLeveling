-- Run from the addon root with Lua 5.1. Client and SavedVariables are mocked.
floor, ceil, min, max, abs = math.floor, math.ceil, math.min, math.max, math.abs
local IL = {}
local function loadModule(name) assert(loadfile(name .. ".lua"))("InfiniteLeveling", IL) end
local meta = {}
for l in io.lines("InfiniteLeveling.toc") do
    local k, v = l:match("^## (X%-IL%-[^:]+): (.*)$")
    if k then meta[k] = v end
end
function GetAddOnMetadata(_, k) return meta[k] end
local level = 6
IL.PlayerLevel = function() return level end
IL.APINum = function() end
IL.Clean = function(x) return x end
IL.MobDisplayName = function(name, clientName) return clientName or name end
IL.MobLevelText = function(lo,hi) return tostring(lo) .. "-" .. tostring(hi) end
IL.Theme = {title={1,1,1},text={1,1,1},dim={1,1,1},bg={.1,.1,.1,1},accent={1,1,1}}
IL.TipOK = function() return false end
IL.DB = { faction = "Horde", navFollow = true, routeMode = "optimal" }
local hbd = {}
function LibStub(name)
    if name == "HereBeDragons-2.0" then return hbd end
    return {AddMinimapIconMap=function() return true end, RemoveMinimapIcon=function() end}
end
function UnitExists() return false end
function UnitFactionGroup() return "Horde" end
function UnitRace() return "Orc", "Orc" end
local nativeWaypoint
C_Map = {
    CanSetUserWaypointOnMap = function() return true end,
    SetUserWaypoint = function(p) nativeWaypoint = p end,
    GetUserWaypoint = function() return nativeWaypoint end,
    ClearUserWaypoint = function() nativeWaypoint = nil end,
}
UiMapPoint = {CreateFromCoordinates = function(m,x,y) return {uiMapID=m,position={x=x,y=y}} end}
local wakeTick, mapTick, autoTick
C_Timer = {NewTicker = function(interval, fn)
    local ticker = {Cancel=function(self) self.cancelled=true end}
    if interval == .25 then wakeTick = function() if not ticker.cancelled then fn(ticker) end end end
    if interval == .4 then mapTick = function() if not ticker.cancelled then fn(ticker) end end end
    if interval == .5 then autoTick = function() if not ticker.cancelled then fn(ticker) end end end
    return ticker
end, After = function(_, fn) fn() end}
loadModule("Data")
loadModule("ZoneData")
loadModule("Config")
loadModule("Core")
loadModule("Nav")
local Nav, Core = IL.Nav, IL.Core
assert(Core.SetHardcore(true))
local safe = assert(Core.GetActiveRoute(level, IL.DB.faction, IL.DB))
assert(Nav.StartAuto(safe, "Horde", true))
assert(nativeWaypoint and Nav.IsAutoRunning() and Nav.GetFocus().mobHi <= 2)
-- The default step must observe the same live upper bound as a manually picked mob.
ILRDB = {scan={maps={[1412]={mobs={[2955]={hi=4}}}}}}
assert(not Nav.GetPoint(safe, 1), "unsafe default step still offered")
Nav.FollowActive(safe, "Horde")
assert(not nativeWaypoint and not Nav.IsAutoRunning())
ILRDB = nil
IL.DB.mobPts = {[1412]={[2955]={32,45,2,4,name="测试"}}}
assert(not Nav.GetPoint(safe, 1), "unsafe personal calibration ignored by default step")
IL.DB.mobPts = nil
assert(not Nav.CanGuideMob(1, safe, 1411, 3100), "preview ignored the database upper bound")
assert(Nav.StartAuto(safe, "Horde", true))
IL.DB.campLv = {["HardcoreHorde:1"] = {lo=1, hi=3, n=1}}
assert(not Core.GetActiveRoute(level, "Horde"))
Nav.FollowActive(nil, "Horde")
assert(not nativeWaypoint and not Nav.IsAutoRunning(), "camp level change did not stop navigation")
IL.DB.campLv = nil
assert(Nav.StartAuto(safe, "Horde", true))
level = 5
assert(not Core.GetActiveRoute(level, IL.DB.faction, IL.DB))
assert(not Nav.FollowActive(nil, "Horde"))
assert(not nativeWaypoint and not Nav.GetFocus() and not Nav.IsAutoRunning())
assert(not Nav.GoToStep(safe, 1))
assert(not Nav.GoToCamp(safe, {mapID=1412,x=40,y=50,mobRoute=true,mobHi=2}))
level = 6
assert(not Nav.GoToCamp(safe, {mapID=1412,x=40,y=50,mobRoute=true,mobHi=4}))
assert(Nav.GoToCamp(safe, {mapID=1412,x=40,y=50,mobRoute=true,mobHi=2}))
Core.UseOptimalRoute()
assert(Nav.GoToCamp(nil, {mapID=1412,x=40,y=50,mobRoute=true,mobHi=4}))
assert(Core.SetHardcore(true))
assert(Nav.GoTo({mapID=1412,x=40,y=50,mobRoute=true,mobHi=2,npcID=112}))
ILRDB = {scan={maps={[1412]={mobs={[112]={hi=4}}}}}}
assert(not Nav.GoTo({mapID=1412,x=40,y=50,mobRoute=true,mobHi=2,npcID=112}))
Nav.FollowActive(nil, "Horde")
assert(not nativeWaypoint and not Nav.GetFocus())
local userWaypoint = UiMapPoint.CreateFromCoordinates(1411, .1, .2)
assert(Nav.GoTo({mapID=1412,x=40,y=50,mobRoute=true,mobHi=2}))
nativeWaypoint = userWaypoint
level = 5
Nav.FollowActive(nil, "Horde")
assert(nativeWaypoint == userWaypoint and not Nav.GetFocus())

local autoUserWaypoint = UiMapPoint.CreateFromCoordinates(1411, .3, .4)
nativeWaypoint = autoUserWaypoint
level = 6
assert(Nav.FollowActive(safe, "Horde"))
assert(nativeWaypoint == autoUserWaypoint, "automatic follow overwrote the player's waypoint")
autoTick()
assert(nativeWaypoint == autoUserWaypoint)
nativeWaypoint = nil
autoTick()
assert(nativeWaypoint and nativeWaypoint.uiMapID == 1412, "follow did not resume after the player cleared the waypoint")
nativeWaypoint = autoUserWaypoint
Nav.StopAuto()
Nav.ClearMarks()
assert(nativeWaypoint == autoUserWaypoint, "clearing addon marks removed the player's waypoint")

nativeWaypoint = nil
local canPlace = C_Map.CanSetUserWaypointOnMap
C_Map.CanSetUserWaypointOnMap = function() return false end
assert(not Nav.StartAuto(safe, "Horde", true) and not Nav.IsAutoRunning(),
    "auto reported running without a usable arrow or waypoint")
C_Map.CanSetUserWaypointOnMap = canPlace
assert(Nav.FollowActive(safe, "Horde") and nativeWaypoint, "follow failed to recover when waypoints became available")
C_Map.CanSetUserWaypointOnMap = function() return false end
assert(not Nav.AdvanceAuto() and not Nav.IsAutoRunning() and not nativeWaypoint,
    "failed auto step left the old waypoint or auto state active")
C_Map.CanSetUserWaypointOnMap = canPlace
assert(Nav.StartAuto(safe, "Horde", true))
Nav.StopAuto()
assert(nativeWaypoint)
Nav.ClearFocus()
level = 5
Nav.FollowActive(nil, "Horde")
assert(not nativeWaypoint, "unsafe retained waypoint lost its route ownership metadata")

local trackCalls = 0
C_SuperTrack = {SetSuperTrackedUserWaypoint = function() trackCalls = trackCalls + 1 end}
level = 6
assert(Nav.StartAuto(safe, "Horde", true))
assert(wakeTick and trackCalls == 2)
nativeWaypoint = autoUserWaypoint
wakeTick()
assert(trackCalls == 2, "waypoint retry retargeted the player's replacement waypoint")
C_SuperTrack = nil
nativeWaypoint = nil
Nav.StopAuto()
Nav.ClearFocus()
print("hardcore navigation passed")

local allFrames = {}
local noop = function() end
function CreateFrame(kind, name, parent)
    local f = setmetatable({kind=kind,parent=parent,scripts={},shown=true}, {__index=function(t,k)
        if k:match("^Set") or k:match("^Enable") or k:match("^Register") or k:match("^Clear") then return noop end
    end})
    function f:GetParent() return self.parent end
    function f:SetParent(p) self.parent=p end
    function f:SetSize(w,h) self.width,self.height=w,h end
    function f:SetHeight(h) self.height=h end
    function f:GetWidth() return self.width or 800 end
    function f:GetHeight() return self.height or 600 end
    function f:GetScale() return self.scale or 1 end
    function f:SetScale(scale) self.scale=scale end
    function f:GetEffectiveScale()
        local parentScale = self.parent and self.parent:GetEffectiveScale() or 1
        return self:GetScale() * parentScale
    end
    function f:GetTop() return 480 end
    function f:GetBottom() return self:GetTop() - self:GetHeight() end
    function f:GetFrameLevel() return self.frameLevel or 1 end
    function f:SetFrameLevel(l) self.frameLevel=l end
    function f:GetFrameStrata() return self.strata or "HIGH" end
    function f:SetFrameStrata(s) self.strata=s end
    function f:SetScript(name, cb) self.scripts[name]=cb end
    function f:GetScript(name) return self.scripts[name] end
    function f:HookScript(name, cb)
        local existing = self.scripts[name]
        if existing then
            self.scripts[name] = function(self, ...)
                existing(self, ...)
                cb(self, ...)
            end
        else
            self.scripts[name] = cb
        end
    end
    function f:SetEnabled(on) self.disabled=not on end
    function f:IsShown() return self.shown end
    function f:IsVisible()
        return self:IsShown() and (not self.parent or self.parent:IsVisible())
    end
    function f:Show()
        if self.shown then return end
        self.shown = true
        local onShow = self:GetScript("OnShow")
        if self:IsVisible() and onShow then onShow(self) end
    end
    function f:Hide()
        if not self.shown then return end
        local wasVisible = self:IsVisible()
        self.shown = false
        local onHide = self:GetScript("OnHide")
        if wasVisible and onHide then onHide(self) end
    end
    function f:SetShown(shown)
        if shown then self:Show() else self:Hide() end
    end
    function f:IsEnabled() return not self.disabled end
    function f:Click(button)
        assert(self:IsVisible() and self:IsEnabled(), "button is not available")
        local onClick = assert(self:GetScript("OnClick"), "button has no click callback")
        onClick(self, button or "LeftButton")
    end
    function f:Disable() self.disabled=true end
    function f:Enable() self.disabled=false end
    function f:SetSelected(on) self.selected=on end
    function f:SetText(s)
        self.text=s
        if self.label then self.label:SetText(s) end
    end
    function f:GetText() return self.label and self.label:GetText() or self.text end
    function f:SetFontString(label) self.label=label end
    function f:GetFontString() return self.label end
    function f:GetStringWidth() return #(self.text or "") * 4 end
    function f:GetStringHeight() return 12 end
    function f:HasFocus() return false end
    function f:GetValue() return self.value or 0 end
    function f:SetValue(v) self.value=v end
    function f:CreateTexture() return CreateFrame("Texture",nil,self) end
    function f:CreateFontString() return CreateFrame("FontString",nil,self) end
    if name and not name:match("^%$") then _G[name] = f end
    allFrames[#allFrames+1] = f
    return f
end
function wipe(t) for k in pairs(t) do t[k]=nil end end
UIParent = CreateFrame("Frame")
UISpecialFrames = {}
loadModule("Util")
IL.PlayerLevel = function() return level end
IL.TipOK = function() return false end
IL.ActionButton = function(parent, text)
    local b=CreateFrame("Button",nil,parent)
    b:SetFontString(b:CreateFontString())
    b:SetText(text)
    return b
end
IL.Text = function(p) return p:CreateFontString() end
IL.CloseButton = function(p) return CreateFrame("Button",nil,p) end
IL.ScrollFrame = function(p) return CreateFrame("ScrollFrame",nil,p) end
for _,k in ipairs({"BindWindowPosition","SetFont","ThemeText","ThemeSurface","SetButtonFont","FitBox","FadeIn"}) do IL[k]=noop end
IL.Truncate = function(label, value) label:SetText(value) end
IL.OnPalette = function(_, paint) paint(IL.Palette()) end
loadModule("Scanner")
for _, name in ipairs({"GatherItems", "GatherZones", "Gathering", "Skinning", "GatherView"}) do loadModule(name) end
loadModule("UI")
Core.GetPlayerState = function() return {level=level, curXP=0, maxXP=100, need=100, rest=0} end
Core.UseOptimalRoute()
IL.DB.navFollow=false
IL.UI.ShowRoutePicker()
local function isWithin(frame, container)
    if not container then return true end
    while frame do
        if frame == container then return true end
        frame = frame:GetParent()
    end
    return false
end

local function lookupButton(label, container)
    local found
    for _, f in ipairs(allFrames) do
        if f.kind == "Button" and f:GetText() == label and f:IsVisible() and isWithin(f, container) then
            assert(not found, "duplicate button " .. label)
            found = f
        end
    end
    return found
end

local function findButton(label, container)
    return assert(lookupButton(label, container), "missing button " .. label)
end

local function openLineMenu()
    local trigger = assert(IL_PickerLineSelect, "route library dropdown is missing")
    trigger:Click()
    local menu = assert(IL_RouteMenu, "route dropdown popup is missing")
    assert(menu:IsVisible(), "route library dropdown did not open")
    return menu
end

local function chooseLine(label)
    local menu = openLineMenu()
    findButton(label, menu):Click()
    assert(not menu:IsVisible(), "dropdown remained open after selecting a line")
    return menu
end

local function closeSpecialWindows()
    for _, name in ipairs(UISpecialFrames) do
        local window = _G[name]
        if window and window:IsShown() then window:Hide() end
    end
end

local function checkPickerEscape()
    IL.UI.ShowRoutePicker()
    local menu = openLineMenu()
    closeSpecialWindows()
    assert(not menu:IsVisible() and IL_RoutePicker:IsVisible(), "Escape should dismiss only the dropdown")
    closeSpecialWindows()
    assert(not IL_RoutePicker:IsVisible(), "a second Escape should close the route library")
end

local ordinaryStart = IL.DB.startLine
local ordinarySegment = IL.UI.CurrentSeg()
local menu = openLineMenu()
local frameCount = #allFrames
menu:Hide()
assert(not menu:IsVisible() and IL.DB.startLine == ordinaryStart and IL.UI.CurrentSeg() == ordinarySegment,
    "dismissing the dropdown changed the active route")
assert(openLineMenu() == menu and #allFrames == frameCount, "reopening the dropdown created extra frames")
IL_RoutePicker:Hide()
assert(not menu:IsVisible(), "dropdown remained visible after its route library closed")
IL.UI.ShowRoutePicker()

assert(chooseLine("人形怪打钱线") == menu, "choosing gold did not reuse the dropdown")
assert(IL.DB.startLine == ordinaryStart and IL.UI.CurrentSeg() == ordinarySegment and not IL.DB.navFollow,
    "browsing gold changed the active route or navigation")
assert(openLineMenu() == menu and findButton("人形怪打钱线", menu).selected,
    "opening the dropdown lost the browsed line")
menu:Hide()
assert(IL.DB.startLine ~= "GoldHumanoid", "browsing a line applied it")
local messages, oldPrint = {}, print
print = function(message) messages[#messages + 1] = message end
findButton("在聊天框查看完整路线").scripts.OnClick()
print = oldPrint
assert(messages[1]:find("人形怪打钱线", 1, true) and #messages > 3, "printed another route")
assert(IL.DB.startLine ~= "GoldHumanoid", "printing a line applied it")
findButton("启用打钱路线").scripts.OnClick()
assert(IL.DB.startLine == "GoldHumanoid")
level = 5
assert(chooseLine("一命安全线") == menu, "choosing hardcore did not reuse the dropdown")
assert(not IL.DB.hardcore and IL.DB.startLine == "GoldHumanoid", "browsing hardcore applied it")
findButton("启用一命安全线").scripts.OnClick()
assert(IL.DB.hardcore and IL.UI.CurrentSeg()==nil)
assert(findButton("此线路已启用").disabled)
findButton("全部路段").scripts.OnClick()
assert(findButton("全部路段").selected)
local autoOnlyRows = 0
for _, row in ipairs(allFrames) do
    if row.kind == "Button" and row.level and row:IsVisible() then
        assert(row.scripts.OnClick == nil, "Hardcore row can pin a step")
        autoOnlyRows = autoOnlyRows + 1
    end
end
assert(autoOnlyRows > 10)
findButton("等级附近").scripts.OnClick()
assert(findButton("等级附近").selected)
Core.UseOptimalRoute()
IL.DB.startLine = "HordeTirisfal"
level = 45
IL.UI.ShowRoutePicker()
local current = IL.UI.CurrentSeg()
local currentKey = Core.GetSegKey(current)
assert(currentKey:match("^Shared:"))
local sharedRow
for _, row in ipairs(allFrames) do
    if row.kind == "Button" and row.level and row:IsVisible() and row.selected then sharedRow = row end
end
assert(sharedRow, "the current shared segment is missing from the starter line")
messages = {}
print = function(message) messages[#messages + 1] = message end
findButton("在聊天框查看完整路线").scripts.OnClick()
print = oldPrint
assert(messages[1]:find("-60,", 1, true), "printed plan stops at the end of the starter zone")
assert(IL.DB.startLine == "HordeTirisfal" and IL.DB.routeMode == "optimal")
sharedRow.scripts.OnClick(sharedRow)
assert(IL.DB.routeKey == currentKey and IL.UI.CurrentSeg() == current, "wrong key for shared route")
Core.UseOptimalRoute()
level=10
print("route picker dropdown previews and applies gold, hardcore and shared segments")

local function openRouteChoices(trigger)
    assert(trigger, "route selection dropdown is missing"):Click()
    assert(IL_RouteMenu:IsVisible(), "route choices did not open")
    return IL_RouteMenu
end

local function starterName(key)
    local line = assert(Core.GetLineDef(key))
    return (line.name:gsub("^部落%-", ""))
end

local function chooseRouteLine(key)
    findButton(starterName(key), openRouteChoices(IL_LineSelect)):Click()
end

local function findSegmentChoice(seg)
    local map = seg.map
    local band = string.format("%d–%d 级", seg.minL, seg.maxL)
    for _, item in ipairs(allFrames) do
        if item.kind == "Button" and item:IsVisible() and isWithin(item, IL_RouteMenu) and
            item:GetText() == map and item.rightLabel and item.rightLabel:GetText():find(band, 1, true) then
            return item
        end
    end
end

local function checkRouteChoices()
    IL_RoutePicker:Hide()
    level = 6
    IL.DB.startLine = "HordeDurotar"
    Core.UseOptimalRoute()
    IL.UI.Show()
    assert(IL_MainFrame:IsVisible(), "route panel construction failed")
    findButton("路线", IL_MainFrame):Click()

    local startingSegment = assert(IL.UI.CurrentSeg())
    local startKey = Core.GetSegKey(startingSegment)
    assert(startKey:match("^HordeDurotar:"))
    local mob = assert(Core.GetSegMobs(startingSegment)[1], "starting segment has no mobs")
    assert(Core.SetMobPick(startingSegment, mob.name, mob.mapID, mob.npcID))
    chooseRouteLine("HordeTirisfal")
    assert(IL.DB.startLine == "HordeTirisfal")
    chooseRouteLine("HordeDurotar")
    assert(IL.DB.startLine == "HordeDurotar" and Core.GetSegKey(IL.UI.CurrentSeg()) == startKey)
    assert(IL.DB.mobPick[startKey] == mob.name and IL.DB.mobPickMap[startKey] == mob.mapID and
        IL.DB.mobPickID[startKey] == mob.npcID, "switching back to the original line erased the locked mob")
    Core.SetMobPick(startingSegment, nil)

    local pinned = assert(Core.GetRouteByKey("HordeTirisfal:1"))
    local nextSegment = assert(Core.GetRouteByKey("HordeTirisfal:2"))
    IL.UI.ShowRoutePicker()
    chooseLine(starterName("HordeTirisfal"))
    local pinnedRow
    for _, row in ipairs(allFrames) do
        if row.kind == "Button" and row:IsVisible() and row.map and row.level and
            row.map:GetText() == pinned.map and row.level:GetText() == string.format("%d–%d", pinned.minL, pinned.maxL) then
            pinnedRow = row
            break
        end
    end
    assert(pinnedRow, "the first Tirisfal segment is missing from the route library"):Click()
    IL_RoutePicker:Hide()
    assert(IL.DB.startLine == "HordeDurotar" and IL.DB.routeKey == "HordeTirisfal:1")
    openRouteChoices(IL_SegmentSelect)
    assert(assert(findSegmentChoice(pinned), "the pinned segment is missing from the dropdown").selected,
        "the pinned segment is not selected")
    assert(findSegmentChoice(nextSegment), "the next segment in the pinned line is missing"):Click()
    assert(IL.DB.routeKey == "HordeTirisfal:2" and IL.UI.CurrentSeg() == nextSegment,
        "selecting the next segment did not move the pin")
    findButton("按等级自动换段", openRouteChoices(IL_SegmentSelect)):Click()
    assert(IL.DB.startLine == "HordeTirisfal" and IL.DB.routeMode == "optimal" and not IL.DB.routeKey and
        not IL.DB.forceMap, "automatic routing did not follow the pinned line")

    local db = IL.DB
    local originalContinent, originalSeg = db.pickCont, IL.UI.CurrentSeg()
    local routeModes = openRouteChoices(IL_ModeSelect)
    local available = { ["自动升级"] = true, ["自选地图"] = true }
    for _, row in ipairs(routeModes.rows) do
        if row:IsVisible() then
            local label = row:GetText()
            assert(available[label], "unexpected option in the mode dropdown: " .. tostring(label))
            available[label] = nil
        end
    end
    assert(not next(available), "route modes are missing")
    findButton("自选地图", routeModes):Click()
    findButton("卡利姆多", IL_RouteMenu):Click()
    assert(findButton("莫高雷", IL_RouteMenu))
    IL_RouteMenu:Click()
    assert(db.pickCont == originalContinent and not db.forceMap and IL.UI.CurrentSeg() == originalSeg,
        "browsing another continent changed the saved route")
    findButton("自选地图", openRouteChoices(IL_ModeSelect)):Click()
    findButton("卡利姆多", IL_RouteMenu):Click()
    findButton("莫高雷", IL_RouteMenu):Click()
    assert(db.pickCont == "k" and db.forceMap == 1412 and db.routeMode == "map" and not db.navFollow)
    assert(findButton("莫高雷", openRouteChoices(IL_SegmentSelect)).selected,
        "the saved map was not selected when reopening the dropdown")
    findButton("东部王国", IL_RouteMenu):Click()
    findButton("丹莫罗", IL_RouteMenu):Click()
    assert(db.forceMap == 1426 and db.pickCont == "e")
    findButton("自动升级", openRouteChoices(IL_ModeSelect)):Click()
    assert(not db.forceMap and IL.UI.CurrentSeg() == originalSeg and not db.navFollow and not Nav.IsAutoRunning(),
        "leaving a custom map changed the starting line or restarted navigation")
    db.pickCont = originalContinent

    local savedTarget, displayed = IL.TargetFrame, originalSeg
    IL.TargetFrame = {Refresh = function() displayed = IL.UI.CurrentSeg() end}
    level = 5
    findButton("一命安全线", openRouteChoices(IL_LineSelect)):Click()
    assert(displayed == nil and not Nav.IsAutoRunning(), "unsafe target persisted until the next timer tick")
    chooseRouteLine("HordeTirisfal")
    assert(displayed and displayed == IL.UI.CurrentSeg(), "restored target was not displayed immediately")
    IL.TargetFrame = savedTarget
    level = 6

    checkPickerEscape()
    IL_MainFrame:Hide()
    IL.DB.startLine = "HordeDurotar"
    Core.UseOptimalRoute()
    level = 10
end
checkRouteChoices()
print("line selection preserves locks, pinned line context and Escape dismissal")

local function checkMobPreferences()
    local db = IL.DB
    local levelBefore = level
    local oldHumanoid, oldUseGap, oldGap = db.preferHumanoid, db.useLevelGap, db.levelGap
    level = 20
    IL.UI.Show()
    findButton("路线", IL_MainFrame):Click()
    chooseRouteLine("HordeTirisfal")
    local original = IL.UI.CurrentSeg()
    local inputs = IL.UI._inputs
    local humanoid = assert(inputs.preferHumanoid, "missing humanoid preference")
    local useGap = assert(inputs.useLevelGap, "missing level gap switch")
    local gap = assert(inputs.levelGap, "missing level gap editor")
    local function assertLinePreserved()
        assert(db.startLine == "HordeTirisfal" and db.routeMode == "optimal" and not db.routeKey and not db.hardcore
            and IL.UI.CurrentSeg() == original, "editing monster preferences changed the active line")
        assert(not db.navFollow and not Nav.IsAutoRunning(), "editing preferences resumed stopped navigation")
    end
    local function commitGap(text, expected)
        gap:SetText(text)
        assert(gap:GetScript("OnEnterPressed"))(gap)
        assert(db.levelGap == expected and tonumber(gap:GetText()) == expected,
            "the gap editor did not store and reflect the expected value")
        assertLinePreserved()
    end
    assert(humanoid:IsVisible() and useGap:IsVisible() and gap:IsVisible(), "preferences are hidden on the route tab")
    assert(not humanoid:GetChecked() and not useGap:GetChecked(), "monster preferences should be opt-in")
    assert(tonumber(gap:GetText()) == 4, "wrong default level gap")
    humanoid:Click()
    assert(humanoid:GetChecked() and db.preferHumanoid == true and not useGap:GetChecked())
    assertLinePreserved()
    useGap:Click()
    assert(useGap:GetChecked() and db.useLevelGap == true and humanoid:GetChecked())
    assertLinePreserved()
    for _, value in ipairs({1, 59, 7}) do
        commitGap(tostring(value), value)
    end
    for _, invalid in ipairs({"0", "60", "abc"}) do commitGap(invalid, 7) end
    useGap:Click()
    assert(not useGap:GetChecked() and db.useLevelGap ~= true and db.preferHumanoid == true and db.levelGap == 7)
    humanoid:Click()
    assert(not humanoid:GetChecked() and db.preferHumanoid ~= true)
    assertLinePreserved()
    db.preferHumanoid, db.useLevelGap, db.levelGap = oldHumanoid, oldUseGap, oldGap
    db.startLine = "HordeDurotar"
    level = levelBefore
    IL.UI.SetRouteAuto()
    IL_MainFrame:Hide()
end
checkMobPreferences()
print("optional humanoid and level gap settings preserve the active line")

local function checkMiningRoute()
    local db = IL.DB
    local originalFaction, originalRace = UnitFactionGroup, UnitRace
    level = 6
    IL.UI.Show()
    findButton("路线", IL_MainFrame):Click()

    local function assertMiningActive(faction)
        local seg = assert(IL.UI.CurrentSeg(), "no active mining segment")
        local point = assert(Nav.GetPoint(seg, 1, faction), "mining segment is missing its first waypoint")
        assert(db.faction == faction and db.startLine == "Mining" and db.routeMode == "optimal")
        assert(Core.GetSegKey(seg) == "Mining:2" and point.mapID == 1429 and point.npcID == 475)
        assert(not db.navFollow and not Nav.IsAutoRunning(), "selecting the mining line resumed stopped navigation")
    end

    for _, player in ipairs({
        {faction = "Horde", race = "Orc", starter = "HordeMulgore"},
        {faction = "Alliance", race = "Human", starter = "AllianceLoch"},
    }) do
        UnitFactionGroup = function() return player.faction end
        UnitRace = function() return player.race, player.race end
        db.faction, db.startLine = player.faction, player.starter
        IL.UI.SetRouteAuto()
        local ordinary = IL.UI.CurrentSeg()
        IL.UI.ShowRoutePicker()
        chooseLine("采矿打怪线")
        assert(db.startLine == player.starter and IL.UI.CurrentSeg() == ordinary and not db.navFollow,
            "previewing the mining route changed the saved route or navigation")
        findButton("启用采矿打怪线", IL_RoutePicker):Click()
        assertMiningActive(player.faction)
        IL_RoutePicker:Hide()
        IL.UI.SetRouteAuto()
        assert(db.startLine == player.starter and IL.UI.CurrentSeg() == ordinary)

        findButton("采矿打怪线", openRouteChoices(IL_LineSelect)):Click()
        assertMiningActive(player.faction)
        findButton("人形怪打钱线", openRouteChoices(IL_LineSelect)):Click()
        assert(db.startLine == "GoldHumanoid")
        findButton("采矿打怪线", openRouteChoices(IL_LineSelect)):Click()
        findButton("自动升级", openRouteChoices(IL_ModeSelect)):Click()
        assertMiningActive(player.faction)
        IL.UI.SetRouteAuto()
        assert(db.startLine == player.starter and IL.UI.CurrentSeg() == ordinary,
            "switching from mining through gold lost the saved starting line")
    end

    findButton("采矿打怪线", openRouteChoices(IL_LineSelect)):Click()
    local early = IL.UI.CurrentSeg()
    local useGap = IL.UI._inputs.useLevelGap
    assertMiningActive(db.faction)
    useGap:Click()
    assert(not Nav.GetPoint(early, 1, db.faction) and not Nav.StartAuto(early, db.faction, true)
        and not Nav.IsAutoRunning(), "mining navigation ignored the player's level gap")
    useGap:Click()
    assertMiningActive(db.faction)

    level = 33
    local later = assert(IL.UI.CurrentSeg())
    assert(Core.GetSegKey(later) == "Mining:9" and later.minL == 33 and later.maxL == 38)
    assert(Nav.SetFollow(true) and Nav.FollowActive(later, db.faction) and Nav.IsAutoRunning())
    local first = assert(Nav.GetFocus())
    assert(nativeWaypoint and nativeWaypoint.uiMapID == first.mapID)
    assert(Nav.AdvanceAuto())
    local second = assert(Nav.GetFocus())
    assert(first.mapID == 1416 and second.mapID == 1416 and (first.x ~= second.x or first.y ~= second.y),
        "Alterac navigation did not visit both mining stops")
    assert(nativeWaypoint and nativeWaypoint.uiMapID == second.mapID)
    Nav.SetFollow(false)
    Nav.ClearFocus()
    Nav.ClearMarks()
    UnitFactionGroup, UnitRace = originalFaction, originalRace
    db.faction, db.startLine = "Horde", "HordeDurotar"
    IL.UI.SetRouteAuto()
    IL_MainFrame:Hide()
    level = 10
end
checkMiningRoute()
print("mining route selection, preview, saved starting line and two-stop navigation passed")

local function checkHordeMiningRoute()
    local db = IL.DB
    local originalFaction, originalRace = UnitFactionGroup, UnitRace
    local originalMap = C_Map.GetBestMapForUnit
    local originalTravel, originalEfficiency = IL.Travel, IL.Efficiency
    local hordeLine, originalLine = "部落采矿打怪线", "采矿打怪线"
    level = 12
    IL.UI.Show()
    findButton("路线", IL_MainFrame):Click()

    local ordinary = assert(IL.UI.CurrentSeg())
    IL.UI.ShowRoutePicker()
    chooseLine(hordeLine)
    assert(db.startLine == "HordeDurotar" and IL.UI.CurrentSeg() == ordinary and not db.navFollow,
        "previewing Horde mining changed the active route")
    findButton("启用采矿打怪线", IL_RoutePicker):Click()
    IL_RoutePicker:Hide()
    local seg = assert(IL.UI.CurrentSeg())
    assert(db.startLine == "MiningHorde" and Core.GetSegKey(seg) == "MiningHorde:2",
        "applying Horde mining from the route library selected the wrong line")
    assert(not db.navFollow and not Nav.IsAutoRunning(), "selecting Horde mining resumed stopped navigation")
    local first = assert(Nav.GetPoint(seg, 1, "Horde"))
    local second = assert(Nav.GetPoint(seg, 2, "Horde"))
    local alternate = assert(Nav.GetPoint(seg, 3, "Horde"))
    assert(first.mapID == 1411 and second.mapID == 1411 and (first.x ~= second.x or first.y ~= second.y)
        and alternate.mapID == 1413, "expected two Durotar caves and the Barrens alternative")

    local function assertFocus(point)
        local focus = assert(Nav.GetFocus(), "navigation did not set a focus")
        assert(focus.mapID == point.mapID and focus.x == point.x and focus.y == point.y
            and nativeWaypoint and nativeWaypoint.uiMapID == point.mapID, "navigation targeted the wrong stop")
    end
    assert(Nav.SetFollow(true) and Nav.FollowActive(seg, "Horde") and Nav.IsAutoRunning())
    assertFocus(first)
    local playerX, playerY = first.x + 2, first.y
    function hbd:GetWorldCoordinatesFromZone(x, y) return x * 1000, y * 1000, 1 end
    function hbd:GetPlayerWorldPosition() return playerX * 10, playerY * 10, 1 end
    function hbd:GetWorldVector(_, x, y, targetX, targetY)
        return 0, math.sqrt((x - targetX)^2 + (y - targetY)^2)
    end
    autoTick()
    assertFocus(first) -- Still 20 simulated yards from the first cave.
    playerX = first.x
    autoTick()
    assertFocus(second)
    loadModule("Efficiency")
    IL.Efficiency.Refresh(level, "route")
    level = 13
    IL.Efficiency.OnLevelUp(level)
    assertFocus(second) -- Leveling within this band must not restart the cave loop.
    playerX, playerY = second.x, second.y
    autoTick()
    assertFocus(first)
    hbd.GetWorldCoordinatesFromZone = nil
    hbd.GetPlayerWorldPosition = nil
    hbd.GetWorldVector = nil
    local function chooseAlternate()
        findButton("野猪人营地", openRouteChoices(IL_StyleSelect)):Click()
        assert(Nav.HasHold(seg) and not Nav.IsAutoRunning(), "selecting the alternative did not start manual navigation")
        assert(not Nav.FollowActive(seg, "Horde"), "following the route overrode the selected alternative")
        assertFocus(alternate)
        local mobs = Core.GetSegMobs(seg)
        assert(mobs[1].mapID == 1413 and mobs[1].npcID == alternate.npcID and Core.GetMobName(seg) == mobs[1].name,
            "the mob list still points at the main route after choosing the Barrens")
        local lo, hi = Core.SegMobRange(seg)
        assert(lo == alternate.lvLo and hi == alternate.lvHi and Core.MobPickKey(seg) ~= Core.GetSegKey(seg))
    end
    chooseAlternate()
    findButton("跟随主线", openRouteChoices(IL_StyleSelect)):Click()
    assert(Nav.IsAutoRunning() and not Nav.HasHold(seg), "returning to the main route did not restore automatic navigation")
    assertFocus(first)
    assert(Core.GetSegMobs(seg)[1].mapID == 1411 and Core.MobPickKey(seg) == Core.GetSegKey(seg))
    chooseAlternate()

    -- At 22 the level gap allows the southern cave but excludes the main spiders.
    local oldUseGap, oldGap = db.useLevelGap, db.levelGap
    level, db.useLevelGap, db.levelGap = 22, true, 4
    local stone = assert(IL.UI.ApplyCurrentRoute(true))
    findButton("南侧矿洞", openRouteChoices(IL_StyleSelect)):Click()
    assert(Nav.HasHold(stone) and nativeWaypoint and Nav.GetFocus().npcID == 11918)
    findButton("跟随主线", openRouteChoices(IL_StyleSelect)):Click()
    assert(not Nav.HasHold(stone) and not Nav.IsAutoRunning() and not Nav.GetGuidance()
        and not nativeWaypoint and not Nav.GetFocus(), "filtered main route retained the southern cave")
    db.useLevelGap, db.levelGap = oldUseGap, oldGap

    level = 35
    IL.UI.ApplyCurrentRoute(true)
    local arathi = assert(IL.UI.CurrentSeg())
    local function chooseMine(label, map, id)
        findButton(label, openRouteChoices(IL_StyleSelect)):Click()
        local focus = assert(Nav.GetFocus())
        assert(focus.mapID == map and focus.npcID == id, "wrong mining target after selecting " .. label)
    end
    chooseMine("奥特兰克北洞", 1416, 2245)
    local picked = assert(Core.GetSegMobs(arathi)[2])
    assert(Core.SetMobPick(arathi, picked.name, picked.mapID, picked.npcID))
    assert(Nav.GetFocus().npcID == picked.npcID and db.mobPickID["MiningHordeAlt2:7"] == picked.npcID)
    chooseMine("奥特兰克东洞", 1416, 2252)
    chooseMine("跟随主线", 1417, 2556)
    chooseMine("奥特兰克北洞", 1416, picked.npcID)
    assert(Nav.GoToCamp(arathi, {mapID=picked.mapID, x=picked.x, y=picked.y, name=picked.name,
        npcID=picked.npcID, mobHi=picked.hi, seg=arathi}))
    assert(Core.ActiveMine(arathi) == arathi.steps[2] and Core.GetSegMobs(arathi)[1].mapID == 1416,
        "clicking a map pin lost the selected mining area")

    level = 38
    local playerMap = 1416
    C_Map.GetBestMapForUnit = function() return playerMap end
    loadModule("Travel")
    assert(IL.Travel.Plan(1416, 1418, 39, "Horde"), "missing Alterac to Badlands transfer")
    assert(nativeWaypoint and nativeWaypoint.uiMapID == 1416)
    level = 39
    IL.Efficiency.OnLevelUp(level)
    local shared = assert(IL.UI.CurrentSeg())
    assert(Core.GetSegKey(shared) == "MiningHorde:8" and Nav.IsAutoRunning() and not Nav.HasHold(shared),
        "leveling out of the alternative failed to resume the Horde route")
    local _, transfer = Nav.GetGuidance()
    assert(transfer and Nav.GetFocus().mapID == 1418, "the level 39 transfer did not target the Badlands")
    assert(not nativeWaypoint, "the old Alterac waypoint persisted during the Badlands transfer")

    local personalWaypoint = UiMapPoint.CreateFromCoordinates(1416, .5, .4)
    nativeWaypoint = personalWaypoint
    assert(Nav.StartAuto(shared, "Horde", true) and nativeWaypoint == personalWaypoint,
        "inter-zone navigation removed the player's waypoint")
    playerMap = 1418
    autoTick()
    assert(nativeWaypoint == personalWaypoint, "arrival in the Badlands overwrote the player's waypoint")
    nativeWaypoint = nil
    autoTick()
    assertFocus(assert(Nav.GetPoint(shared, 1, "Horde")))

    -- A working addon arrow must not mask a deferred native waypoint.
    function hbd:GetWorldCoordinatesFromZone(x, y) return x * 1000, y * 1000, 0 end
    nativeWaypoint = personalWaypoint
    assert(Nav.StartAuto(shared, "Horde", true) and Nav.GetGuidance() and nativeWaypoint == personalWaypoint)
    nativeWaypoint = nil
    autoTick()
    assert(nativeWaypoint and nativeWaypoint.uiMapID == 1418, "native waypoint did not resume alongside the arrow")
    hbd.GetWorldCoordinatesFromZone = nil

    -- A manual detour must expire without turning automatic follow back on.
    Nav.SetFollow(false)
    assert(not nativeWaypoint, "stopping follow left a supertracked addon waypoint")
    level, playerMap = 38, 1416
    IL.UI.ApplyCurrentRoute(true)
    chooseMine("奥特兰克东洞", 1416, 2252)
    level = 39
    IL.Efficiency.OnLevelUp(level)
    assert(not db.navFollow and not Nav.IsAutoRunning() and not Nav.HasHold(arathi)
        and not Nav.GetGuidance() and not nativeWaypoint and Nav.GetFocus().mapID == 1418,
        "a manual mining stop survived the level change with follow disabled")

    -- The old automatic target is still safe at 39, but the new route is not.
    level, playerMap, db.useLevelGap, db.levelGap = 38, 1417, true, 3
    Nav.SetFollow(true)
    IL.UI.ApplyCurrentRoute(true)
    assertFocus(assert(Nav.GetPoint(arathi, 1, "Horde")))
    level = 39
    IL.Efficiency.OnLevelUp(level)
    assert(db.navFollow and not Nav.IsAutoRunning() and not nativeWaypoint and not Nav.GetFocus(),
        "Arathi remained marked when the Badlands failed the level gap")
    db.useLevelGap, db.levelGap = oldUseGap, oldGap
    C_Map.GetBestMapForUnit, IL.Travel, IL.Efficiency = originalMap, originalTravel, originalEfficiency
    Nav.SetFollow(false)
    findButton(originalLine, openRouteChoices(IL_LineSelect)):Click()
    local legacy = assert(IL.UI.CurrentSeg())
    local legacyPoint, sharedPoint = Nav.GetPoint(legacy, 1, "Horde"), Nav.GetPoint(shared, 1, "Horde")
    assert(db.startLine == "Mining" and shared ~= legacy and legacyPoint and sharedPoint
        and legacyPoint.mapID == 1418 and sharedPoint.mapID == legacyPoint.mapID
        and sharedPoint.x == legacyPoint.x and sharedPoint.y == legacyPoint.y,
        "the two mining lines did not converge at the same Badlands stop")
    findButton(hordeLine, openRouteChoices(IL_LineSelect)):Click()
    assert(IL.UI.CurrentSeg() == shared and not db.navFollow and not Nav.IsAutoRunning(),
        "switching back to Horde mining lost the segment or resumed navigation")
    IL.UI.SetRouteAuto()
    assert(db.startLine == "HordeDurotar", "switching between mining lines lost the previous starter line")

    UnitFactionGroup = function() return "Alliance" end
    UnitRace = function() return "Human", "Human" end
    db.faction, db.startLine = "Alliance", "AllianceElwynn"
    IL.UI.SetRouteAuto()
    local menu = openRouteChoices(IL_LineSelect)
    assert(lookupButton(originalLine, menu) and not lookupButton(hordeLine, menu),
        "the Alliance line selector exposed the Horde mining route")
    menu:Hide()
    IL.UI.ShowRoutePicker()
    menu = openLineMenu()
    assert(lookupButton(originalLine, menu) and not lookupButton(hordeLine, menu),
        "the Alliance route library exposed the Horde mining route")
    IL_RoutePicker:Hide()

    Nav.ClearFocus()
    Nav.ClearMarks()
    UnitFactionGroup, UnitRace = originalFaction, originalRace
    db.faction, db.startLine = "Horde", "HordeDurotar"
    IL.UI.SetRouteAuto()
    IL_MainFrame:Hide()
    level = 10
end
checkHordeMiningRoute()
print("Horde mining faction visibility, route switching and alternate navigation passed")

local function checkPicker()
    local b = CreateFrame("Button")
    local seen = {name="老杂斑野猪", id=3100, n=2, pts={{25,32,100},{26,33,110}}}
    IL.UI.SetPointButton(b, seen, 1411, 25, 32)
    local pts = Core.GetMobSpawns(b.preview)
    assert(#pts == 4 and pts[1]==25 and pts[4]==33 and b.preview.npcID==3100,
        "personal scan preview lost its observations or ID")
    IL.UI.SetPointButton(b, {npcID=999999,name="test",n=23}, 1411, 23, 35)
    assert(b.preview.n == 1, "preview advertises unavailable spawn points")

    assert(IL.UI.SetRouteKey("GoldHumanoid:1"))
    assert(IL.DB.startLine == "GoldHumanoid", "fixed gold route still uses a normal plan")
    assert(IL.UI.SetRouteKey("HordeDurotar:1"))
    assert(IL.DB.startLine ~= "GoldHumanoid", "manual ordinary route left gold mode active")
    IL.UI.ShowRoutePicker()
    local frameCount = #allFrames
    IL.UI.RefreshRoutePicker()
    assert(#allFrames == frameCount, "refresh leaked route buttons")
    local requested
    IL.WorldMap = {RequestMap = function(id) requested = id end}
    IL.DB.customPoints = {["HordeDurotar:1-1"]={mapID=1412, x=35, y=42}}
    IL.UI.FocusRoute(IL.UI.CurrentSeg())
    assert(requested == 1412 and Nav.GetFocus().mapID == requested, "map ignored a cross-zone custom step")
    IL.WorldMap, IL.DB.customPoints = nil, nil

    SlashCmdList = {}
    local after = C_Timer.After
    C_Timer.After = noop
    loadModule("InfiniteLeveling")
    C_Timer.After = after
    level = 5
    local refreshed
    IL.Efficiency = {Refresh = function() refreshed = IL.DB.hardcore end,
        InCombat = function() return false end, Get = noop}
    IL.DB.navFollow = true
    assert(Nav.StartAuto(IL.UI.CurrentSeg(), "Horde", true))
    assert(nativeWaypoint)
    SlashCmdList.INFINITELEVELING("line HardcoreHorde")
    assert(not nativeWaypoint and not Nav.IsAutoRunning(), "slash switch retained an unsafe route")
    assert(refreshed, "slash switch left the dynamic recommendation stale")
    IL.Efficiency = nil
    IL.UI.ShowRoutePicker()
    local activeMenu = openLineMenu()
    assert(findButton("一命安全线", activeMenu).selected, "picker does not reflect the active route")
    activeMenu:Hide()
    IL.DB.navFollow = false
    level = 10
    IL.UI.SetRouteAuto()
end
checkPicker()
print("personal previews, picker reuse and slash switching passed")

local pickID=3100
local sample
for _,r in ipairs(IL.ZoneData.ALL[1411]) do
    if r[7]==pickID then sample={lo=r[1],hi=r[2],name=r[3],x=r[4],y=r[5],n=r[6],npcID=r[7],mapID=1411};break end
end
assert(sample)
local points=Core.GetMobSpawns(sample)
local expected=#points/2
assert(expected>1)
local map=1411
local canvas=CreateFrame("Frame")
WorldMapFrame=CreateFrame("Frame")
function WorldMapFrame:GetMapID() return map end
function WorldMapFrame:SetMapID(id) map=id end
function WorldMapFrame:GetCanvas() return canvas end
loadModule("WorldMap")
local WM=IL.WorldMap

do
    local oldBestMap, oldMapInfo = C_Map.GetBestMapForUnit, C_Map.GetMapInfo
    local oldZoneText, oldInInstance = GetZoneText, IsInInstance
    local playerMap, playerZone, instance = 1411, "杜隆塔尔", false
    C_Map.GetBestMapForUnit = function() return playerMap end
    C_Map.GetMapInfo = function(id)
        return {mapID=id, mapType=instance and 4 or 3, name=id == playerMap and playerZone}
    end
    GetZoneText = function() return playerZone end
    IsInInstance = function() return instance, instance and "party" or "none" end
    level = 12
    assert(Core.SetSpecialLine("MiningHorde"))
    local mining = assert(IL.UI.CurrentSeg())

    WorldMapFrame:Show()
    assert(Nav.GoToStep(mining, 3))
    assert(map == 1413, "outdoor mapType=Zone prevented the open map from following the Barrens alternative")
    local panel = CreateFrame("Frame")
    WM.OpenFocus(panel)
    assert(not panel:IsShown() and WorldMapFrame:IsShown())
    WorldMapFrame:Hide()
    assert(panel:IsShown() and Nav.GetFocus().mapID == 1413, "closing the mining map lost the selected alternative")

    map, playerMap, playerZone = 1454, 1454, "奥格瑞玛"
    WorldMapFrame:Show()
    assert(Nav.GoToStep(mining, 3))
    assert(map == 1454 and WM.PlayerArea() == "city", "route autofocus overrode the capital map")
    instance, map, playerMap, playerZone = true, 240, 240, "哀嚎洞穴"
    Nav.SetFocusStep(mining, 3, "Horde")
    assert(map == 240 and WM.PlayerArea() == "instance", "route autofocus overrode the dungeon map")

    C_Map.GetBestMapForUnit, C_Map.GetMapInfo = oldBestMap, oldMapInfo
    GetZoneText, IsInInstance = oldZoneText, oldInInstance
    Core.UseOptimalRoute()
    Nav.ClearFocus()
    Nav.ClearMarks()
    map, level = 1411, 10
end

do
    local originalAfter = C_Timer.After
    local delayed = {}
    C_Timer.After = function(_, fn) delayed[#delayed + 1] = fn end
    local panel = CreateFrame("Frame")
    Nav.SetFocus(1411, 50, 45, "test")
    WM.OpenFocus(panel)
    assert(WorldMapFrame:IsShown() and not panel:IsShown(), "map pins overlap the settings panel")
    WorldMapFrame:Hide()
    assert(panel:IsShown(), "closing the map did not restore the settings panel")
    WM.RequestMap(1412)
    for _,fn in ipairs(delayed) do fn() end
    assert(map==1411 and not WorldMapFrame:IsShown(), "late refresh switched maps after close")
    WM.RequestMap(nil)
    WorldMapFrame:Show()
    C_Timer.After = originalAfter
    Nav.ClearFocus()
end

level, map = 6, 1412
assert(Core.SetHardcore(true))
local oneLifeRoute = assert(IL.UI.CurrentSeg())
Nav.StopAuto()
Nav.SetFocusStep(oneLifeRoute, 1, "Horde")
WM.RefreshPinsNow()
local routePin
for _, f in ipairs(allFrames) do
    if f.kind=="Button" and f.parent==canvas and f.tipTitle and f.tipTitle:match("^1%. ") and f:IsShown() then
        routePin = f
    end
end
assert(routePin, "expected a visible route pin")
ILRDB = {scan={maps={[1412]={mobs={[2955]={hi=4}}}}}}
Nav.FollowActive(oneLifeRoute, "Horde")
assert(not routePin:IsShown(), "route pin still shown after its mob became unsafe")
ILRDB = nil
IL.DB.faction, map = "Alliance", 1426
local camp
for _, row in ipairs(IL.ZoneData.CAMPS[map]) do
    if row[5] == "壮实的石腭怪" then camp = row; break end
end
assert(camp)
nativeWaypoint = nil
assert(WM.PickCamp(map, camp))
ILRDB = {scan={maps={[1426]={mobs={[724]={hi=4}}}}}}
assert(not WM.PickCamp(map, camp), "camp menu navigated to a mob with an unsafe recorded level")
Nav.FollowActive(IL.UI.CurrentSeg(), "Alliance")
assert(not nativeWaypoint, "unsafe camp waypoint remained active")
ILRDB = nil
IL.DB.faction = "Horde"
Core.UseOptimalRoute()
level, map = 10, 1411

local seg=assert(IL.UI.CurrentSeg())
local function pinCount()
    local n, total, first=0,0
    for _,f in ipairs(allFrames) do
        if f.kind=="Button" and f.width==7 then
            if f.shown then n=n+1;first=first or f end
            total=total+1
        end
    end
    return n,total,first
end
IL.DB.navFollow = true
nativeWaypoint = nil
assert(Nav.StartAuto(seg, "Horde", true))
WM.OpenPreview(sample)
local n,total,first=pinCount()
assert(n==expected and total==expected)
first.scripts.OnClick(first)
assert(nativeWaypoint.position.x==points[1]/100 and nativeWaypoint.position.y==points[2]/100)
assert(Nav.GetFocus().npcID==pickID and not Nav.IsAutoRunning())
assert(not Nav.FollowActive(seg, "Horde"))

Nav.ClearHold()
assert(Nav.StartAuto(seg, "Horde", true))
local representative
for _, f in ipairs(allFrames) do
    if f.kind == "Button" and f.width == 40 and f.shown then representative=f end
end
assert(representative)
representative.scripts.OnClick(representative)
assert(Nav.GetFocus().x == sample.x and Nav.GetFocus().y == sample.y)
assert(not Nav.IsAutoRunning() and not Nav.FollowActive(seg, "Horde"),
    "representative mob pin click did not take over auto navigation")

WorldMapFrame:Hide()
WM.RefreshMobPin()
assert(pinCount()==0)
WorldMapFrame:Show()
WM.RefreshMobPin()
assert(pinCount()==0, "opening the map restored the dismissed preview")
WM.OpenPreview(sample)
local n2,total2=pinCount()
assert(n2==expected and total2==expected)
level = 6
assert(Core.SetHardcore(true))
assert(mapTick, "preview did not start the map refresh ticker")
mapTick()
assert(pinCount()==0, "ordinary-mode preview still shows unsafe mob pins after switching to hardcore")
Core.UseOptimalRoute()
level = 10
canvas:SetSize(0, 0)
WM.RefreshMobPin()
canvas:SetSize(800, 600)
WM.RefreshMobPin()
assert(pinCount()==expected, "preview lost spawn pins when the map canvas became ready")
local personal = {mapID=sample.mapID,x=sample.x,y=sample.y,name=sample.name,npcID=sample.npcID,
    lo=sample.lo,hi=sample.hi,n=1,pts={{11,22}}}
WM.OpenPreview(personal)
local personalCount, _, personalPin = pinCount()
assert(personalCount==1, "personal preview reused the built-in spawn pins")
personalPin.scripts.OnClick(personalPin)
assert(nativeWaypoint.position.x==.11 and nativeWaypoint.position.y==.22)
print("selected mob map displays and reuses " .. expected .. " clickable spawn pins")
