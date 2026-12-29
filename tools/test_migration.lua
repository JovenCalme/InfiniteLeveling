-- Run from the add-on directory with Lua 5.1.
SlashCmdList = {}
local events, scripts = {}, {}
function CreateFrame()
    return {
        RegisterEvent = function(_, event) events[event] = true end,
        IsEventRegistered = function(_, event) return events[event] end,
        SetScript = function(_, name, script) scripts[name] = script end,
    }
end

local il = {
    UpdateClassPalette = function() end,
    Palettes = { nv = true },
    IsSecret = function() return false end,
}
assert(loadfile("InfiniteLeveling.lua"))("InfiniteLeveling", il)

local function loadSave(db)
    ILDB = db
    scripts.OnEvent(nil, "ADDON_LOADED", "InfiniteLeveling")
    assert(il.DB == db)
    return db
end

local spiderPoint = { mapID = 1445, x = 33, y = 22 }
local dragonPoint = { mapID = 1445, x = 46, y = 66 }
local stoppedPoint = { mapID = 1411, x = 43, y = 55 }
local thirdPoint = { mapID = 1441, x = 63, y = 50 }
local crabPoint = { mapID = 1445, x = 60, y = 75 }
local changedPoint = { mapID = 1420, x = 44, y = 65 }
local sharedPoint = { mapID = 1451, x = 43, y = 46 }
local dragonSample = { lo = 41, hi = 43, n = 8 }
local retiredSample = { lo = 44, hi = 45, n = 5 }
local learned = { level = 40, values = { 156, 159 } }
local personalPoints = { [1445] = { ["暗雾纺丝者"] = { 33, 22, 37, 38 } } }
local scan = { ver = 1, maps = { [1445] = { mobs = {} } } }
local records = { level = { [40] = { time = 600 } } }
local junkList = { [1234] = true }
local efficiency = { level = 40, mobs = {} }
ILRDB = { scan = scan }

local upgraded = loadSave({
    routeSegVer = 4,
    routeMode = "manual",
    routeKey = "HordeDurotar:13",
    customPoints = {
        ["HordeDurotar:2-1"] = stoppedPoint,
        ["HordeDurotar:10-1"] = thirdPoint,
        ["HordeDurotar:12-1"] = spiderPoint,
        ["HordeDurotar:13-1"] = dragonPoint,
        ["HordeDurotar:14-1"] = crabPoint,
        ["manual:1445-1"] = spiderPoint,
        ["HordeTirisfal:3-2"] = changedPoint,
        ["Shared:7-3"] = sharedPoint,
    },
    campLv = { ["HordeDurotar:13"] = dragonSample, ["HordeDurotar:14"] = retiredSample },
    mobPick = { ["HordeDurotar:13"] = "火鬃招炎者", ["HordeDurotar:14"] = "污壳锐爪龙虾人" },
    mobPickMap = { ["HordeDurotar:13"] = 1445 },
    mobPickID = { ["HordeDurotar:13"] = 4331 },
    killLearn = learned,
    mobPts = personalPoints,
    records = records,
    mobEfficiency = efficiency,
    autoJunk = true,
    junkList = junkList,
})
assert(upgraded.routeSegVer == 5, "v4 saved routes should migrate to v5")
assert(upgraded.routeMode == "manual" and upgraded.routeKey == "HordeDurotar:14")
local points = upgraded.customPoints
assert(points["HordeDurotar:10-1"] == nil and points["HordeDurotar:10-3"] == thirdPoint)
assert(points["HordeDurotar:12-1"] == spiderPoint and points["HordeDurotar:13-1"] == nil)
assert(points["HordeDurotar:14-1"] == dragonPoint and points["HordeDurotar:15-1"] == crabPoint)
assert(points["Shared:7-3"] == sharedPoint and points["manual:1445-1"] == spiderPoint)
assert(upgraded.campLv["HordeDurotar:14"] == dragonSample and upgraded.campLv["HordeDurotar:15"] == nil)
assert(upgraded.mobPick["HordeDurotar:14"] == "火鬃招炎者" and upgraded.mobPick["HordeDurotar:15"] == "污壳锐爪龙虾人")
assert(upgraded.mobPickMap["HordeDurotar:14"] == 1445 and upgraded.mobPickID["HordeDurotar:14"] == 4331)
local archived = upgraded.routeEditsBeforeMerge[4]
assert(points["HordeDurotar:2-1"] == nil and archived.customPoints["HordeDurotar:2-1"] == stoppedPoint)
assert(archived.customPoints["HordeTirisfal:3-2"] == changedPoint)
assert(archived.campLv["HordeDurotar:14"] == retiredSample)
assert(upgraded.killLearn == learned and upgraded.mobPts == personalPoints and upgraded.records == records)
assert(upgraded.mobEfficiency == efficiency and upgraded.autoJunk and upgraded.junkList == junkList and ILRDB.scan == scan)
assert(loadfile("InfiniteLeveling.lua"))("InfiniteLeveling", il)
loadSave(upgraded)
assert(upgraded.routeKey == "HordeDurotar:14" and upgraded.customPoints == points
    and upgraded.routeEditsBeforeMerge[4] == archived)

local older = loadSave({
    routeSegVer = "3",
    routeKey = "AllianceElwynn:3",
    routeMode = "manual",
    mobPick = { ["AllianceElwynn:3"] = "old selection" },
    customPoints = { ["AllianceElwynn:3-1"] = spiderPoint, ["HordeMulgore:13-1"] = dragonPoint },
})
assert(older.routeSegVer == 5 and older.routeKey == nil and older.routeMode == "optimal")
assert(older.customPoints["AllianceElwynn:3-1"] == nil and older.customPoints["HordeMulgore:14-1"] == dragonPoint)
assert(older.routeEditsBeforeMerge[3].customPoints["AllianceElwynn:3-1"] == spiderPoint)
assert(older.routeEditsBeforeMerge[3].mobPick["AllianceElwynn:3"] == "old selection")
assert(older.routeEditsBeforeMerge[3].routeKey == "AllianceElwynn:3")

local preThree = loadSave({
    routeMode = "manual", routeKey = "HordeDurotar:13",
    customPoints = { ["HordeDurotar:13-1"] = dragonPoint },
})
assert(preThree.routeSegVer == 5 and preThree.routeKey == nil and preThree.routeMode == "optimal")
assert(preThree.customPoints == nil and preThree.routeEditsBeforeMerge[0].customPoints["HordeDurotar:13-1"] == dragonPoint)
local fresh = loadSave({})
assert(fresh.routeSegVer == 5 and fresh.routeEditsBeforeMerge == nil)

local malformed = loadSave({ routeSegVer = 4, routeMode = "manual", routeKey = {}, customPoints = 1 })
assert(malformed.routeKey == nil and malformed.routeMode == "optimal" and malformed.customPoints == nil)
assert(malformed.routeEditsBeforeMerge[4].customPoints == 1)

local malformedRows = loadSave({
    routeSegVer = 4,
    campLv = { ["HordeDurotar:13"] = true },
    customPoints = { ["HordeDurotar:13-1"] = 17 },
})
assert(malformedRows.campLv == nil and malformedRows.customPoints == nil,
    "malformed legacy entries must not reach the route or navigation readers")
assert(malformedRows.routeEditsBeforeMerge[4].campLv["HordeDurotar:13"] == true)
assert(malformedRows.routeEditsBeforeMerge[4].customPoints["HordeDurotar:13-1"] == 17)

local noVersion = loadSave({
    routeSegVer = 0/0,
    campLv = { ["HordeDurotar:13"] = dragonSample },
    customPoints = { ["manual:1445-1"] = dragonPoint },
})
assert(noVersion.routeSegVer == 5 and noVersion.customPoints["manual:1445-1"] == dragonPoint)
assert(noVersion.routeEditsBeforeMerge[0].campLv["HordeDurotar:13"] == dragonSample)

local malformedV5 = loadSave({
    routeSegVer = 5, routeMode = "manual", routeKey = {},
    campLv = { ["HordeDurotar:14"] = { lo = 42, hi = 45 } },
    customPoints = { ["HordeDurotar:14-1"] = dragonPoint, [11] = spiderPoint },
})
assert(malformedV5.routeKey == nil and malformedV5.routeMode == "optimal")
assert(malformedV5.campLv == nil and malformedV5.customPoints[11] == nil)
assert(malformedV5.customPoints["HordeDurotar:14-1"] == dragonPoint)
assert(malformedV5.routeEditsBeforeMerge[5].customPoints[11] == spiderPoint)
loadSave(malformedV5)
assert(malformedV5.customPoints["HordeDurotar:14-1"] == dragonPoint)

-- The original mining line, Horde line and manually selected branches must survive repeated loads.
local savedMining = {
    routeSegVer = 5, startLine = "MiningHorde", routeMode = "manual", routeKey = "MiningHorde:7",
    mobPick = { ["Mining:7"]="黑石兽人", ["MiningHorde:7"]="枯木猎头者", ["MiningHordeAlt2:7"]="巨型山地狮" },
    mobPickID = { ["MiningHorde:7"]=2556, ["MiningHordeAlt2:7"]=2407 },
    mobPickMap = { ["MiningHorde:7"]=1417, ["MiningHordeAlt2:7"]=1416 },
    customPoints = { ["MiningHorde:2-3"]={mapID=1413,x=57,y=23} },
}
loadSave(savedMining)
loadSave(savedMining)
assert(savedMining.startLine == "MiningHorde" and savedMining.routeKey == "MiningHorde:7")
assert(savedMining.mobPick["Mining:7"] == "黑石兽人" and savedMining.mobPick["MiningHorde:7"] == "枯木猎头者")
assert(savedMining.mobPickID["MiningHordeAlt2:7"] == 2407 and savedMining.mobPickMap["MiningHordeAlt2:7"] == 1416)
assert(savedMining.customPoints["MiningHorde:2-3"].mapID == 1413 and not savedMining.routeEditsBeforeMerge)

for _, version in ipairs({5, 6}) do
    local key = "HardcoreAlliance:2"
    local alreadyCurrent = loadSave({
        routeSegVer = version, hardcore = true, routeMode = "manual", routeKey = key,
        mobPick = { [key] = "壮实的石腭怪" },
        mobPickMap = { [key] = 1426 },
        mobPickID = { [key] = 724 },
        customPoints = { ["HordeDurotar:13-1"] = dragonPoint },
    })
    assert(alreadyCurrent.routeSegVer == version and alreadyCurrent.hardcore)
    assert(alreadyCurrent.routeKey == key and alreadyCurrent.routeEditsBeforeMerge == nil)
    assert(alreadyCurrent.mobPick[key] == "壮实的石腭怪" and alreadyCurrent.mobPickMap[key] == 1426
        and alreadyCurrent.mobPickID[key] == 724)
    assert(alreadyCurrent.customPoints["HordeDurotar:13-1"] == dragonPoint)
end
local future = loadSave({ routeSegVer = 6, customPoints = { [1426] = { map = 1426, x = 30, y = 20 } } })
assert(future.customPoints[1426].map == 1426 and future.routeEditsBeforeMerge == nil)

-- /il mobid supplies the player's map for NPCs found on multiple maps.
local printOutput = print
print = function() end
function UnitExists(unit) return unit == "target" end
il.NpcIdOf = function() return 3100 end
local called
il.Data = { NPC = function(id, map) called = { id, map } end }
C_Map = { GetBestMapForUnit = function(unit) assert(unit == "player"); return 1413 end }
SlashCmdList.INFINITELEVELING("mobid")
assert(called[1] == 3100 and called[2] == 1413)
C_Map.GetBestMapForUnit = function() error("unavailable map") end
SlashCmdList.INFINITELEVELING("mobid")
assert(called[1] == 3100 and called[2] == nil)

-- The ordinary-route slash commands must exit either special mode.
assert(loadfile("Core.lua"))("InfiniteLeveling", il)
function UnitRace() return "Orc", "Orc" end
il.RaceLine = { Orc = "HordeDurotar" }
il.RouteLines = {
    { key = "HordeDurotar", faction = "Horde", name = "Durotar" },
    { key = "HordeMulgore", faction = "Horde", name = "Mulgore" },
    { key = "GoldHumanoid", faction = "All", name = "Gold", gold = true },
    { key = "HardcoreHorde", faction = "Horde", name = "Hardcore", hardcore = true },
}
il.Routes = { GoldHumanoid = { {} }, HardcoreHorde = { {} } }
il.Core.PrintPlan = function() end
local function runCommand(command)
    SlashCmdList.INFINITELEVELING(command)
end
for _, command in ipairs({ "optimal", "best", "racereset", "routeauto" }) do
    for _, specialLine in ipairs({ "GoldHumanoid", "HardcoreHorde" }) do
        local db = loadSave({
            routeSegVer = 5, faction = "Horde", routeMode = "manual", routeKey = specialLine .. ":1",
            forceMap = 1411, startLine = specialLine, hardcore = specialLine == "HardcoreHorde",
        })
        runCommand(command)
        assert(not db.hardcore and db.startLine == "HordeDurotar", command)
        assert(db.routeMode == "optimal" and db.routeKey == nil and db.forceMap == nil, command)
    end
end
local lines = loadSave({ routeSegVer = 5, faction = "Horde", startLine = "HordeDurotar" })
runCommand("line HardcoreHorde")
assert(lines.hardcore and lines.startLine == "HordeDurotar")
runCommand("line GoldHumanoid")
assert(not lines.hardcore and lines.startLine == "GoldHumanoid")
runCommand("line HordeMulgore")
assert(not lines.hardcore and lines.startLine == "HordeMulgore")
print = printOutput
print("route save migration, route commands and /il mobid checks passed")

-- Optional full verification against the exact pre-merge release:
-- lua tools/test_migration.lua <4.52.13-directory> [new-directory]
local baseline = arg and arg[1]
if baseline then
    local function loadRoutes(root)
        local metadata = {}
        for line in io.lines(root .. "/InfiniteLeveling.toc") do
            local key, value = line:match("^## (X%-IL%-[^:]+):%s*(.-)%s*$")
            if key then metadata[key] = value end
        end
        function GetAddOnMetadata(_, key) return metadata[key] end
        local addon = {}
        if metadata["X-IL-Schema"] then assert(loadfile(root .. "/Data.lua"))("InfiniteLeveling", addon) end
        assert(loadfile(root .. "/Config.lua"))("InfiniteLeveling", addon)
        return addon
    end

    local function segmentMap(seg)
        return seg.mapID or (seg.steps[1] or {}).mapID or seg.mapName or seg.map
    end

    local function monsterSet(seg)
        local names = {}
        for name in seg.mob:gmatch("[^/]+") do
            names[#names + 1] = name:match("^%s*(.-)%s*$")
        end
        table.sort(names)
        return table.concat(names, "/")
    end

    local function targetName(step)
        return step.name and (step.name:match("^[^%-]+%-(.+)$") or step.name)
    end

    local old, new = loadRoutes(baseline), loadRoutes(arg[2] or ".")
    local saved = { routeSegVer = 4, mobPick = {}, campLv = {}, customPoints = {} }
    local oldSegments = {}
    for _, definition in ipairs(old.RouteLines) do
        for index, seg in ipairs(old.Routes[definition.key]) do
            local key = definition.key .. ":" .. index
            local mark = { line = definition.key, seg = seg }
            saved.mobPick[key], saved.campLv[key] = key, { lo = 1, hi = 2, n = 1, segment = mark }
            oldSegments[key] = mark
            for stepIndex, step in ipairs(seg.steps) do
                saved.customPoints[key .. "-" .. stepIndex] = {
                    line = definition.key, seg = seg, step = step, mapID = step.mapID or segmentMap(seg), x = 33, y = 22,
                }
            end
        end
    end
    loadSave(saved)

    local function verifySegment(key, mark, sameTargets)
        local line, index = key:match("^([%w_]+):(%d+)")
        assert(line == mark.line, key)
        local seg = new.Routes[line][tonumber(index)]
        assert(seg and segmentMap(seg) == segmentMap(mark.seg) and seg.minL == mark.seg.minL, key)
        assert(seg.maxL == mark.seg.maxL or (mark.seg.minL == 36 and mark.seg.maxL == 40 and seg.maxL == 38), key)
        if sameTargets or seg.maxL ~= mark.seg.maxL then assert(monsterSet(seg) == monsterSet(mark.seg), key) end
        return seg
    end
    local segments, camps, steps, archivedSteps = 0, 0, 0, 0
    for key, mark in pairs(saved.mobPick) do
        verifySegment(key, oldSegments[mark])
        segments = segments + 1
    end
    for key, mark in pairs(saved.campLv) do
        verifySegment(key, mark.segment, true)
        camps = camps + 1
    end
    for key, mark in pairs(saved.customPoints) do
        local seg = verifySegment(key, mark)
        local step = seg.steps[tonumber(key:match("%-(%d+)$"))]
        assert(step and (step.mapID or segmentMap(seg)) == (mark.step.mapID or segmentMap(mark.seg)), key)
        assert(targetName(step) and targetName(step) == targetName(mark.step), key)
        steps = steps + 1
    end
    for _ in pairs(saved.routeEditsBeforeMerge[4].customPoints) do archivedSteps = archivedSteps + 1 end
    assert(segments == 90 and camps == 73 and steps == 111 and steps + archivedSteps == 136)
    print("full route map checked: 90 segments, 73 camp samples, 111 migrated and 25 archived steps")
end
