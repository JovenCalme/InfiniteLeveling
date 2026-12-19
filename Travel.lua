local _, IL = ...
local Travel = {}
IL.Travel = Travel

-- 交通连接关系参考本机 DingDash 3.1.0。规划时间为粗估。
local links = IL.Data and IL.Data.Load("Travel") or {}
local capitals = IL.Data and IL.Data.Load("Travel-Capitals") or {}
for source, edges in pairs(links) do
    for index, row in ipairs(edges) do
        edges[index] = {map=source, nextMap=row[1], seconds=row[2], method=row[3],
            faction=row[4] ~= "" and row[4] or nil, minLevel=row[5] > 0 and row[5] or nil,
            waypoint=type(row[6]) == "table" and row[6] or nil}
    end
end

local function secret(value)
    return issecretvalue and issecretvalue(value)
end

function Travel.FlightHint()
    if not UnitOnTaxi then return end
    local ok, flying = pcall(UnitOnTaxi, "player")
    if ok and not secret(flying) and flying then return "飞行中 · 落地后继续导航" end
end

function Travel.PlayerMap()
    local get = C_Map and C_Map.GetBestMapForUnit
    if not get then return end
    local ok, map = pcall(get, "player")
    if not ok or secret(map) or type(map) ~= "number" then return end
    for _ = 1, 5 do
        if links[map] then return map end
        local read = C_Map.GetMapInfo
        if not read then return map end
        local success, info = pcall(read, map)
        if not success or not info or not info.parentMapID or info.parentMapID <= 0 then return map end
        -- 主区未收录时保留 ID，外部逻辑可继续走普通导航。
        local zone = Enum and Enum.UIMapType and Enum.UIMapType.Zone
        if zone and info.mapType <= zone then return map end
        map = info.parentMapID
    end
end

local function accessible(edge, level, faction)
    if edge.faction and edge.faction ~= faction then return false end
    if capitals[edge.nextMap] and capitals[edge.nextMap] ~= faction then return false end
    return not edge.minLevel or (level and level >= edge.minLevel)
end

-- 仅在客户端确认当前飞行点及目的地可达时显示飞行方案。
local function taxiStep(from, to)
    if from ~= Travel.PlayerMap() then return end
    local states = Enum and Enum.FlightPathState
    local query = C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap
    if not query or not states then return end
    local function node(map, state)
        local ok, list = pcall(query, map)
        if not ok or secret(list) or type(list) ~= "table" then return end
        for _, info in ipairs(list) do
            local p = info.position
            if not secret(info.state) and info.state == state and not info.isMapLayerTransition
                and p and not secret(p.x) and not secret(p.y)
                and type(p.x) == "number" and type(p.y) == "number"
                and p.x > 0 and p.x < 1 and p.y > 0 and p.y < 1 then
                return p
            end
        end
    end
    local origin = node(from, states.Current)
    if origin and node(to, states.Reachable) then
        return {map=from, nextMap=to, seconds=300, method="飞行",
            waypoint={100*origin.x, 100*origin.y, "飞行点"}}
    end
end

-- 只需返回第一段及总耗时。进入下一区域后，用新位置重新规划。
function Travel.Plan(from, to, level, faction)
    if not links[from] or not links[to] or from == to then return end
    if capitals[to] and capitals[to] ~= faction then return end
    local distances, first, visited = {[from]=0}, {}, {}
    local flight = taxiStep(from, to)
    if flight then distances[to], first[to] = flight.seconds, flight end
    while true do
        local zone, best
        for map, seconds in pairs(distances) do
            if not visited[map] and (not best or seconds < best or (seconds == best and map < zone)) then
                zone, best = map, seconds
            end
        end
        if not zone then return end
        if zone == to then return first[to], best end
        visited[zone] = true
        for _, edge in ipairs(links[zone]) do
            if accessible(edge, level, faction) then
                local summed = best + edge.seconds
                if not distances[edge.nextMap] or summed < distances[edge.nextMap] then
                    distances[edge.nextMap], first[edge.nextMap] = summed, first[zone] or edge
                end
            end
        end
    end
end

function Travel.Estimate(from, to, level, faction)
    if type(from) == "number" and from > 0 and from == to then return 0 end
    local _, seconds = Travel.Plan(from, to, level, faction)
    return seconds
end

function Travel.StepLabel(step)
    local lookup = IL.Nav and IL.Nav.GetMapNameByID
    local destination = lookup and lookup(step.nextMap) or "下一地区"
    if step.method == "步行" then return "步行至 " .. destination end
    if step.method == "飞行" then return "飞往 " .. destination end
    if step.method == "传送门" then return "经传送门前往 " .. destination end
    return "乘" .. step.method .. "前往 " .. destination
end

function Travel.Hint(to)
    local flight = Travel.FlightHint()
    if flight then return flight end
    local step = Travel.Plan(Travel.PlayerMap(), to, IL.PlayerLevel and IL.PlayerLevel(), IL.DB and IL.DB.faction)
    if step then return Travel.StepLabel(step) end
end
