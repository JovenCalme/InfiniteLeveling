-- 静态数据由客户端保管。数字直接保存，$ 为字符串，t/f 为布尔值，a/m 后跟数组长度或键值对数。
local addon, IL = ...
local get = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
local function read(key)
    local value = get(addon, "X-IL-" .. key)
    return value
end
assert(get and read("Schema") == "2", "无限升级：请检查 TOC 数据并重启客户端")
local Data = {}
IL.Data = Data

local function decode(nextToken, message)
    local token = assert(nextToken(), message)
    local tag = token:sub(1, 1)
    if token == "t" or token == "f" then return token == "t" end
    if tag == "$" then return token:sub(2) end
    if tag ~= "a" and tag ~= "m" then return assert(tonumber(token), message) end
    local count = assert(token:match("^[am](%d+)$"), message)
    local row = {}
    for i = 1, tonumber(count) do
        local key = tag == "a" and i or decode(nextToken, message)
        assert(row[key] == nil, message)
        row[key] = decode(nextToken, message)
    end
    return row
end

function Data.Load(key)
    local value = read(key)
    if not value then return nil end
    local message = "无限升级：数据块格式异常 " .. key
    if value:sub(1, 1) == "~" then
        local parts = {}
        local count = assert(value:match("^~([1-9]%d*)$"), message)
        local marker = key == "Travel" and "~" or key:match("^Intel%-") and "!" or "+"
        for i = 1, tonumber(count) do
            local chunk = key .. "-" .. i
            local part = assert(read(chunk), "无限升级：缺少数据块 " .. chunk)
            assert(#part > 1 and part:sub(1, 1) == marker, message .. "-" .. i)
            parts[i] = part:sub(2)
        end
        value = table.concat(parts)
    end
    assert(value:sub(1, 1) ~= "^" and value:sub(-1) ~= "^" and not value:find("^^", 1, true), message)
    local tokens = value:gmatch("[^^]+")
    local result = decode(tokens, message)
    assert(not tokens(), "无限升级：数据块长度异常 " .. key)
    return result
end

-- 地图分表最多保留最近载入的三张。路线段按对象身份匹配，使用独立常驻缓存。
function Data.Tables(prefix, limit, directory)
    local slots, cursor = {}, 1
    return setmetatable({}, {__index = function(cache, id)
        if id == nil then return end
        local key = prefix .. "-" .. id
        local value = Data.Load(key)
        if not value then
            assert(not directory or directory[id] == nil, "无限升级：缺少数据表 " .. key)
            return
        end
        if limit then
            if slots[cursor] then cache[slots[cursor]] = nil end
            slots[cursor] = id
            cursor = cursor % limit + 1
        end
        cache[id] = value
        return value
    end})
end

-- 同一桶内用完整名称匹配；弱引用让不再使用的桶随 GC 释放。
function Data.Names(prefix)
    local buckets = setmetatable({}, {__mode = "v"})
    return setmetatable({}, {__index = function(_, name)
        if type(name) ~= "string" then return end
        local h = 0
        for i = 1, #name do h = (h * 31 + name:byte(i)) % 512 end
        local bucket = buckets[h]
        if not bucket then
            bucket = Data.Load(prefix .. "-" .. h) or {}
            buckets[h] = bucket
        end
        return bucket[name]
    end})
end

function Data.Health(_, id)
    if type(id) == "number" then return tonumber(read("H-" .. id)) end
end

-- 同一 ID 可能跨图出现。首项保留原索引的首选地图，指定地图时优先命中该图。
function Data.NPC(id, mapID)
    if type(id) ~= "number" then return end
    local ref = read("N-" .. id)
    if not ref then return end
    local map, index = ref:match("^(%d+),(%d+)")
    mapID = tonumber(mapID)
    if mapID and tonumber(map) ~= mapID then
        local other = ref:match("|" .. mapID .. ",(%d+)")
        if other then map, index = mapID, other end
    end
    local mid = tonumber(map)
    local list = IL.ZoneData.ALL[mid]
    local row = list and list[tonumber(index)]
    if row and row[7] == id then return row, mid end
end
