-- Run with Lua 5.1 in the addon directory. No game client or SavedVariables required.
local function check(toc)
    local fields = {}
    for line in toc:gmatch("[^\r\n]+") do
        local k, v = line:match("^## X%-IL%-([^:]+): (.+)$")
        if k then
            assert(not fields[k] and #line < 1024, k)
            fields[k] = v
        end
    end
    local IL = {}
    local env = setmetatable({ GetAddOnMetadata = function(_, key)
        return fields[key:sub(6)]
    end }, {__index = _G})
    for _, file in ipairs({"Data", "Config", "ZoneData", "MobType"}) do
        setfenv(assert(loadfile(file .. ".lua")), env)("InfiniteLeveling", IL)
    end
    local z, data = IL.ZoneData, IL.Data
    assert(IL.Version == toc:match("## Version: ([%d.]+)"))
    local function pos(x, y)
        return x > 0 and x <= 100 and y > 0 and y <= 100
    end
    local function size(t)
        local n = 0
        for _ in pairs(t) do n = n + 1 end
        return n
    end
    -- The runtime caches hold only a few maps. Always enumerate the directories.
    local originalPoints, originalMobs = 0, 0
    for map, n in pairs(z.counts.POINTS) do
        local list = assert(z.POINTS[map], "POINTS-" .. map)
        assert(#list == n)
        for _, p in ipairs(list) do
            assert(#p == 3 and p[1] > 0 and pos(p[2], p[3]))
        end
        originalPoints = originalPoints + n
    end
    for map, n in pairs(data.Load("MOBS")) do
        local list = assert(z.MOBS[map], "MOBS-" .. map)
        assert(#list == n)
        for _, r in ipairs(list) do
            assert(#r == 3 and r[1] > 0 and r[2] >= r[1] and #r[3] > 0)
        end
        originalMobs = originalMobs + n
    end
    assert(originalPoints == 318 and originalMobs == 268)
    assert(size(z.counts.ALL) == 42 and size(z.counts.SCANPTS) == 42)
    local ids, rows, points, holes, scans, off = {}, 0, 0, 0, 0, 0
    for m, n in pairs(z.counts.ALL) do
        local all, scan, pts = z.ALL[m], z.SCAN[m].mobs, z.SCANPTS[m]
        assert(z.LEVELS[m] and z.NAMES[m] and #all == n)
        assert(size(scan) == z.counts.SCAN[m] and size(pts) == z.counts.SCANPTS[m])
        local seen = {}
        for _, r in ipairs(all) do
            local lo, hi, name, x, y, total, id = unpack(r)
            assert(#r == 7 and lo > 0 and lo <= hi and #name > 0 and id > 0 and not seen[id])
            seen[id], ids[id], rows = true, true, rows + 1
            local hit, map = data.NPC(id, m)
            assert(map == m and hit == r, m .. "/" .. id)
            if total == 0 then
                assert(x == 0 and y == 0)
                holes = holes + 1
            else
                assert(pos(x, y))
            end
            local p, s = z.GetSpawns(m, id), scan[id]
            if p then
                assert(s and #s == 10 and #p == 2 * total and total > 0)
                assert(s[1] == lo and s[2] == hi and s[3] == name)
                assert(s[7] == x and s[8] == y and s[9] == total)
                local found, unique = false, {}
                for i = 1, #p, 2 do
                    local key = p[i] .. "," .. p[i+1]
                    assert(pos(p[i], p[i+1]) and not unique[key])
                    unique[key] = true
                    if p[i] == x and p[i+1] == y then found = true end
                end
                -- Five upstream representatives differ from the full list. Keep both verbatim.
                if not found then off = off + 1 end
                points, scans = points + total, scans + 1
            else
                assert(not s)
            end
        end
        for id in pairs(pts) do assert(seen[id]) end
        for id in pairs(scan) do assert(seen[id]) end
    end
    assert(rows == 2475 and size(ids) == 2444 and holes == 24)
    assert(points == 35052 and scans == 2374 and off == 5)
    assert(not data.NPC(-1) and not z.GetSpawns(1411, -1))
    assert(size(z.ALL) <= 3 and size(z.SCANPTS) <= 3)
    local indices, kinds, health, aliases, intel = 0, 0, 0, 0, 0
    for k, v in pairs(fields) do
        local id = tonumber(k:match("^N%-(%d+)$"))
        if id then
            assert(ids[id] and data.NPC(id)[7] == id)
            for m, i in v:gmatch("(%d+),(%d+)") do
                assert(z.ALL[tonumber(m)][tonumber(i)][7] == id)
            end
            indices = indices + 1
        elseif k:match("^Kind%-%d+$") then
            for name, kind in pairs(data.Load(k)) do
                assert(IL.MobType.Kind(name) == kind)
                kinds = kinds + 1
            end
        elseif k:match("^H%-%d+$") then
            assert(z.health[tonumber(k:sub(3))] > 0)
            health = health + 1
        elseif k:match("^Alias%-%d+$") then
            for name, alias in pairs(data.Load(k)) do
                assert(z.mobAliases[name] == alias)
                aliases = aliases + 1
            end
        end
    end
    for _, zone in ipairs(data.Load("Intel-Zones")) do
        intel = intel + #data.Load("Intel-" .. zone)
    end
    assert(indices == size(ids) and kinds == 2425 and IL.MobType.Count() == kinds)
    assert(health == 1831 and aliases == 241 and intel == 311 and size(data.Load("Travel")) == 45)
    assert(size(data.Load("Travel-Capitals")) == 6)
    local camps = 0
    for m, n in pairs(z.counts.CAMPS) do
        assert(#z.CAMPS[m] == n)
        for _, c in ipairs(z.CAMPS[m]) do
            assert(pos(c[1], c[2]) and c[4] > 0 and #c[5] > 0 and c[6] <= c[7])
        end
        camps = camps + n
    end
    assert(camps == 1144 and #z.CAMPS[1450] == 2)
    local segments, steps = 0, 0
    for _, line in ipairs(IL.RouteLines) do
        local route, levels = IL.Routes[line.key], {}
        for _, seg in ipairs(route) do
            assert(seg.minL <= seg.maxL and #seg.steps > 0)
            if line.hardcore then assert(seg.hardcore == true and seg.mobHi <= seg.minL - 4) end
            if line.gold then assert(seg.humanoid == true) end
            for l = seg.minL, seg.maxL do levels[l] = true end
            if seg.autoSteps then assert(seg.autoSteps >= 1 and seg.autoSteps < #seg.steps) end
            for i, step in ipairs(seg.steps) do
                if line.mining then
                    assert(seg.mining and (step.alternate ~= nil) == (i > (seg.autoSteps or #seg.steps)))
                    assert(step.alternate and step.mapName or step.mapID == seg.mapID)
                    if step.npcID then
                        local r, map = data.NPC(step.npcID, step.mapID)
                        assert(map == step.mapID and r[1] == step.lvLo and r[2] == step.lvHi)
                    else
                        assert(step.mapID == 2482)
                    end
                end
                assert(z.LEVELS[step.mapID] and pos(step.x, step.y) and #step.name > 0)
                if line.hardcore then
                    local r, m = data.NPC(step.npcID, step.mapID)
                    assert(m == step.mapID and r[2] <= seg.minL - 4 and step.lvHi <= seg.minL - 4)
                    assert(step.name:sub(-#r[3]) == r[3])
                end
                steps = steps + 1
            end
            segments = segments + 1
        end
        local first = line.hardcore and 6 or line.key == "Shared" and 31 or 1
        for l = first, line.key == "HordeTirisfal" and 30 or 60 do assert(levels[l], line.key .. l) end
    end
    assert(#IL.RouteLines == 12 and segments == 190 and steps == 389)
    print(("OK: %d rows, %d NPC IDs, %d spawns, %d camps, %d segments, %d steps"):format(
        rows, indices, points, camps, segments, steps))
    return IL
end

if ... == "module" then return check end
local file = assert(io.open("InfiniteLeveling.toc", "rb"))
local toc = file:read("*a")
file:close()
local IL = check(toc)
local get = getfenv(IL.Data.Load).GetAddOnMetadata
local function reject(key, value)
    local stub = setmetatable({ GetAddOnMetadata = function(addon, field)
        if field == "X-IL-" .. key then return value end
        return get(addon, field)
    end }, {__index = _G})
    local temp = {}
    setfenv(assert(loadfile("Data.lua")), stub)("InfiniteLeveling", temp)
    setfenv(assert(loadfile("ZoneData.lua")), stub)("InfiniteLeveling", temp)
    assert(not temp.ZoneData.ALL[-1])
    local ok, err = pcall(function() return temp.ZoneData.ALL[1411] end)
    assert(not ok and tostring(err):find("ALL-1411", 1, true), "accepted damaged metadata " .. key)
end
reject("ALL-1411", nil)
reject("ALL-1411-1", nil)
reject("ALL-1411-1", "!a0")
reject("ALL-1411", "a2^1^^2")
reject("ALL-1411", "m2^1^2^1^3")
print("damaged data checks passed")
