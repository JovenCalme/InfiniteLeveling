-- 静态数据由客户端保管。数字直接保存，$ 为字符串，a/m 后跟数组长度或键值对数。
local addon, IL = ...
local get = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
local function read(key)
    local value = get(addon, "X-IL-" .. key)
    return value
end
assert(get and read("Schema") == "1", "无限升级：请检查 TOC 数据并重启客户端")
local Data = {}
IL.Data = Data

local function decode(nextToken)
    local token = assert(nextToken(), "无限升级：数据不完整")
    local tag = token:sub(1, 1)
    if tag == "$" then return token:sub(2) end
    if tag ~= "a" and tag ~= "m" then return assert(tonumber(token)) end
    local row = {}
    for i = 1, tonumber(token:sub(2)) do
        local key = tag == "a" and i or decode(nextToken)
        row[key] = decode(nextToken)
    end
    return row
end

function Data.Load(key)
    local value = read(key)
    if not value then return nil end
    if value:sub(1, 1) == "~" then
        local parts = {}
        for i = 1, tonumber(value:sub(2)) do
            local part = assert(read(key .. "-" .. i), "无限升级：缺少数据块 " .. key)
            parts[i] = part:sub(2)
        end
        value = table.concat(parts)
    end
    return decode(value:gmatch("[^^]+"))
end

-- 地图分表最多保留最近载入的三张。路线段按对象身份匹配，使用独立常驻缓存。
function Data.Tables(prefix, limit)
    local slots, cursor = {}, 1
    return setmetatable({}, {__index = function(cache, id)
        if id == nil then return end
        local value = Data.Load(prefix .. "-" .. id)
        if not value then return end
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

function Data.NPC(id)
    if type(id) ~= "number" then return end
    local ref = read("N-" .. id)
    if not ref then return end
    local map, index = ref:match("^(%d+),(%d+)$")
    local mid = tonumber(map)
    return IL.ZoneData.ALL[mid][tonumber(index)], mid
end
