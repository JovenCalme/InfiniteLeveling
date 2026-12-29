-- Lua 5.1, from the addon directory: lua tools/import_data.lua [source-dir] [--write]
-- Keep local health, aliases, intel, travel, map points and the Moonglade fallback.
local source, write = "../InfiniteLeveling2", false
for _, arg in ipairs(arg) do
    if arg == "--write" then write = true else source = arg end
end
local src = {}
for _, file in ipairs({"Config", "ZoneData", "MobType"}) do
    local load = assert(loadfile(source .. "/" .. file .. ".lua"))
    setfenv(load, {})("InfiniteLeveling", src)
end
assert(src.Version == "4.61.0", "review data contracts before changing the source version")
local upvalue, kinds = debug.getupvalue(src.MobType.Kind, 1)
assert(upvalue == "KIND" and type(kinds) == "table")

local path = "InfiniteLeveling.toc"
local file = assert(io.open(path, "rb"))
local original = file:read("*a")
file:close()
local preserved, preferred, fallback = {}, {}
local replace = { Schema=true, Routes=true, CAMPS=true, ALL=true, SCAN=true,
    SCANPTS=true, N=true, Kind=true }
local lines = original:sub(-1) == "\n" and original or original .. "\n"
for line in lines:gmatch("([^\n]*)\n") do
    line = line:gsub("\r$", "")
    local key, value = line:match("^## X%-IL%-([^:]+): (.+)$")
    if key and key:match("^N%-%d+$") then
        preferred[tonumber(key:sub(3))] = tonumber(value:match("^(%d+),"))
    elseif key == "CAMPS-1450" then
        fallback = value
    end
    if line:match("^# Static data, schema") then
        preserved[#preserved+1] = "# Static data, schema 2. Keep chunk boundaries intact."
    elseif key == "Schema" then
        preserved[#preserved+1] = "## X-IL-Schema: 2"
    elseif not key or not replace[key:match("^%w+")] then
        preserved[#preserved+1] = line
    end
end

local function keys(t)
    local out = {}
    for k in pairs(t) do out[#out+1] = k end
    table.sort(out, function(a, b)
        if type(a) ~= type(b) then return type(a) == "number" end
        return a < b
    end)
    return out
end

-- Match Data.decode. Only dense 1..n tables can omit their keys.
local function encode(v)
    if type(v) == "number" then return tostring(v) end
    if type(v) == "boolean" then return v and "t" or "f" end
    if type(v) == "string" then
        assert(not v:find("[\r\n%^]"), v)
        return "$" .. v
    end
    local order = keys(v)
    local array = #order == 0 or (order[1] == 1 and order[#order] == #order)
    local out = {(array and "a" or "m") .. #order}
    for _, k in ipairs(order) do
        if not array then out[#out+1] = encode(k) end
        out[#out+1] = encode(v[k])
    end
    return table.concat(out, "^")
end

local generated = {}
local function put(key, value)
    generated[#generated+1] = "## X-IL-" .. key .. ": " .. value
end
local function emit(key, t)
    local value = encode(t)
    if #value <= 920 then return put(key, value) end
    local start, n = 1, 0
    while start <= #value do
        local stop = math.min(start + 919, #value)
        -- Metadata readers may trim trailing spaces. Never cut inside a UTF-8 codepoint.
        while value:sub(stop+1, stop+1):match("[\128-\191]") or value:sub(stop, stop):match("%s") do
            stop = stop - 1
            assert(stop >= start, key)
        end
        n = n + 1
        put(key .. "-" .. n, "+" .. value:sub(start, stop))
        start = stop + 1
    end
    put(key, "~" .. n)
end

local z, index = src.ZoneData, {}
for _, prefix in ipairs({"ALL", "SCAN", "SCANPTS", "CAMPS"}) do
    local counts = {}
    for _, m in ipairs(keys(z[prefix])) do
        local rows = z[prefix][m]
        counts[m] = #keys(rows.mobs or rows)
        emit(prefix .. "-" .. m, rows)
        if prefix == "ALL" then
            for i, r in ipairs(rows) do
                local id = r[7]
                local refs = index[id] or {}
                table.insert(refs, preferred[id] == m and 1 or #refs+1, m .. "," .. i)
                index[id] = refs
            end
        end
    end
    if prefix == "CAMPS" and not counts[1450] then
        counts[1450] = tonumber(assert(fallback:match("^a(%d+)%^")))
        put("CAMPS-1450", fallback)
    end
    emit(prefix, counts)
end
for _, id in ipairs(keys(index)) do put("N-" .. id, table.concat(index[id], "|")) end
for _, line in ipairs(src.RouteLines) do
    local route = src.Routes[line.key]
    -- Static one-life steps also need an ID for runtime checks against the player's scan.
    if line.hardcore then
        for _, seg in ipairs(route) do
            for _, step in ipairs(seg.steps) do
                local name = step.name:match("^.-%-%s*(.+)$") or step.name
                local match
                for _, row in ipairs(z.ALL[step.mapID]) do
                    if row[3] == name then
                        assert(not match and row[2] <= seg.minL - 4, step.name)
                        match = row[7]
                    end
                end
                step.npcID = assert(match, step.name)
            end
        end
    end
    emit("Routes-" .. line.key, route)
end
local buckets = {}
for name, kind in pairs(kinds) do
    local h = 0
    for i = 1, #name do h = (h * 31 + name:byte(i)) % 512 end
    buckets[h] = buckets[h] or {}
    buckets[h][name] = kind
end
for _, h in ipairs(keys(buckets)) do emit("Kind-" .. h, buckets[h]) end
emit("Kind", #keys(kinds))

-- Local routes survive a refresh of the upstream mob and route tables.
assert(not src.Routes.Mining, "upstream now defines the local Mining route")
assert(not src.Routes.MiningHorde, "upstream now defines the local MiningHorde route")
local mining, hordeMining = assert(loadfile("tools/mining_route.lua"))(z)
emit("Routes-Mining", mining)
emit("Routes-MiningHorde", hordeMining)

local toc = table.concat(preserved, "\n") .. "\n"
toc = toc:gsub("## X%-IL%-Schema: 2\n", function(s)
    return s .. table.concat(generated, "\n") .. "\n"
end, 1)
local check = assert(loadfile("tools/test_data.lua"))("module")
local merged = check(toc)
-- Round-trip every imported value through the production decoder before writing.
local function compare(a, b, context)
    if type(a) ~= "table" then assert(a == b, context); return end
    assert(type(b) == "table", context)
    for k, v in pairs(a) do compare(v, b[k], context .. "/" .. k) end
    for k in pairs(b) do assert(a[k] ~= nil, context .. "/" .. k) end
end
for _, prefix in ipairs({"ALL","SCAN","SCANPTS","CAMPS","POINTS","MOBS","LEVELS"}) do
    for m, t in pairs(z[prefix]) do compare(t, merged.ZoneData[prefix][m], prefix .. "/" .. m) end
end
for k, t in pairs(src.Routes) do compare(t, merged.Routes[k], k) end
compare(mining, merged.Routes.Mining, "Mining")
compare(hordeMining, merged.Routes.MiningHorde, "MiningHorde")
for name, kind in pairs(kinds) do assert(merged.MobType.Kind(name) == kind, name) end
print("4.61.0 round trip OK")
if toc == original then print("Already current"); return end
if not write then print("Checked only. Pass --write to update the TOC."); return end
local out = assert(io.open(path, "wb"))
assert(out:write(toc))
assert(out:close())
