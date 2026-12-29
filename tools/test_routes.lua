-- Run from the addon directory with Lua 5.1.
local level = 40
sort = table.sort
floor, max, min = math.floor, math.max, math.min
local IL = { DB = { faction = "Horde", startLine = "HordeDurotar", routeMode = "optimal" } }
IL.PlayerLevel = function() return level end
function UnitRace() return "Orc", "Orc" end
IL.RaceLine = { Orc = "HordeDurotar" }

local function segment(minL, maxL, hi, name, map, hardcore)
    return { minL = minL, maxL = maxL, mobLo = hi - 1, mobHi = hi, mob = name, day = 1,
        mapID = map, hardcore = hardcore,
        steps = { { name = "Map-" .. name, mapID = map, x = 30, y = 40, lvHi = hi } } }
end
local ordinary = segment(31, 60, 40, "Wolf", 1)
local gold = segment(31, 60, 40, "Bandit", 1)
local horde = segment(39, 40, 35, "Wolf", 1, true)
local alliance = segment(39, 40, 35, "Wolf", 2, true)
local unsafe = segment(39, 40, 37, "Boar", 1, true)
local mulgore = segment(31, 60, 40, "Wolf", 2)
IL.Routes = { HordeDurotar = { ordinary }, HordeMulgore = { mulgore },
    AllianceElwynn = { ordinary }, Shared = { ordinary },
    GoldHumanoid = { gold }, HardcoreHorde = { horde, unsafe }, HardcoreAlliance = { alliance } }
IL.RouteLines = {
    { key = "HordeDurotar", faction = "Horde" }, { key = "AllianceElwynn", faction = "Alliance" },
    { key = "HordeMulgore", faction = "Horde" },
    { key = "Shared", faction = "All" }, { key = "GoldHumanoid", faction = "All", gold = true },
    { key = "HardcoreHorde", faction = "Horde", hardcore = true },
    { key = "HardcoreAlliance", faction = "Alliance", hardcore = true },
}
IL.ZoneData = {
    ALL = {
        [1] = { { 34, 35, "Wolf", 10, 20, 4, 1 }, { 34, 35, "Wolf", 60, 60, 6, 2 },
            { 34, 38, "Boar", 20, 30, 4, 3 }, { 38, 40, "Bandit", 30, 40, 2, 4 } },
    },
    MOBS = { [1] = { { 34, 35, "Boar", 3 }, { 33, 39, "Harpy", 5 } } },
    CAMPS = { [1] = { { 20, 30, 34.5, 4, "Boar", 34, 35 } } },
    SCAN = { [1] = { mobs = { [1] = { 34, 35, "Wolf", "", 0, 0, 10, 20, 4, 0 } } } },
    GetSpawns = function(map, id)
        if map == 1 and id == 1 then return { 10, 20, 30, 40 } end
    end,
}
IL.MobType = { Kind = function(name) return name == "Bandit" and "h" or "b" end }
assert(loadfile("Core.lua"))("InfiniteLeveling", IL)
local C = IL.Core
assert(C.GetActiveRoute(40, "Horde") == ordinary)
assert(C.SetGoldLine(), "gold mode must be selectable")
assert(C.GetActiveRoute(55, "Horde") == gold)
local humanoids = C.GetSegMobs(gold, "map")
assert(#humanoids == 1 and humanoids[1].name == "Bandit", "gold route must keep humanoid targets")
assert(C.UseOptimalRoute() == "HordeDurotar")
assert(C.GetActiveRoute(40, "Horde") == ordinary)
IL.DB.startLine = "HordeMulgore"
assert(C.SetGoldLine() and C.SetGoldLine())
IL.DB = { faction = "Horde", startLine = IL.DB.startLine,
    ordinaryStartLine = IL.DB.ordinaryStartLine, routeMode = "optimal" }
assert(C.UseOptimalRoute() == "HordeMulgore", "gold mode lost the chosen ordinary line on relog")
assert(C.GetActiveRoute(40, "Horde") == mulgore)
assert(C.SetGoldLine() and C.SetHardcore(true))
assert(C.UseOptimalRoute() == "HordeMulgore", "switching through hardcore lost the chosen ordinary line")
assert(C.SetGoldLine())
IL.DB.startLine = "HordeDurotar"
assert(C.UseOptimalRoute() == "HordeDurotar", "selecting a different ordinary line must override the saved one")
assert(C.SetGoldLine())
IL.DB.forceMap, IL.DB.routeKey = gold.mapID, "GoldHumanoid:1"
assert(C.GetActiveRoute(40, "Horde") == gold, "choosing a gold route segment dropped gold mode")
IL.DB.routeMode, IL.DB.routeKey, IL.DB.forceMap = "map", nil, 1
assert(C.GetActiveRoute(40, "Horde") ~= gold, "independent map choice must not select a gold segment")
C.UseOptimalRoute()
IL.DB.routeMode, IL.DB.routeKey = "manual", "HardcoreHorde:1"
assert(C.GetActiveRoute(40, "Horde") == ordinary, "manual ordinary mode must not activate a hardcore segment")

assert(C.SetHardcore(true))
assert(C.GetActiveRoute(40, "Horde") == horde)
assert(C.GetActiveRoute(40, "Alliance", { hardcore = true, faction = "Alliance" }) == alliance)
IL.DB.forceMap, IL.DB.routeKey, IL.DB.routeMode = 1, "HordeDurotar:1", "manual"
assert(C.GetActiveRoute(1, "Horde") == nil and C.GetActiveRoute(5, "Horde") == nil)
assert(C.GetActiveRoute(40, "Horde") == horde, "hardcore must take precedence over manual selections")
assert(#C.RankRoutes(5, "Horde") == 0)
for _, row in ipairs(C.RankRoutes(40, "Horde")) do assert(row.seg == horde) end

local mobs = C.GetSegMobs(horde, "seg")
assert(#mobs == 2, "unsafe database, camp and supplemental rows must not bypass the filter")
assert(mobs[1].npcID == 1 and mobs[1].x == 30 and mobs[1].y == 40, "step and first matching mob must agree")
assert(mobs[1].measured == nil, "static imports must not claim player observations")
assert(#C.GetMobSpawns(mobs[1]) == 4)
assert(#C.GetMobSpawns(mobs[2]) == 2, "representative-point fallback")
assert(#C.GetMobSpawns({ noPos = true }) == 0)
assert(not C.SetMobPick(horde, "Boar", 1, 3))
assert(C.SetMobPick(horde, "Wolf", 1, 2))
assert(C.GetMobPoint(horde, "Wolf").npcID == 2, "same-name mobs must retain selected NPC ID")
assert(C.SetMobPick(horde, nil) and IL.DB.mobPickID["HardcoreHorde:1"] == nil)
horde.steps[1].npcID = 1
ILRDB = { scan = { maps = { [1] = { mobs = { [1] = { hi = 39 } } } } } }
assert(not C.SetMobPick(horde, "Wolf", 1, 1), "local scan upper bound must immediately exclude a target")
assert(not C.MatchSegMob(horde, "Map-Wolf"), "bound unsafe step matched another NPC with the same name")
assert(C.SetMobPick(horde, "Wolf", 1, 2), "same-name NPC IDs retain their own upper bounds")
ILRDB = nil
IL.DB.mobPts = { [1] = { Wolf = { 70, 80, 34, 35 } } }
C.ClearMobCache()
assert(C.SetMobPick(horde, "Wolf", 1, 1))
assert(C.GetMobPoint(horde, "Wolf").x == 70, "player coordinates take precedence over route step")
IL.DB.campLv = { ["HardcoreHorde:1"] = { lo = 35, hi = 38, n = 1 } }
assert(C.GetActiveRoute(40, "Horde") == nil, "an observed higher camp level overrides the route upper bound")
IL.DB.hardcore = false
assert(#C.GetSegMobs(ordinary, "map") == 5, "ordinary map scope still shows higher-level mobs")
IL.DB.mobPts = nil
local targetID, targetX = 2, 81
UnitExists = function(unit) return unit == "target" end
UnitName = function() return "Wolf" end
IL.APINum = function() return 35 end
IL.IsSecret = function() return false end
IL.NpcIdOf = function() return targetID end
IL.Num = tonumber
IL.Nav = { GetPlayerPos = function() return 1, targetX, 82 end }
assert(C.MarkMobHere())
assert(C.SetMobPick(ordinary, "Wolf", 1, 2))
assert(C.GetMobPoint(ordinary, "Wolf").x == 81, "calibration went to the wrong same-name NPC")
targetID, targetX = 1, 71
assert(C.MarkMobHere())
assert(C.GetMobPoint(ordinary, "Wolf").x == 81, "calibrating another NPC overwrote the chosen spawn")
assert(C.SetMobPick(ordinary, "Wolf", 1, 1))
assert(C.GetMobPoint(ordinary, "Wolf").x == 71)
local calibrated = IL.DB.mobPts
IL.DB.mobPts = { [1] = true }
assert(not C.MarkMobHere() and IL.DB.mobPts[1] == true, "overwrote a damaged calibration map")
IL.DB.mobPts = calibrated
UnitExists, UnitName = nil, nil
IL.DB.mobPts[1][1] = false
C.ClearMobCache()
assert(C.GetMobPoint(ordinary, "Wolf").x == 30, "broken personal point hid the default step")
ordinary.minL = 41
assert(C.SetMobPick(ordinary, "Bandit", 1, 4))
C.SetMobScope("seg")
local pinned = C.GetMobPoint(ordinary, "Bandit")
assert(pinned and pinned.npcID == 4, "filtering the list lost the locked navigation target")
C.SetMobScope("map")
ordinary.minL = 31

-- Preferred monster types reorder eligible candidates, while the level gap is a strict filter.
local function AssertRouteOptimization()
    IL.DB = { faction = "Horde", startLine = "HordeDurotar", routeMode = "optimal", mobScope = "map" }
    IL.ZoneData.health = { [1] = 200, [2] = 2000, [3] = 300, [4] = 10000 }
    assert(loadfile("Efficiency.lua"))("InfiniteLeveling", IL)
    local efficiency = IL.Efficiency
    C.ClearMobCache()
    local previous = assert(efficiency.Choose(ordinary, level))
    assert(previous.npcID == 3, "ordinary recommendation must favor the higher XP rate")
    IL.DB.preferHumanoid = true
    C.ClearMobCache()
    local human = assert(efficiency.Choose(ordinary, level, previous))
    assert(human.npcID == 4, "eligible humanoid must outrank the previous non-humanoid")
    assert(human.alternatives[1].npcID == 3, "non-humanoid must remain an eligible fallback")

    IL.DB.useLevelGap, IL.DB.levelGap = true, 4
    C.ClearMobCache()
    efficiency.Refresh(level, "style")
    local safe = assert(efficiency.Get(ordinary), "compatible monsters more than three levels lower must be considered")
    assert(safe.npcID == 1 and safe.hi == 35, "the highest monster level must fit the selected gap")
    ILRDB = { scan = { maps = { [1] = { mobs = { [1] = { hi = 37 } } } } } }
    assert(not efficiency.Get(ordinary), "updated scan must block a cached recommendation")
    C.ClearMobCache()
    efficiency.Refresh(level, "style")
    assert(efficiency.Get(ordinary).npcID == 2, "same-name fallback must use its own known level")
    IL.DB.levelGap = 6
    C.ClearMobCache()
    efficiency.Refresh(level, "style")
    assert(not efficiency.Get(ordinary), "no recommendation may exceed the stricter gap")
    ILRDB = nil
end
AssertRouteOptimization()

-- Exercise the packaged routes through the same decoder that WoW uses.
local metadata = {}
for line in io.lines("InfiniteLeveling.toc") do
    local key, value = line:match("^## (X%-IL%-[%w-]+): (.+)$")
    if key then metadata[key] = value end
end
GetAddOnMetadata = function(_, key) return metadata[key] end
local merged = { PlayerLevel = function() return level end }
for _, module in ipairs({ "Data", "Config", "ZoneData", "MobType", "Core" }) do
    assert(loadfile(module .. ".lua"))("InfiniteLeveling", merged)
end

local mergedCore = merged.Core
local function AssertStepAndListAgree(seg)
    local step = seg.steps[1]
    local mob = mergedCore.MatchSegMob(seg, step.name)
    assert(mob, step.name)
    assert(mob.x == step.x and mob.y == step.y, step.name)
end
for _, faction in ipairs({ "Horde", "Alliance" }) do
    merged.DB = { faction = faction, startLine = "Shared", routeMode = "optimal" }
    for lv = 1, 60 do
        level = lv
        local seg = assert(mergedCore.GetActiveRoute(lv, faction))
        local _, _, key = mergedCore.GetSegKey(seg)
        assert(seg.minL <= lv and lv <= seg.maxL, "Shared missing starter at " .. lv)
        if lv <= 30 then
            assert(mergedCore.GetLineDef(key).faction == faction)
        else
            assert(key == "Shared", "shared plan kept a starter segment at " .. lv)
        end
    end
    merged.DB = { faction = faction, startLine = faction == "Horde" and "HordeDurotar" or "AllianceElwynn",
        routeMode = "optimal" }
    assert(mergedCore.SetGoldLine())
    local goldPlan = mergedCore.BuildOptimalPlan(faction)
    assert(#goldPlan == 15)
    for _, seg in ipairs(goldPlan) do
        level = seg.minL
        for _, mob in ipairs(mergedCore.GetSegMobs(seg, "map")) do
            assert(mob.kind == "h")
        end
        AssertStepAndListAgree(seg)
    end
    assert(mergedCore.SetHardcore(true))
    assert(#mergedCore.BuildOptimalPlan(faction) == 28)
    for playerLevel = 1, 60 do
        level = playerLevel
        local seg = mergedCore.GetActiveRoute(level, faction)
        if level < 6 then
            assert(seg == nil)
        else
            assert(seg and seg.hardcore and mergedCore.HardcoreSafe(seg.mobHi, level))
            for _, mob in ipairs(mergedCore.GetSegMobs(seg, "map")) do
                assert(mergedCore.HardcoreMobSafe(mob, level))
            end
            AssertStepAndListAgree(seg)
        end
    end
end
-- Ordinary routes must still feed the local travel, camp and XP efficiency systems.
for _, module in ipairs({"Travel", "CampIntel", "Strategy", "Efficiency"}) do
    assert(loadfile(module .. ".lua"))("InfiniteLeveling", merged)
end
function wipe(t) for k in pairs(t) do t[k] = nil end end
local choices, dynamic = 0, 0
for _, line in ipairs(merged.RouteLines) do
    if not line.hardcore and not mergedCore.IsSpecialLine(line.key) and line.faction ~= "All" then
        merged.DB = { faction = line.faction, startLine = line.key, routeMode = "optimal" }
        for lv = 1, 60 do
            level = lv
            local seg = assert(mergedCore.GetActiveRoute(lv, line.faction))
            assert(not seg.hardcore and not seg.humanoid and seg.minL <= lv and lv <= seg.maxL, line.key .. lv)
            assert(mergedCore.GetRouteByKey(mergedCore.GetSegKey(seg)) == seg)
            local best = merged.Efficiency.Choose(seg, lv)
            if best then
                assert(best.mapID == (seg.mapID or seg.steps[1].mapID) and best.rate > 0)
                dynamic = dynamic + 1
            end
            choices = choices + 1
        end
    end
end
assert(choices == 360 and dynamic > 0)
merged.DB = { faction = "Horde", startLine = "HordeMulgore", routeMode = "optimal" }
assert(mergedCore.SetGoldLine())
local goldPlan = mergedCore.BuildOptimalPlan("Horde")
local oldGold = goldPlan[1]
merged.DB.forceMap, merged.DB.routeKey = oldGold.steps[1].mapID, mergedCore.GetSegKey(oldGold)
level = oldGold.maxL + 1
merged.Efficiency.OnLevelUp(level)
local newGold = assert(mergedCore.GetActiveRoute(level, "Horde"))
assert(newGold ~= oldGold and newGold.humanoid, "leveling past a pinned gold segment left gold mode")
assert(mergedCore.UseOptimalRoute() == "HordeMulgore")
assert(mergedCore.XPDeltaToBase(250, 250) == 125)
print("OK: 360 ordinary level choices, 120 shared level choices, 110 hardcore levels, 30 gold segments, spawn fallback, mob picks and XP")

for _, player in ipairs({ { "Horde", "Orc", 1411 }, { "Alliance", "Human", 1429 } }) do
    local faction, race, startingMap = unpack(player)
    UnitRace = function() return race, race end
    local addon = { Routes = merged.Routes, RouteLines = merged.RouteLines, RaceLine = merged.RaceLine,
        ZoneData = merged.ZoneData, DB = { faction = faction, routeMode = "optimal" } }
    assert(loadfile("Core.lua"))("InfiniteLeveling", addon)
    local core = addon.Core
    assert(core.SetSpecialLine("Mining"))
    local plan = core.BuildOptimalPlan(faction)
    assert(#plan == 13 and plan[1].mapID == startingMap)
    for playerLevel = 1, 60 do
        level = playerLevel
        local hits = 0
        for _, seg in ipairs(plan) do
            if level >= seg.minL and level <= seg.maxL then hits = hits + 1 end
        end
        assert(hits == 1, "mining segments must cover each player level exactly once")
        local selected = assert(core.GetActiveRoute(level, faction))
        assert(selected.mining and selected.minL <= level and selected.maxL >= level)
        assert(core.GetRouteByKey(core.GetSegKey(selected)) == selected)
        if level >= 56 then
            assert(selected.mapID == 2482 and selected.steps[1].mapID == 2482, "Hyjal must use its live UiMap ID")
        end
    end
end
print("OK: humanoid fallback, strict monster level gap, 120 mining level choices and Hyjal map ID")

-- 连续换线和换角色，覆盖首段缓存、等级衔接和两条线的独立存档键。
local boundaries = {1, 10, 15, 19, 24, 29, 35, 39, 44, 49, 56}
local maps = {1411, 1411, 1413, 1442, 1440, 1441, 1417, 1418, 1444, 1428, 2482}
for _, player in ipairs({{"Orc",1411}, {"Troll",1411}, {"Tauren",1412}, {"Scourge",1420}}) do
    local race, home = unpack(player)
    UnitRace = function() return race, race end
    merged.DB = { faction="Horde", startLine=merged.RaceLine[race], routeMode="optimal" }
    assert(mergedCore.SetSpecialLine("Mining"))
    local old = mergedCore.BuildOptimalPlan("Horde")
    assert(mergedCore.SetSpecialLine("MiningHorde"))
    local plan, key = mergedCore.BuildOptimalPlan("Horde")
    assert(key == "MiningHorde" and #plan == #boundaries and mergedCore.RouteModeName() == "部落采矿打怪线")
    assert(old ~= plan and old[1].maxL == 4 and plan[1].maxL == 9)
    for i, first in ipairs(boundaries) do
        local seg = plan[i]
        assert(seg.minL == first and seg.maxL == (boundaries[i+1] or 61) - 1)
        assert(seg.mapID == (i == 1 and home or maps[i]) and seg.steps[1].mapID == seg.mapID)
        if first >= 39 then
            local other = old[i+2]
            local a,b = seg.steps[1],other.steps[1]
            assert(other ~= seg and other.minL == first and a.mapID == b.mapID and a.x == b.x and a.y == b.y)
            assert(mergedCore.GetSegKey(other) == "Mining:" .. (i+2))
        end
        for lv = seg.minL, seg.maxL do
            level = lv
            merged.Efficiency.Refresh(lv, "route")
            assert(mergedCore.GetActiveRoute(lv, "Horde") == seg and not merged.Efficiency.Get(seg))
            assert(mergedCore.GetSegKey(seg) == "MiningHorde:" .. i)
        end
    end
    assert(mergedCore.UseOptimalRoute() == merged.RaceLine[race])
end
UnitRace = function() return "Human","Human" end
UnitFactionGroup = function() return "Alliance" end
merged.DB = {faction="Horde", startLine="MiningHorde", routeMode="manual", routeKey="MiningHorde:2", forceMap=1411}
mergedCore.SyncIdentity()
assert(merged.DB.startLine == "AllianceElwynn" and not merged.DB.routeKey and not merged.DB.forceMap)
assert(not mergedCore.SetSpecialLine("MiningHorde") and mergedCore.SetSpecialLine("Mining"))
print("OK: 240 Horde mining choices, four starting races, independent route keys and faction change")
