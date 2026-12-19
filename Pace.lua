local _, IL = ...
local Pace = {}
IL.Pace = Pace

local SHORT = 300
local LONG = 900
local samples, started

function Pace.Reset()
    samples = {}
    started = nil
end
Pace.Reset()

local function prune(now)
    local keep = 1
    while samples[keep] and now - samples[keep].time >= LONG do
        keep = keep + 1
    end
    if keep == 1 then return end
    local size = #samples
    for i = keep, size do samples[i - keep + 1] = samples[i] end
    for i = size - keep + 2, size do samples[i] = nil end
end

function Pace.Record(xp, npcID, level, fightSeconds)
    if type(xp) ~= "number" or not (xp > 0 and xp < math.huge) then return end
    if type(level) ~= "number" or not (level > 0 and level < math.huge) then return end
    local now = GetTime()
    prune(now)
    -- 首只怪的经验计入分子时，分母也要覆盖该次战斗。
    if not started then
        local seconds = type(fightSeconds) == "number" and fightSeconds or 0
        started = now - ((seconds > 0 and seconds <= 120) and seconds or 0)
    end
    samples[#samples + 1] = {time = now, xp = xp, level = level}
end

function Pace.Rates()
    local now = GetTime()
    prune(now)
    local xp5, xp15, n5, n15 = 0, 0, 0, #samples
    for _, sample in ipairs(samples) do
        if now - sample.time < SHORT then
            xp5, n5 = xp5 + sample.xp, n5 + 1
        end
        xp15 = xp15 + sample.xp
    end
    local elapsed = started and now - started or 0
    -- 少于一分钟或三次击杀时，先显示本次统计。
    local r5 = elapsed >= 60 and n5 >= 3 and xp5 * 3600 / math.min(SHORT, elapsed) or 0
    local r15 = elapsed >= 60 and n15 >= 3 and xp15 * 3600 / math.min(LONG, elapsed) or 0
    return r5, r15, n5, n15
end

function Pace.Minutes(kills, level)
    if not kills or kills <= 0 then return end
    local now = GetTime()
    local first, latest, count
    for i = #samples, 1, -1 do
        local sample = samples[i]
        if now - sample.time >= SHORT or sample.level ~= level then break end
        first = sample.time
        latest = latest or first
        count = (count or 0) + 1
    end
    if not count or count < 5 or latest - first < 60 or now - latest > 90 then return end
    -- 用当前等级的击杀间隔估算；剩余只数仍由双倍经验规则计算。
    return kills * (now - first) / (count - 1) / 60
end

