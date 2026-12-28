-- Run from the addon root with Lua 5.1. Client and SavedVariables are mocked.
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
function LibStub()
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
    function f:GetScale() return 1 end
    function f:GetFrameLevel() return self.frameLevel or 1 end
    function f:SetFrameLevel(l) self.frameLevel=l end
    function f:GetFrameStrata() return self.strata or "HIGH" end
    function f:SetFrameStrata(s) self.strata=s end
    function f:SetScript(name, cb) self.scripts[name]=cb end
    function f:HookScript(name, cb) self.scripts[name]=cb end
    function f:SetEnabled(on) self.disabled=not on end
    function f:IsShown() return self.shown end
    function f:Show() self.shown=true end
    function f:Hide() self.shown=false end
    function f:Disable() self.disabled=true end
    function f:Enable() self.disabled=false end
    function f:SetSelected(on) self.selected=on end
    function f:SetText(s) self.text=s end
    function f:CreateTexture() return CreateFrame("Texture",nil,self) end
    function f:CreateFontString() return CreateFrame("FontString",nil,self) end
    if name and not name:match("^%$") then _G[name] = f end
    allFrames[#allFrames+1] = f
    return f
end
function wipe(t) for k in pairs(t) do t[k]=nil end end
UIParent = CreateFrame("Frame")
IL.ActionButton = function(parent, text)
    local b=CreateFrame("Button",nil,parent)
    b:SetText(text)
    return b
end
IL.CloseButton = function(p) return CreateFrame("Button",nil,p) end
IL.ScrollFrame = function(p) return CreateFrame("ScrollFrame",nil,p) end
for _,k in ipairs({"BindWindowPosition","SetFont","ThemeText","ThemeSurface","SetButtonFont","FitBox","FadeIn"}) do IL[k]=noop end
IL.Truncate = function(label, value) label:SetText(value) end
IL.Palette = function() return {ink={1,1,1},on={0,0,0}} end
IL.OnPalette = function(_, paint) paint(IL.Palette()) end
loadModule("UI")
Core.GetPlayerState = function() return {level=level} end
Core.UseOptimalRoute()
IL.DB.navFollow=false
IL.UI.ShowRoutePicker()
local function findButton(label)
    local found
    for _, f in ipairs(allFrames) do
        if f.kind=="Button" and f.text==label and f.shown then assert(not found); found=f end
    end
    return assert(found)
end
local goldTab = findButton("人形怪打钱线")
goldTab.scripts.OnClick(goldTab)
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
local hardcoreTab = findButton("一命模式")
hardcoreTab.scripts.OnClick(hardcoreTab)
findButton("启用一命模式").scripts.OnClick()
assert(IL.DB.hardcore and IL.UI.CurrentSeg()==nil)
assert(findButton("此线路已启用").disabled)
findButton("全部路段").scripts.OnClick()
assert(findButton("全部路段").selected)
local autoOnlyRows = 0
for _, row in ipairs(allFrames) do
    if row.kind == "Button" and row.level and row.shown then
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
    if row.kind == "Button" and row.level and row.shown and row.selected then sharedRow = row end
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
print("route picker buttons switch gold and hardcore")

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
    assert(findButton("一命模式").selected, "picker does not reflect the active route")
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
    local originalAfter = C_Timer.After
    local delayed = {}
    C_Timer.After = function(_, fn) delayed[#delayed + 1] = fn end
    local panel = CreateFrame("Frame")
    Nav.SetFocus(1411, 50, 45, "test")
    WM.OpenFocus(panel)
    assert(WorldMapFrame:IsShown() and not panel:IsShown(), "map pins overlap the settings panel")
    WorldMapFrame:Hide()
    WorldMapFrame.scripts.OnHide()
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
