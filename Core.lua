-- InfiniteLeveling / Core.lua
-- 纯计算与状态逻辑,无 UI 依赖,方便单独验证.

local addonName, IL = ...

IL.Core = {}
local Core = IL.Core

-- 每角色只保留本级最近 20 次基础经验，按最近 6 次计算。会话统计仍从登录开始。
local RECENT_N = 6
local function History(level, create)
    local db = IL.DB
    level = level or (IL.PlayerLevel and IL.PlayerLevel())
    if not db or not level then return end
    local h = db.killLearn
    if h and h.level == level and type(h.values) == "table" then return h end
    if create then
        db.killLearn = {level=level, values={}}
        return db.killLearn
    end
end

function Core.ResetSamples()
    local h = History(nil, true)
    if h then wipe(h.values) end
end

function Core.RecordSample(baseXP, seconds, level)
    if type(baseXP) ~= "number" or baseXP <= 0 or baseXP > 100000 then return end
    local h = History(level, true)
    if not h then return end
    local values = h.values
    values[#values+1] = floor(baseXP + 0.5)
    if #values > 20 then table.remove(values, 1) end
    if seconds and seconds > 0 and seconds <= 3600 then h.seconds = seconds end
end

function Core.GetLastXP()
    local h = History()
    if h then return h.values[#h.values] end
end

function Core.GetSampleCount()
    local h = History()
    return h and #h.values or 0
end

function Core.KillTime(level)
    local h = History(level)
    if h and h.seconds then return h.seconds, "上只" end
    -- 旧版只有累计用时，不能还原上一只的耗时。
    local cur = IL.DB and IL.DB.records and IL.DB.records.cur
    if cur and cur.lv == level and (cur.secsN or 0) > 0 and (cur.secsSum or 0) > 0 then
        return cur.secsSum / cur.secsN, "均耗"
    end
end

function Core.GetLearnedXP(level)
    level = level or (IL.PlayerLevel and IL.PlayerLevel())
    local h = History(level)
    if h then
        local n, sum = #h.values, 0
        if n == 0 then return nil end  -- 主动清空样本后不重新导入旧数据
        for i = math.max(1,n-RECENT_N+1),n do sum = sum + h.values[i] end
        return floor(sum / math.min(n, RECENT_N) + 0.5)
    end
    -- 旧版升级时借用本级已有的基础经验，避免把含双倍奖励的原始经验当基础值。
    local history = IL.DB and IL.DB.mobEfficiency
    if history and history.level == level and history.mobs then
        local n, sum = 0, 0
        for _, row in pairs(history.mobs) do
            n, sum = n + row.n, sum + row.xp
        end
        if n > 0 and sum > 0 then return floor(sum / n + 0.5), "history" end
    end
end

local function GetZD(level)
    if type(IL.ZD) ~= "table" then return 17 end
    for _, v in ipairs(IL.ZD) do
        if level <= v.max then return v.zd end
    end
    return 17
end

-- 经典旧世怪物经验公式(单杀).mobXP 是"基础经验",双倍另算.
function Core.EstimateMobXP(playerLevel, mobLevel, isElite)
    if not playerLevel or not mobLevel then return 0 end
    local base = mobLevel * 5 + 45
    local diff = mobLevel - playerLevel
    local xp
    if diff >= 0 then
        if diff > 4 then diff = 4 end
        xp = base * (1 + 0.05 * diff)
    else
        local zd = GetZD(playerLevel)
        xp = base * (1 - (-diff) / zd)
    end
    if xp < 0 then xp = 0 end
    if isElite then xp = xp * 2 end
    return floor(xp + 0.5)
end

-- 读取玩家当前经验状态
function Core.GetPlayerState()
    if not (IL.APINum and UnitLevel and UnitXP and UnitXPMax) then return nil end
    -- 统一走 IL.PlayerLevel():UnitLevel 被客户端标成 secret 时用缓存等级兜底,
    -- 否则整个计算页会因为读不到等级直接空白
    local level = IL.PlayerLevel and IL.PlayerLevel() or IL.APINum(UnitLevel, "player")
    local curXP = IL.APINum(UnitXP, "player")
    local maxXP = IL.APINum(UnitXPMax, "player")
    if not (level and curXP and maxXP) then return nil end
    local rest = IL.APINum(GetXPExhaustion) or 0
    return {
        level = level,
        curXP = curXP,
        maxXP = maxXP,
        rest = rest,
        need = max(0, maxXP - curXP),
        isMax = (level >= 60),
    }
end

-- 核心:计算升这一级还需打多少只怪.
-- needXP: 还差的经验
-- restXP: 剩余双倍额度(GetXPExhaustion)
-- baseXP: 每只怪的基础经验(不含双倍)
-- 返回 {kills, doubled, normal, totalGain, minutes, valid}
function Core.Calculate(needXP, restXP, baseXP)
    local r = { need = needXP, rest = restXP or 0, base = baseXP or 0,
                kills = 0, doubled = 0, normal = 0, totalGain = 0, valid = true }
    if needXP <= 0 then return r end
    if not baseXP or baseXP <= 0 then
        r.valid = false
        return r
    end

    local need = needXP
    -- 无限服按双倍后的总经验扣额度，可额外获得其中一半。
    local rest = math.floor(r.rest / 2)
    local guard = 0
    while need > 0 and guard < 100000 do
        guard = guard + 1
        local bonus = (rest > 0) and math.min(rest, baseXP) or 0
        local gain = baseXP + bonus
        rest = rest - bonus
        need = need - gain
        r.kills = r.kills + 1
        if bonus > 0 then r.doubled = r.doubled + 1 else r.normal = r.normal + 1 end
        r.totalGain = r.totalGain + gain
    end
    r.minutes = r.kills * (IL.SecondsPerMob or 8) / 60
    return r
end

-- HUD 与隐藏 HUD 时的击杀提示使用同一套怪级和双倍经验规则。
function Core.KillEstimate(state, db, seg)
    local level = tonumber(db.mobLevel) or Core.SegMobLevel(seg) or state.level
    local xp, source = Core.GetBaseXP(db.mode, db.manualXP, state.level, level, db.isElite)
    local calc = Core.Calculate(state.need, state.rest, xp)
    calc.source = source
    calc.approx = source == "estimate" or source == "history"
    return calc
end

-- ============================================================
-- 怪级与"最优路线"评分
-- 目标:推荐路线的怪物等级必须贴着玩家等级(怪级越接近玩家级,经验越高).
-- 怪级来源优先级:游戏内实测(MobLevels 记录到你真实看到的怪级)> 路线表静态区间.
-- ============================================================

-- 取某段营地的怪物等级区间:返回 lo, hi, 样本数, 是否实测
function Core.SegMobRange(seg)
    if type(seg) ~= "table" then return nil end
    local mine = Core.ActiveMine(seg)
    if mine then return mine.lvLo, mine.lvHi, 0, false end
    if IL.MobLevels and IL.MobLevels.GetCampRange then
        local lo, hi, n = IL.MobLevels.GetCampRange(seg)
        if lo and hi and n >= 3 then return lo, hi, n, true end
    end
    local lo = tonumber(seg.mobLo) or tonumber(seg.mobLv)
    local hi = tonumber(seg.mobHi) or tonumber(seg.mobLv)
    return lo, hi, 0, false
end

-- 段的中位怪级(用于公式估算与 HUD 显示)
function Core.SegMobLevel(seg)
    local lo, hi = Core.SegMobRange(seg)
    if lo and hi then return floor((lo + hi) / 2 + 0.5) end
    return nil
end

-- 评分:越小越好.核心是"怪级离玩家等级越近越好",
-- 怪级明显偏低(打不了多少经验)惩罚最重,其次才是怪级偏高(打不动).
-- lineKey 可选:同分时优先"本种族起手线"和"主线".
function Core.ScoreSeg(seg, level, lineKey)
    local lo, hi = Core.SegMobRange(seg)
    if not lo or not hi then return 99 end
    local mid = (lo + hi) / 2
    local diff = math.abs(mid - level)
    -- 玩家等级不在建议区间内:轻微扣分(允许早一级/晚两级来)
    if level < seg.minL - 1 then diff = diff + (seg.minL - 1 - level) * 1.2 end
    if level > seg.maxL + 2 then diff = diff + (level - seg.maxL - 2) * 1.2 end
    -- 怪级低于玩家 3 级以上:经验衰减严重,重罚
    if level - hi >= 3 then diff = diff + (level - hi) * 1.8 end
    -- 怪级高于玩家 3 级以上:打得慢,轻罚
    if lo - level >= 3 then diff = diff + (lo - level) * 0.8 end
    -- 本种族起手线 / 主线:小幅优先,避免同分时跳到别的种族地盘
    if lineKey then
        local isStart = IL.DB and IL.DB.startLine and lineKey == IL.DB.startLine
        if isStart then diff = diff - 0.6 end
        -- 5 天满级路线:本角色起手线里带 day 的段再加一点权重,
        -- 否则 22 级会被亡灵线(希尔斯布莱德 22-24)抢走,5 天链路就断了
        if seg.day and isStart then diff = diff - 0.8 end
        local def = Core.GetLineDef and Core.GetLineDef(lineKey)
        if def and def.main then diff = diff - 0.15 end
    end
    return diff
end

-- ============================================================
-- 线路(IL.RouteLines):同一阵营按种族分多条起手线,每线是一串连续路线段
-- ============================================================
-- 5 天计划名(只看阵营):按钮/标题用它,别掺手动状态,否则会自动出现
-- "手动选图(推荐)"这种自相矛盾的按钮文字
function Core.PlanName(faction)
    faction = faction or (IL.DB and IL.DB.faction)
    return (faction == "Alliance") and "联盟5天满级" or "部落5天满级"
end

function Core.IsHardcore(db)
    db = db or IL.DB
    return db ~= nil and db.hardcore == true
end

function Core.LevelGapSetting(db)
    local n = tonumber(db and db.levelGap)
    return n and n >= 1 and n <= 59 and n == math.floor(n) and n or 4
end

function Core.RequiredLevelGap(db)
    db = db or IL.DB
    local gap = db and db.useLevelGap == true and Core.LevelGapSetting(db) or 0
    return Core.IsHardcore(db) and math.max(4, gap) or gap
end

function Core.MeetsLevelGap(hi, level, gap)
    hi, level = tonumber(hi), tonumber(level)
    return hi ~= nil and hi > 0 and level ~= nil and hi <= level - gap
end

function Core.HardcoreSafe(hi, level)
    return tonumber(level) ~= nil and tonumber(level) >= 6 and Core.MeetsLevelGap(hi,level,4)
end

local function HardcoreLineKey(faction)
    return faction == "Alliance" and "HardcoreAlliance" or "HardcoreHorde"
end

function Core.HardcoreSegSafe(seg, level, db)
    local gap = math.max(4, Core.RequiredLevelGap(db))
    if not seg.hardcore or not level or level < 6 or not Core.MeetsLevelGap(seg.mobHi,level,gap) then return false end
    local key = Core.GetSegKey(seg)
    local range = key and db and db.campLv and db.campLv[key]
    return not range or not range.hi or Core.MeetsLevelGap(range.hi,level,gap)
end

-- 打钱线和采矿线自带完整等级段，不参加普通路线的跨图推荐。
function Core.IsSpecialLine(key, faction)
    local line = Core.GetLineDef(key)
    return line ~= nil and (line.gold == true or line.mining == true)
        and (not faction or line.faction == "All" or line.faction == faction)
end

local function SpecialLine(db, faction)
    if db.routeMode ~= "map" and Core.IsSpecialLine(db.startLine, faction or db.faction) then return db.startLine end
end

function Core.RouteModeName(db)
    db = db or IL.DB or {}
    if Core.IsHardcore(db) then return "一命安全线" end
    if db.routeMode == "map" or (db.forceMap and not db.routeKey) then return "手动选图" end
    if db.routeMode == "manual" then
        local line = Core.ParseRouteKey(db.routeKey)
        if not Core.IsSpecialLine(line) then return "手动选段" end
        return Core.GetLineDef(line).name
    end
    local special = SpecialLine(db)
    if special then return Core.GetLineDef(special).name end
    return Core.PlanName(db.faction)
end

function Core.GetLineDef(key)
    for _, l in ipairs(IL.RouteLines or {}) do
        if l.key == key then return l end
    end
    return nil
end

local miningPlans = {}
function Core.GetLineSegs(key)
    local route = (IL.Routes and IL.Routes[key]) or {}
    if not route[1] or not route[1].mining or not UnitRace then return route end
    -- 两条采矿线的出生地时长不同，切线时分别保留路段和存档键。
    local _, _, raceLine = Core.GetRaceInfo()
    local cached = miningPlans[key]
    if cached and cached.race == raceLine then return cached.plan end
    local first = raceLine and IL.Routes[raceLine] and IL.Routes[raceLine][1]
    if not first or not first.steps[1] then return route end
    local step = first.steps[1]
    local miningPlan = {unpack(route)}
    local start = {}
    for k, v in pairs(route[1]) do start[k] = v end
    start.map, start.mapName, start.mapID = first.map, first.mapName, step.mapID
    if first.maxL and start.maxL >= first.maxL then
        start.mob, start.mobLo, start.mobHi = first.mob, first.mobLo, first.mobHi
        start.steps = first.steps
    else
        start.mob, start.mobLo, start.mobHi = step.name:gsub("^.-%-", ""), step.lvLo, step.lvHi
        start.steps = { step }
    end
    miningPlan[1] = start
    miningPlans[key] = {race=raceLine, plan=miningPlan}
    return miningPlan
end

-- 某阵营可用的线路(含两阵营通用的 31-60 段)
function Core.GetLines(faction, db)
    db = db or IL.DB or {}
    faction = faction or db.faction
    local special
    if Core.IsHardcore(db) then
        special = HardcoreLineKey(faction)
    else
        special = SpecialLine(db, faction)
    end
    local out = {}
    for _, l in ipairs(IL.RouteLines or {}) do
        if l.key == special or (not special and not l.hardcore and not Core.IsSpecialLine(l.key)
            and (l.faction == "All" or l.faction == faction)) then
            out[#out + 1] = l
        end
    end
    return out
end

local function RaceStarter(faction)
    local _, _, key = Core.GetRaceInfo()
    local def = key and Core.GetLineDef(key)
    if def and (not faction or def.faction == faction) then return def end
    return Core.GetLineDef(faction == "Alliance" and "AllianceElwynn" or "HordeDurotar")
end

local function CandidateLines(level, faction, db)
    db = db or IL.DB
    local lines = Core.GetLines(faction, db)
    if not Core.IsHardcore(db) and db and db.startLine == "Shared" then
        return {level <= 30 and RaceStarter(faction or db.faction) or Core.GetLineDef("Shared")}
    end
    if level <= 12 and db and db.startLine then
        local out = {}
        for _, l in ipairs(lines) do
            if l.key == db.startLine or l.faction == "All" then out[#out + 1] = l end
        end
        if #out > 0 then return out end
    end
    return lines
end

-- 按"怪级贴合度 + 起手线"给所有可用路线段排序
function Core.RankRoutes(level, faction, db)
    db = db or IL.DB
    local hardcore = Core.IsHardcore(db)
    local out = {}
    for _, line in ipairs(CandidateLines(level, faction, db)) do
        local segs = Core.GetLineSegs(line.key)
        for i, seg in ipairs(segs) do
            if not hardcore or (level >= seg.minL and level <= seg.maxL and Core.HardcoreSegSafe(seg, level, db)) then
                out[#out + 1] = {
                    seg = seg, index = i, lineKey = line.key, lineName = line.name,
                    listName = line.key, line = line,
                    score = Core.ScoreSeg(seg, level, line.key),
                }
            end
        end
    end
    sort(out, function(a, b)
        if a.score ~= b.score then return a.score < b.score end
        return a.seg.minL < b.seg.minL
    end)
    return out
end

-- 当前等级的最优路线(按真实怪级)
function Core.PickBestRoute(level, faction, db)
    local r = Core.RankRoutes(level, faction, db)
    return r[1] and r[1].seg, r[1] and r[1].index, r[1] and r[1].list,
        r[1] and r[1].score, r
end

-- 根据等级/阵营取当前推荐路线段(只在该等级的可用段里挑怪级最贴合的)
function Core.GetRoute(level, faction, db)
    db = db or IL.DB
    if Core.IsHardcore(db) then return Core.GetOptimalRoute(level, faction, db) end
    local best, bestIdx, bestList, bestScore
    for _, line in ipairs(CandidateLines(level, faction, db)) do
        local segs = Core.GetLineSegs(line.key)
        for i, seg in ipairs(segs) do
            if level >= seg.minL and level <= seg.maxL then
                local s = Core.ScoreSeg(seg, level, line.key)
                if not bestScore or s < bestScore then
                    best, bestIdx, bestList, bestScore = seg, i, segs, s
                end
            end
        end
    end
    if best then return best, bestIdx, bestList end
    -- 没有命中区间:取等级最接近的一段
    local near, nearIdx, nearList, nearGap = nil, 1, nil, 99
    for _, line in ipairs(CandidateLines(level, faction, db)) do
        local segs = Core.GetLineSegs(line.key)
        for i, seg in ipairs(segs) do
            local gap = math.min(math.abs(level - seg.minL), math.abs(level - seg.maxL))
            if gap < nearGap then near, nearIdx, nearList, nearGap = seg, i, segs, gap end
        end
    end
    return near, nearIdx, nearList
end

-- 种族 -> 起手线路(UnitRace 返回的 fileName,如 Orc/Troll/Human)
function Core.GetRaceInfo()
    local raceName, raceFile = UnitRace("player")
    if type(raceName) == "table" then raceName, raceFile = raceName[1], raceName[2] end
    local key = raceFile and IL.RaceLine and IL.RaceLine[raceFile] or nil
    local def = key and Core.GetLineDef(key) or nil
    return raceName, raceFile, key, def and def.name or nil
end

-- 首次进游戏/点"按种族重设"时:把起手线路写进存档
function Core.DetectRaceLine(force)
    IL.DB = IL.DB or {}
    if IL.DB.startLine and not force then return IL.DB.startLine end
    local _, _, key, name = Core.GetRaceInfo()
    if key then
        IL.DB.startLine = key
        IL.DB.faction = (Core.GetLineDef(key) or {}).faction or IL.DB.faction
        if IL.DB.faction == "All" then IL.DB.faction = "Horde" end
    end
    return key, name
end


-- ============================================================
-- 全自动身份识别:阵营 + 种族起手线(玩家不用手选)
--   UnitFactionGroup 在中文客户端固定返回 "Horde"/"Alliance" 两个 token,
--   比 UnitFactionGroup 的本地化名更可靠,所以只认这两个值.
-- ============================================================
function Core.SyncIdentity(force)
    IL.DB = IL.DB or {}
    local group = UnitFactionGroup and UnitFactionGroup("player") or nil
    if group ~= "Horde" and group ~= "Alliance" then
        group = IL.DB.faction
    end
    if group ~= "Horde" and group ~= "Alliance" then group = "Horde" end
    IL.DB.faction = group

    -- 种族 -> 起手线(只在没设置过或强制时才覆盖玩家选择)
    Core.DetectRaceLine(force)
    IL.DB.faction = group  -- 起手线只影响路线，角色阵营以客户端为准。

    -- 起手线阵营与当前角色阵营不一致(换角色/转阵营)时自动纠正
    local cur = IL.DB.startLine and Core.GetLineDef(IL.DB.startLine)
    if not cur or (cur.faction ~= "All" and cur.faction ~= group) then
        local key = select(3, Core.GetRaceInfo())
        if key then
            IL.DB.startLine = key
        else
            -- 没有种族映射时按阵营给一个默认起手线
            IL.DB.startLine = (group == "Alliance") and "AllianceElwynn" or "HordeDurotar"
        end
    end

    -- 转阵营后，旧的部落采矿固定段也要解除，避免手动选段覆盖已纠正的起手线。
    local pinned = Core.GetLineDef(Core.ParseRouteKey(IL.DB.routeKey))
    if pinned and pinned.mining and pinned.faction ~= "All" and pinned.faction ~= group then
        IL.DB.routeKey, IL.DB.forceMap, IL.DB.routeMode = nil, nil, "optimal"
    end
    local raceName, _, _, lineName = Core.GetRaceInfo()
    return group, raceName, lineName
end

-- 路线键:用"线路 key + 段索引"唯一定位一段路线,便于存档选中项
-- 例如 "HordeDurotar:3" / "AllianceElwynn:2" / "Shared:1"
function Core.MakeRouteKey(listName, index)
    return listName .. ":" .. index
end

function Core.ParseRouteKey(key)
    if not key then return nil end
    local listName, idx = key:match("^([^:]+):(%d+)$")
    if not listName then return nil end
    return listName, tonumber(idx)
end

-- 某段属于哪条线路,第几段(自定义点位存档 key 用)
-- v4.10.9: 加缓存. RankRoutes 会按段评分,评分里又要拿段键,
--   以前每算一段都全表扫一遍(62 段 -> 3800 次比较);路线数据是静态的,键不会变.
local segKeyCache = setmetatable({}, { __mode = "k" })
function Core.GetSegKey(seg)
    if not seg then return nil end
    if seg.key then return seg.key, 0, "manual" end
    local hit = segKeyCache[seg]
    if hit then return hit[1], hit[2], hit[3] end
    for _, line in ipairs(IL.RouteLines or {}) do
        local segs = Core.GetLineSegs(line.key)
        for i, s in ipairs(segs) do
            if s == seg then
                local key = line.key .. ":" .. i
                segKeyCache[seg] = { key, i, line.key }
                return key, i, line.key
            end
        end
    end
    return nil
end

-- 列出某阵营可选的全部路线段(含通用段),供路线选择列表展示.
-- 返回 {{key, lineKey, lineName, index, seg, minL, maxL, map, mob}, ...}
function Core.ListRoutes(faction)
    local out = {}
    for _, line in ipairs(Core.GetLines(faction)) do
        local segs = Core.GetLineSegs(line.key)
        for i, seg in ipairs(segs) do
            out[#out + 1] = {
                key = Core.MakeRouteKey(line.key, i),
                lineKey = line.key, lineName = line.name,
                listName = line.key, index = i, seg = seg,
                minL = seg.minL, maxL = seg.maxL,
                map = seg.map, mob = seg.mob,
                main = line.main and true or false,
            }
        end
    end
    sort(out, function(a, b)
        if a.minL ~= b.minL then return a.minL < b.minL end
        return a.index < b.index
    end)
    return out
end

-- 按路线键取路线段 (seg, index, list)
function Core.GetRouteByKey(key)
    local listName, idx = Core.ParseRouteKey(key)
    if not listName then return nil end
    local list = Core.GetLineSegs(listName)
    if type(list) ~= "table" or not list[idx] then return nil end
    return list[idx], idx, list
end

-- 当前生效路线:若存档里手动选了某段则用它,否则按当前等级自动匹配.
-- 返回 seg, index, list, isManual
-- 地图属于哪个大陆(e = 东部王国, k = 卡里姆多) —— "自己选地图"用
Core.ZONE_CONTINENT = {
    e = { 1429, 1426, 1432, 1436, 1433, 1431, 1437, 1420, 1421, 1424, 1416, 1417,
          1422, 1423, 1425, 1418, 1427, 1428, 1434, 1435, 1419, 1430 },
    k = { 1411, 1412, 1413, 1440, 1442, 1441, 1443, 1445, 1446, 1444, 1449,
          1448, 1447, 1452, 1451, 1438, 1439, 1450 },
}

-- 一张图上怪的等级区间(从 ZD.ALL 算)
function Core.MapLevels(mapID)
    local ZD = IL.ZoneData
    local list = ZD and ZD.ALL and ZD.ALL[mapID]
    if type(list) ~= "table" then return nil end
    local lo, hi
    for i = 1, #list do
        local it = list[i]
        local a, b = tonumber(it and it[1]), tonumber(it and it[2])
        if a and a > 0 and (not lo or a < lo) then lo = a end
        if b and b > 0 and (not hi or b > hi) then hi = b end
    end
    if not lo then return nil end
    return lo, hi or lo
end

-- 一张图的"正常刷怪等级范围"
--   不能直接用 ZD.ALL 的 min/max:每张图都有 1 级小动物、50 级卫兵/稀有,
--   会把范围拉成 "3-50",选图完全没法用.
--   做法:找"怪最密集的连续 15 级窗口"(滑动窗口),返回该窗口内的实际等级范围.
--   丹莫罗 40 只 3-10 级怪 + 几只 40 级卫兵 -> 选 3-10 那个窗口,不会变 3-40.
local mapRangeCache = {}
function Core.MapLevelRange(mapID)
    if mapRangeCache[mapID] then
        local c = mapRangeCache[mapID]
        return c[1], c[2]
    end
    local ZD = IL.ZoneData
    local list = ZD and ZD.ALL and ZD.ALL[mapID]
    if type(list) ~= "table" then return nil end
    local lows = {}
    for i = 1, #list do
        local a = tonumber(list[i] and list[i][1])
        if a and a > 1 then lows[#lows + 1] = a end
    end
    local n = #lows
    if n == 0 then return nil end
    table.sort(lows)
    local SPAN = 15
    local bestStart, bestCount = lows[1], 0
    for i = 1, n do
        local st = lows[i]
        local cnt = 0
        for j = 1, n do
            local v = lows[j]
            if v >= st and v <= st + SPAN then cnt = cnt + 1 end
        end
        if cnt > bestCount then bestStart, bestCount = st, cnt end
    end
    local lo, hi
    for i = 1, n do
        local v = lows[i]
        if v >= bestStart and v <= bestStart + SPAN then
            if not lo or v < lo then lo = v end
            if not hi or v > hi then hi = v end
        end
    end
    if not lo then return nil end
    mapRangeCache[mapID] = { lo, hi or lo }
    return lo, hi or lo
end

-- 这张图上"适合我现在打"的怪(等级落在 [level-4, level+3] 这个经验最好的窗口)
--   返回 最低级, 最高级, 种数;没有合适的返回 nil
--   注意:不能用全图 min/max —— 每张图都有 1 级小动物,会把范围拉到 "1-60",没有意义
function Core.MapMobWindow(mapID, level)
    local ZD = IL.ZoneData
    local list = ZD and ZD.ALL and ZD.ALL[mapID]
    if type(list) ~= "table" then return nil end
    local lv = tonumber(level) or 1
    local wl, wh = lv - 4, lv + 3
    local lo, hi, n = nil, nil, 0
    for i = 1, #list do
        local it = list[i]
        local a, b = tonumber(it and it[1]), tonumber(it and it[2])
        if a and b and b >= wl and a <= wh then
            if not lo or a < lo then lo = a end
            if not hi or b > hi then hi = b end
            n = n + 1
        end
    end
    if n == 0 then return nil end
    return lo, hi, n
end

-- 找某张地图上等级最合适的段(自己选地图时用)
function Core.FindSegOnMap(mapID, level, faction)
    if not (Core.GetLines and Core.GetLineSegs) then return nil end
    local ZD = IL.ZoneData
    local target = ZD and ZD.GetName and ZD.GetName(mapID) or nil
    local best, bestGap
    local function scan(fac)
        local lines = Core.GetLines(fac, {})
        for li = 1, #(lines or {}) do
            local segs = Core.GetLineSegs(lines[li].key)
            for i = 1, #(segs or {}) do
                local s = segs[i]
                local step = s.steps and s.steps[1]
                local mid = step and step.mapID
                local mname = s.map or (step and step.mapName)
                if mid == mapID or (target and mname == target) then
                    local lo, hi = tonumber(s.minL) or 0, tonumber(s.maxL) or 0
                    if level >= lo and level <= hi then return s end
                    local gap = (level < lo) and (lo - level) or (level - hi)
                    if not bestGap or gap < bestGap then best, bestGap = s, gap end
                end
            end
        end
        return nil
    end
    local hit = scan(faction)
    if hit then return hit end
    hit = scan("All")
    if hit then return hit end
    if best then return best end

    -- 这条图不在任何路线上:就地造一个"合成段",让"本段可打怪"/导航照样能用
    --   (用户反馈:点某些地图,下面的可打怪列表不更新 —— 因为原来这里直接返回 nil)
    local nm = ZD and ZD.GetName and ZD.GetName(mapID)
    local lo, hi = Core.MapLevelRange(mapID)
    if not nm or not lo then return nil end
    local camps = ZD.CAMPS and ZD.CAMPS[mapID]
    local c0 = (type(camps) == "table" and camps[1]) or nil
    return {
        key = "manual:" .. tostring(mapID),
        map = nm, minL = lo, maxL = hi,
        mob = "本图所有怪", spots = "你手动选的图",
        note = "手动选图", synthetic = true,
        steps = { {
            mapID = mapID, mapName = nm,
            name = (c0 and c0.name) or "营地",
            x = (c0 and c0.x) or 50, y = (c0 and c0.y) or 50,
        } },
    }
end

-- 这段路线在什么地图上,以及那个地图对本阵营安不安全
--   返回 "safe"(自己领地) / "contested"(争夺/中立) / "enemy"(敌对领地)
function Core.SegRisk(seg, faction)
    local ZD = IL.ZoneData
    if not (seg and ZD and ZD.RiskOf) then return "contested" end
    local step = Core.ActiveMine(seg) or (type(seg.steps) == "table" and seg.steps[1])
    local mid = step and step.mapID
    if not mid and step and step.mapName and IL.Nav and IL.Nav.ResolveMapID then
        mid = IL.Nav.ResolveMapID(step.mapName)
    end
    if not mid and seg.mapName and IL.Nav and IL.Nav.ResolveMapID then
        mid = IL.Nav.ResolveMapID(seg.mapName)
    end
    if not mid then return "contested" end
    return ZD.RiskOf(mid, faction)
end

local function ResetRouteSelection(db)
    db.routeMode = "optimal"
    db.routeKey = nil
    db.forceMap = nil
    Core.ClearMobCache()
    if IL.Nav and IL.Nav.ClearHold then IL.Nav.ClearHold() end
end

local function IsOrdinaryLine(key, faction)
    local def = Core.GetLineDef(key)
    return def and not Core.IsSpecialLine(key) and not def.hardcore
        and (def.faction == "All" or not faction or def.faction == faction)
end

local function RestoreOrdinaryLine(db)
    local saved = db.ordinaryStartLine
    db.ordinaryStartLine = nil
    if IsOrdinaryLine(db.startLine, db.faction) then return end
    if Core.IsSpecialLine(db.startLine) and IsOrdinaryLine(saved, db.faction) then
        db.startLine = saved
        return
    end
    db.startLine = RaceStarter(db.faction).key
end

function Core.UseOptimalRoute()
    IL.DB = IL.DB or {}
    RestoreOrdinaryLine(IL.DB)
    IL.DB.hardcore = false
    ResetRouteSelection(IL.DB)
    return IL.DB.startLine
end

function Core.SetSpecialLine(key)
    IL.DB = IL.DB or {}
    if not Core.IsSpecialLine(key, IL.DB.faction) or #Core.GetLineSegs(key) == 0 then return false end
    if not Core.IsSpecialLine(IL.DB.startLine) then
        RestoreOrdinaryLine(IL.DB)
        IL.DB.ordinaryStartLine = IL.DB.startLine
    end
    IL.DB.startLine = key
    IL.DB.hardcore = false
    ResetRouteSelection(IL.DB)
    return true
end

function Core.SetGoldLine()
    return Core.SetSpecialLine("GoldHumanoid")
end

function Core.SetHardcore(on)
    if not on then
        Core.UseOptimalRoute()
        return true
    end
    IL.DB = IL.DB or {}
    if #Core.GetLineSegs(HardcoreLineKey(IL.DB.faction)) == 0 then return false end
    RestoreOrdinaryLine(IL.DB)
    IL.DB.hardcore = true
    ResetRouteSelection(IL.DB)
    return true
end

function Core.GetActiveRoute(level, faction, db)
    db = db or IL.DB
    if Core.IsHardcore(db) then
        local seg, index, plan = Core.GetOptimalRoute(level, faction, db)
        return seg, index, plan, false, Core.SegRisk(seg, faction)
    end
    local seg, idx, list, isManual
    -- 自己选地图:优先按指定地图找段
    if db and db.forceMap then
        -- 同张图可有多个升级段，只接受当前阵营方案内与地图相符的段。
        if db.routeMode == "optimal" and db.routeKey then
            local plan = Core.BuildOptimalPlan(faction, db)
            for i, candidate in ipairs(plan) do
                local step = candidate.steps and candidate.steps[1]
                if (candidate.mapID or (step and step.mapID)) == db.forceMap and Core.GetSegKey(candidate) == db.routeKey then
                    return candidate, i, plan, true, Core.SegRisk(candidate, faction)
                end
            end
        end
        local mseg = Core.FindSegOnMap(db.forceMap, level, faction)
        if mseg then
            return mseg, 1, nil, true, Core.SegRisk(mseg, faction)
        end
    end
    if db and db.routeMode == "optimal" then
        local oseg, oidx, olist = Core.GetOptimalRoute(level, faction, db)
        if oseg and IL.Efficiency and IL.Efficiency.RouteIndex and db==IL.DB then
            oidx=IL.Efficiency.RouteIndex(olist,oidx,level)
            oseg=olist[oidx]
        end
        if oseg then seg, idx, list, isManual = oseg, oidx, olist, false end
    end
    if not seg and db and db.routeMode == "manual" and db.routeKey then
        local s2, i2, l2 = Core.GetRouteByKey(db.routeKey)
        if s2 and not s2.hardcore then seg, idx, list, isManual = s2, i2, l2, true end
    end
    if not seg then
        local s3, i3, l3 = Core.GetRoute(level, faction, db)
        seg, idx, list, isManual = s3, i3, l3, false
    end
    -- "默认安全优先"整套按用户要求删掉了:路线就按最优等级效率走,
    -- 不再因为 PVP 风险把段换掉。风险等级仍然返回(界面用来提示"这是争夺区")。
    local risk = Core.SegRisk(seg, faction)
    return seg, idx, list, isManual, risk
end

-- ============================================================
-- 本段可打怪种(v4.7.1)
--   以前每段只配一个怪名,碰上"异种群居蝎"这种难打的就没得选.
--   这里从 ZoneData.CAMPS 里把等级范围和本段重叠的营地全找出来,按刷点数排序,
--   玩家可以在路线页点选任意一种,导航第 1 步直接换成它的营地.
-- ============================================================
local mobCache = {}
local mobCacheCount = 0

-- 经典怪物等级色(和游戏里姓名板一个规则):用"最低等级"判
--   (你实际打到的大多是最低那只;用最高等级会把 20-21 级判成黄,实际打 20 级却是绿)
--   d = 怪最低等级 - 你的等级
--   d >= 5 红(太高,打不动) / d >= 3 橙(偏高) / d >= -2 黄(正合适)
--   d >= -4 绿(略低,好打)   / 否则 灰(太低,经验很少)
-- 排序权重:tier 越小越优先(黄 -> 绿 -> 橙 -> 灰 -> 红)
IL.MOB_LVCOLOR = {
    gray   = { 0.55, 0.55, 0.55 },
    green  = { 0.40, 0.88, 0.40 },
    yellow = { 0.98, 0.92, 0.40 },
    orange = { 0.98, 0.62, 0.26 },
    red    = { 0.96, 0.34, 0.30 },
}

function Core.MobLevelTier(lo, hi, plv)
    -- 用"最低等级"判色:你实际打到的大多是最低那只,
    -- 而且比用最高等级保守(不会把 20-21 级的怪按 21 算成黄色,实际打 20 级却是绿色)
    local lv = tonumber(lo) or tonumber(hi) or 1
    local p = tonumber(plv) or 1
    local d = lv - p
    if d >= 5 then return 4, "red", d end
    if d >= 3 then return 2, "orange", d end
    if d >= -2 then return 0, "yellow", d end
    if d >= -4 then return 1, "green", d end
    return 3, "gray", d
end

-- 可打怪列表范围:
--   "map" = 整张地图的所有怪种(默认,能看到这张图有哪些怪、什么等级)
--   "seg" = 只看与本段等级窗口重叠的怪(旧口径,怪少但都"刚好合适")
function Core.GetMobScope()
    local v = IL.DB and IL.DB.mobScope
    if v == "seg" or v == "map" then return v end
    return "map"
end

function Core.SetMobScope(scope)
    IL.DB = IL.DB or {}
    IL.DB.mobScope = (scope == "seg") and "seg" or "map"
    Core.ClearMobCache()
    return IL.DB.mobScope
end

-- 备选只在手动导航期间生效。路段仍按原线路升级，怪物列表和地图跟随当前矿区。
function Core.ActiveMine(seg)
    if seg and seg.autoSteps and IL.Nav and IL.Nav.HasHold(seg) then
        local i = IL.Nav.GetAutoStep()
        if i > seg.autoSteps then return seg.steps[i], i end
    end
end

-- 沿用「线路:段号」格式，单独保存备选矿区的锁怪，避免覆盖主线和其他矿洞。
function Core.MobPickKey(seg, stepIndex)
    local key, index, line = Core.GetSegKey(seg)
    if key and seg.autoSteps then
        local i = stepIndex or select(2, Core.ActiveMine(seg))
        if i and i > seg.autoSteps then key = Core.MakeRouteKey(line .. "Alt" .. i, index) end
    end
    return key, index, line
end

local function SegMapID(seg)
    if not seg then return nil end
    local mine = Core.ActiveMine(seg)
    if mine then return mine.mapID end
    if seg.mapID then return seg.mapID end
    if type(seg.steps) == "table" and seg.steps[1] and seg.steps[1].mapID then
        return seg.steps[1].mapID
    end
    if IL.Nav and IL.Nav.ResolveMapID then
        local ok, id = pcall(IL.Nav.ResolveMapID, seg.map or seg.mapName)
        if ok then return id end
    end
    return nil
end

local function HasTarget()
    if type(UnitExists) ~= "function" then return false end
    local ok, exists = pcall(UnitExists, "target")
    return ok and not IL.IsSecret(exists) and not not exists
end

local function ReadTargetName()
    local ok, name = pcall(UnitName, "target")
    if ok and type(name) == "string" and not IL.IsSecret(name) and name ~= "" then
        return name
    end
end

local function StepNameTail(name)
    if type(name) ~= "string" then return "" end
    local tail = name:match("^.-%-%s*(.+)$") or name
    return tail:match("^%s*(.-)%s*$")
end

local function MatchesPick(mob, name, mapID, npcID)
    if not name or (mapID and mob.mapID ~= mapID) then return false end
    if npcID then return mob.npcID == npcID end
    return mob.name == name or mob.clientName == name
end

local function PersonalPoints(mapID)
    local maps = IL.DB and IL.DB.mobPts
    local points = type(maps) == "table" and maps[mapID]
    if type(points) == "table" then return points end
end

local function ValidPoint(pt)
    return type(pt) == "table" and type(pt[1]) == "number" and pt[1] > 0 and pt[1] <= 100
        and type(pt[2]) == "number" and pt[2] > 0 and pt[2] <= 100
end

function Core.MobWithinGap(mob, level, gap)
    if not mob or not Core.MeetsLevelGap(mob.hi, level, gap) then return false end
    local name = mob.name
    if not name and mob.npcID and IL.Data then
        local row, map = IL.Data.NPC(mob.npcID, mob.mapID)
        if row and map == mob.mapID then
            if not Core.MeetsLevelGap(row[2], level, gap) then return false end
            name = row[3]
        end
    end
    local points = PersonalPoints(mob.mapID)
    local pt = points and (points[mob.npcID] or points[name])
    if type(pt) == "table" and (pt[4] or pt[3]) and not Core.MeetsLevelGap(pt[4] or pt[3], level, gap) then return false end
    local scan = type(ILRDB) == "table" and ILRDB.scan
    local maps = type(scan) == "table" and scan.maps
    local entry = type(maps) == "table" and maps[mob.mapID]
    local observed = type(entry) == "table" and type(entry.mobs) == "table" and entry.mobs[mob.npcID]
    return type(observed) ~= "table" or not observed.hi or Core.MeetsLevelGap(observed.hi, level, gap)
end

function Core.HardcoreMobSafe(mob, level)
    return level and level >= 6 and Core.MobWithinGap(mob, level, math.max(4, Core.RequiredLevelGap()))
end

-- 本段等级范围内所有可打怪种(按刷点数从多到少)
function Core.GetSegMobs(seg, scope)
    if not seg then return {} end
    scope = scope or Core.GetMobScope()
    -- 当前角色等级:用来判断"这只怪的等级合不合适"(黄/绿/橙/灰/红都按它算)
    -- 必须走 IL.PlayerLevel():直接读 UnitLevel 在部分客户端是 secret,
    -- 读不到就退回 seg.minL,判色基准会整体偏低(23 级按 20 级算 -> 该绿标黄)
    local plv = (IL.PlayerLevel and IL.PlayerLevel())
        or (IL.APINum and IL.APINum(UnitLevel, "player"))
        or tonumber(seg.minL) or 1
    local hardcore = seg.hardcore or Core.IsHardcore()
    if hardcore and plv < 6 then return {} end
    local gap = math.max(hardcore and 4 or 0, Core.RequiredLevelGap())
    local preferHuman = IL.DB and IL.DB.preferHumanoid == true

    -- 缓存必须带玩家等级:颜色和排序都是按当前等级算的,
    -- 不带等级的话升一级后列表还是旧颜色(电角蜥蜴 22 级黄、23 级该绿,却一直不变)
    -- 也带上目标怪的名字/等级:选中一只怪时那一行要按它的真实等级判色
    local tName, tLv, tId
    if HasTarget() then
        local name = ReadTargetName()
        local level = name and IL.APINum(UnitLevel, "target")
        if level and level > 0 then
            tName, tLv = name, level
            if gap > 0 and IL.NpcIdOf then tId = IL.NpcIdOf("target") end
        end
    end

    local segKey, _, lineKey = Core.MobPickKey(seg)
    local gold = lineKey == "GoldHumanoid"
    local key = (segKey or tostring(seg))
        .. "|" .. tostring(scope) .. "|L" .. tostring(plv)
        .. "|T" .. tostring(tName) .. ":" .. tostring(tLv) .. (preferHuman and "|H" or "")
    -- 等级限制立即响应扫描器记录的新最高怪级。
    if gap == 0 and mobCache[key] then return mobCache[key] end

    -- 判色:默认用 DB 里的最低等级;如果某只怪正好是你的当前目标,
    -- 就用它的真实等级(和游戏里 tooltip/姓名板看到的是同一只、同一级)
    local function Judge(cname, clientName, lo, hi)
        local lv = lo
        -- 私服改过名字的怪:UnitName 给的是客户端名,库里存的是旧名,
        -- 两个都要比,否则改名怪的等级色永远按 DB 算(游戏里看到的不一样)
        if tName and tLv and (cname == tName or (clientName and clientName == tName)) then
            lv = tLv
        end
        return Core.MobLevelTier(lv, lv, plv)
    end

    local out = {}
    local ZD = IL.ZoneData
    local mapID = SegMapID(seg)
    -- 以前这里是 if camps then:只有 ZD.CAMPS 有数据的地图才会去列怪.
    -- 丹莫罗(1426)这类"QuestieDB 没有刷新点、但 ZD.ALL 有怪名"的图会被整段跳过,
    -- 结果 1 级侏儒拿到的段列出 0 种怪. 改成只要知道地图就进,营地库只当兜底.
    local camps = (ZD and ZD.CAMPS and mapID and ZD.CAMPS[mapID]) or {}
    if mapID and ZD then
        local minL = tonumber(seg.minL) or 0
        local maxL = tonumber(seg.maxL) or 0
        local seen = {}
        local seenId = {}      -- 同 ID 只收一次(实测改名后名字会变,不能只按名字去重)
        local steps, knownHigh, knownHighId = {}, {}, {}
        for _, step in ipairs(seg.steps or {}) do
            if not step.mapID or step.mapID == mapID then
                local name = StepNameTail(step.name)
                if name ~= "" then steps[name] = true end
            end
        end
        local function InScope(name, lo, hi, originalName)
            return scope == "map" or steps[name] or (originalName and steps[originalName])
                or (lo and hi and hi >= minL and lo <= maxL)
        end
        -- ① 全量怪物库(ZD.ALL):一张图里所有可打怪种,带各自的刷点质心.
        --    以前只收每个营地聚类的"代表怪"(刷点最多的那只),同簇的其它怪全被丢掉,
        --    结果贫瘠之地只显示 33 种,而 QuestieDB 里这张图有 90+ 种.
        local allData = ZD.ALL and ZD.ALL[mapID]
        -- 内置刷点表包含服务端数据及历史采集字段，按地图和 NPC ID 匹配。
        local scanEntry = ZD.SCAN and ZD.SCAN[mapID]
        local scanData = scanEntry and scanEntry.mobs
        if allData then
            local MT0 = IL.MobType
            for i = 1, #allData do
                local e = allData[i]
                local lo0, hi0 = tonumber(e[1]), tonumber(e[2])
                local nm0 = e[3]
                -- 第 7 个字段是 NPC ID:idTip 这类插件也是用 GUID 里的这个 ID,
                -- 有了它就能跟游戏客户端/其他插件对账,同名不同 ID 也不会混
                local id0 = tonumber(e[7])
                local x0, y0 = tonumber(e[4]), tonumber(e[5])
                local n0 = tonumber(e[6]) or 0
                local sc0 = (scanData and id0) and scanData[id0] or nil
                if sc0 then
                    lo0 = tonumber(sc0[1]) or lo0
                    local scanHi = tonumber(sc0[2])
                    if gap > 0 and hi0 and scanHi then hi0 = math.max(hi0, scanHi)
                    else hi0 = scanHi or hi0 end
                    if type(sc0[3]) == "string" and sc0[3] ~= "" then nm0 = sc0[3] end
                    local sx, sy = tonumber(sc0[7]), tonumber(sc0[8])
                    if sx and sy and sx > 0 and sy > 0 then
                        -- 点数取两者的较大值:实测 3 个点不该把库里 20 个点改成 3(会影响排序权重)
                        x0, y0 = sx, sy
                        n0 = math.max(n0 or 0, tonumber(sc0[9]) or 0)
                    end
                end
                if lo0 and hi0 and nm0 and nm0 ~= "" then
                    if gap > 0 then
                        knownHigh[nm0] = math.max(knownHigh[nm0] or 0, hi0)
                        knownHigh[e[3]] = math.max(knownHigh[e[3]] or 0, hi0)
                        if id0 then knownHighId[id0] = hi0 end
                    end
                    local skip0 = IL.DB and IL.DB.mobSkip and IL.DB.mobSkip[nm0]
                    -- 去重口径:有 NPCID 就只按 ID 去重,没有 ID 才按名字.
                    --   以前两个条件同时用,导致"同名不同 ID"被悄悄丢掉
                    --   (现网实例:邪鳍先知 1544/250282、Plague Zombie 30028/30029)
                    local dup = (id0 and seenId[id0]) or ((not id0) and seen[nm0])
                    if InScope(nm0, lo0, hi0, e[3]) and not skip0 and not dup
                        and not (MT0 and MT0.IsCritter and MT0.IsCritter(nm0)) then
                        seen[nm0] = true
                        if id0 then seenId[id0] = true end
                        -- 客户端名字优先(idTip 口径):私服改过名的怪,列表显示游戏里的真名.
                        -- 查不到就是 nil,显示时回落到库里的名字.
                        local client0 = id0 and IL.NpcNameCached and IL.NpcNameCached(id0) or nil
                        -- 类型 / 可剥皮 / 分类 / 血量:实测优先(索引 4/5/6/10),没有才问 MobType 表
                        local kind0 = (sc0 and type(sc0[4]) == "string" and sc0[4] ~= "") and sc0[4] or nil
                        if not kind0 and MT0 and MT0.Kind then kind0 = MT0.Kind(nm0) end
                        local skin0
                        -- 只有"类型确实采到了"才信实测的可剥皮位;
                        -- 否则 build_all_mobs 写的是 0(类型未知),会把能剥皮的怪误判成不可剥
                        if sc0 and type(sc0[4]) == "string" and sc0[4] ~= ""
                            and tonumber(sc0[5]) ~= nil then
                            skin0 = (tonumber(sc0[5]) == 1)
                        elseif MT0 and MT0.CanSkin then
                            skin0 = MT0.CanSkin(nm0) or false
                        else
                            skin0 = false
                        end
                        local item0 = {
                            name = nm0, x = x0, y = y0, n = n0,
                            lo = lo0, hi = hi0, mapID = mapID, npcID = id0,
                            clientName = client0,
                            kind = kind0,
                            canSkin = skin0,
                            rank = (MT0 and MT0.Rank and MT0.Rank(nm0)) or 1,
                            kindLabel = (MT0 and MT0.Label and MT0.Label(nm0)) or "",
                            clsCode = (sc0 and tonumber(sc0[6])) or nil,
                            hp = (sc0 and tonumber(sc0[10])) or nil,
                        }
                        -- 坐标 0,0 = 没有刷点数据(无坐标的怪也统一走 7 字段,好在 e[7] 取 ID)
                        if not x0 or not y0 or x0 <= 0 or y0 <= 0 then item0.noPos = true end
                        item0.lvTier, item0.lvColorName, item0.lvDiff = Judge(nm0, client0, lo0, hi0)
                        if hi0 < plv - 4 then item0.lvGap = (plv - 4) - hi0
                        elseif lo0 > plv + 3 then item0.lvGap = lo0 - (plv + 3)
                        else item0.lvGap = 0 end
                        out[#out + 1] = item0
                    end
                end
            end
        end
        -- ② 营地库(ZD.CAMPS):补全量库里没有的(理论上不会缺,留着兜底)
        -- ZD.CAMPS 里每项是数组:{x, y, avg, n, name, lo, hi}
        for i = 1, #camps do
            local c = camps[i]
            local cx, cy = c[1], c[2]
            local cn = tonumber(c[4]) or 0
            local cname = c[5]
            local lo, hi = tonumber(c[6]), tonumber(c[7])
            -- 整图模式不过滤等级(整张图的怪都列出来);本段模式只看重叠窗口
            if lo and hi and cname and cname ~= "" and InScope(cname, lo, hi) then
                local MT = IL.MobType
                local skip = IL.DB and IL.DB.mobSkip and IL.DB.mobSkip[cname]
                -- 小动物没经验 + 玩家手动拉黑的怪,都不进推荐列表
                if not skip and not (MT and MT.IsCritter and MT.IsCritter(cname)) and not seen[cname] then
                    seen[cname] = true
                    local kind = MT and MT.Kind and MT.Kind(cname) or nil
                    out[#out + 1] = {
                        name = cname, x = cx, y = cy,
                        n = cn, lo = lo, hi = hi, mapID = mapID,
                        kind = kind,
                        canSkin = (MT and MT.CanSkin and MT.CanSkin(cname)) or false,
                        rank = (MT and MT.Rank and MT.Rank(cname)) or 1,
                        kindLabel = (MT and MT.Label and MT.Label(cname)) or "",
                    }
                    -- 等级分档 + 颜色(黄/绿/橙/灰/红) + 相差级数
                    local item = out[#out]
                    item.lvTier, item.lvColorName, item.lvDiff = Judge(cname, item.clientName, lo, hi)
                    -- 兼容旧字段:0 表示在你 -4..+3 的划算区间
                    if hi < plv - 4 then item.lvGap = (plv - 4) - hi
                    elseif lo > plv + 3 then item.lvGap = lo - (plv + 3)
                    else item.lvGap = 0 end
                end
            end
        end
        -- ---- 补上"有名字有等级、但 QuestieDB 没给刷点"的怪种 ----
        -- 这些怪在游戏里真实存在,不能因为没坐标就从列表里消失;
        -- 标 noPos=true、点数显示"无刷点",点选时提示自己去找(找到后 /il mobhere 记录一次).
        local function AddNoPos(cname, lo, hi, npcID)
            -- 返回新建的 item(失败返回 nil):调用方要给它补坐标,
            -- 以前靠 out[#out] 取,一旦这里提前 return 就会把列表最后一行改成这只怪
            if not cname or cname == "" or seen[cname] then return nil end
            if not (lo and hi) then return nil end
            if not InScope(cname, lo, hi) then return nil end
            local MT = IL.MobType
            if IL.DB and IL.DB.mobSkip and IL.DB.mobSkip[cname] then return nil end
            if MT and MT.IsCritter and MT.IsCritter(cname) then return nil end
            seen[cname] = true
            local item = {
                name = cname, n = 0, lo = lo, hi = hi, mapID = mapID, npcID = tonumber(npcID),
                kind = (MT and MT.Kind and MT.Kind(cname)) or nil,
                canSkin = (MT and MT.CanSkin and MT.CanSkin(cname)) or false,
                rank = (MT and MT.Rank and MT.Rank(cname)) or 1,
                kindLabel = (MT and MT.Label and MT.Label(cname)) or "",
                noPos = true,
            }
            item.lvTier, item.lvColorName, item.lvDiff = Judge(cname, item.clientName, lo, hi)
            -- 兼容旧字段:离"你 -4..+3 划算区间"差几级
            if hi < plv - 4 then item.lvGap = (plv - 4) - hi
            elseif lo > plv + 3 then item.lvGap = lo - (plv + 3)
            else item.lvGap = 0 end
            out[#out + 1] = item
            return item
        end

        local extra = ZD and ZD.MOBS and ZD.MOBS[mapID]
        if extra then
            for i = 1, #extra do
                local e = extra[i]
                AddNoPos(e[3], tonumber(e[1]), tonumber(e[2]), tonumber(e[4]))
            end
        end

        local personalPoints = {}
        local mapPts = PersonalPoints(mapID)
        if mapPts then
            for key, pt in pairs(mapPts) do
                if ValidPoint(pt) then
                    local id = type(key) == "number" and key or nil
                    local name = id and pt.name or key
                    local item
                    for _, mob in ipairs(out) do
                        if (id and mob.npcID == id) or (not id and (mob.name == name or mob.clientName == name)) then
                            item = mob
                            break
                        end
                    end
                    if not item and type(name) == "string" then
                        local lo = tonumber(pt[3]) or plv
                        item = AddNoPos(name, lo, tonumber(pt[4]) or lo, id)
                    end
                    if item and (id or not ValidPoint(mapPts[item.npcID])) then
                        item.x, item.y, item.noPos = pt[1], pt[2], nil
                        personalPoints[item] = pt
                    end
                end
            end
        end
        if gap > 0 then
            local safe = {}
            for _, mob in ipairs(out) do
                local pt = personalPoints[mob] or (mapPts and mapPts[mob.name])
                local ptHi = type(pt) == "table" and (tonumber(pt[4]) or tonumber(pt[3]))
                local dbHigh = knownHighId[mob.npcID] or knownHigh[mob.name]
                local isTarget = tId and mob.npcID == tId
                    or not tId and tName and (tName == mob.name or tName == mob.clientName)
                mob.hi = math.max(mob.hi, ptHi or 0, dbHigh or 0, (isTarget and tLv) or 0)
                if Core.MobWithinGap(mob, plv, gap) then safe[#safe + 1] = mob end
            end
            out = safe
        end
        if gold then
            local humanoids = {}
            for _, mob in ipairs(out) do
                if mob.kind == "h" then humanoids[#humanoids + 1] = mob end
            end
            out = humanoids
        end

        -- 排序:先按等级分档(黄 -> 绿 -> 橙 -> 灰 -> 红),同档有坐标的优先,再可剥皮,最后刷点数
        table.sort(out, function(a, b)
            if preferHuman and (a.kind == "h") ~= (b.kind == "h") then return a.kind == "h" end
            local ta, tb = a.lvTier or 0, b.lvTier or 0
            if ta ~= tb then return ta < tb end
            -- 有刷点的排前面(能直接导航),无刷点的排同档最后
            if (a.noPos and not b.noPos) then return false end
            if (b.noPos and not a.noPos) then return true end
            local ra, rb = a.rank or 1, b.rank or 1
            if ra ~= rb then return ra < rb end
            if a.n ~= b.n then return a.n > b.n end
            return tostring(a.name) < tostring(b.name)
        end)
        -- 步骤行、怪物列表和导航共用路线坐标，保留玩家亲测坐标。
        local aligned = {}
        for _, step in ipairs(seg.steps or {}) do
            if (not step.mapID or step.mapID == mapID) and step.x and step.y then
                local mob = Core.MatchSegMob(seg, step, out)
                local tail = StepNameTail(step.name)
                if mob and (step.npcID or mob.name == tail or mob.clientName == tail or mob.name == step.name)
                    and not aligned[mob] and not personalPoints[mob] then
                    mob.x, mob.y, mob.noPos = step.x, step.y, nil
                    aligned[mob] = true
                end
            end
        end
    end
    -- 默认第一行与导航首步一致。只移动本次列表内的怪，保留过滤和其余排序。
    -- 传入已生成的列表，避免匹配时递归取缓存。
    if not seg.synthetic and #out > 1 and (not preferHuman or seg.mining or out[1].kind ~= "h") then
        local step = Core.ActiveMine(seg) or (seg.steps and seg.steps[1])
        local mob, idx = Core.MatchSegMob(seg, step, out)
        if not mob and not (step and step.npcID) then
            for name in string.gmatch(seg.mob or "", "[^/]+") do
                mob, idx = Core.MatchSegMob(seg, name, out)
                if mob then break end
            end
        end
        if idx and idx > 1 then table.insert(out, 1, table.remove(out, idx)) end
    end
    -- 锁定推荐怪后保持首行位置，避免再次点击误选重新排序后的另一只。
    local target = IL.Efficiency and IL.Efficiency.Get(seg)
    local db = IL.DB or {}
    local pick = db.mobPick and db.mobPick[segKey]
    local pickMap = db.mobPickMap and tonumber(db.mobPickMap[segKey])
    local pickID = db.mobPickID and tonumber(db.mobPickID[segKey])
    if target and target.alternatives and not pick then
        -- 在当前筛选结果内置顶备选，不扩大范围。
        for j=#target.alternatives,1,-1 do
            for i,m in ipairs(out) do
                if m.npcID==target.alternatives[j].npcID then
                    table.insert(out,1,table.remove(out,i))
                    break
                end
            end
        end
    end
    if target or pick then
        for i,m in ipairs(out) do
            if (target and not pick and m.npcID == target.npcID) or MatchesPick(m, pick, pickMap, pickID) then
                if i > 1 then table.insert(out,1,table.remove(out,i)) end
                break
            end
        end
    end
    if gap > 0 then return out end
    -- key 里带了"目标名/目标等级",换目标就会新增一整张图的怪列表;
    -- 不设上限会一直堆.超过 200 条就整体清空重建(代价远小于堆内存).
    if mobCacheCount >= 200 then
        wipe(mobCache)
        mobCacheCount = 0
    end
    if not mobCache[key] then mobCacheCount = mobCacheCount + 1 end
    mobCache[key] = out
    return out
end

-- 把路线步骤名匹配到"本段可打怪"里的真实怪种(v4.10.7)
--   步骤名常带地图前缀("杜隆塔尔-钢鬃野猪人"),列表里是"钢鬃野猪人";
--   也兼容客户端名和"多怪 A / B"的写法。匹配不到返回 nil(调用方保持原行为).
function Core.MatchSegMob(seg, stepOrName, mobs)
    if not seg or not stepOrName then return nil end
    local step = type(stepOrName) == "table" and stepOrName or nil
    local raw = step and step.name or stepOrName
    if type(raw) ~= "string" or raw == "" then return nil end
    mobs = mobs or Core.GetSegMobs(seg)
    if type(mobs) ~= "table" or #mobs == 0 then return nil end

    if not step then
        for _, candidate in ipairs(seg.steps or {}) do
            if candidate.name == raw then step = candidate; break end
        end
    end
    if step and step.npcID then
        for i, mob in ipairs(mobs) do
            if mob.npcID == step.npcID and (not step.mapID or mob.mapID == step.mapID) then return mob, i end
        end
        return nil
    end

    -- 去掉第一段"地图-"前缀(路线数据里统一用 ASCII 连字符,不要用多字节字符类)
    local tail = StepNameTail(raw)

    local function hit(m)
        if not m then return false end
        if m.name == raw or m.name == tail then return true end
        if m.clientName and (m.clientName == raw or m.clientName == tail) then return true end
        return false
    end

    local best, bestIdx, bestDistance
    for i, m in ipairs(mobs) do
        if hit(m) then
            if not (step and step.x and step.y) then return m, i end
            local distance = math.huge
            if not m.noPos and m.x and m.y then
                distance = (step.x - m.x)^2 + (step.y - m.y)^2
            end
            if not bestDistance or distance < bestDistance then
                best, bestIdx, bestDistance = m, i, distance
            end
        end
    end
    if best then return best, bestIdx end

    -- 包含匹配:两边都至少 3 个字才比,取名字最长的那个,避免"猪"这种短词误命中
    if #tail >= 3 then
        local best, bestIdx, bestLen = nil, nil, 0
        for i, m in ipairs(mobs) do
            local n = m.name
            if type(n) == "string" and #n >= 3 then
                if string.find(tail, n, 1, true) or string.find(n, tail, 1, true) then
                    if #n > bestLen then best, bestIdx, bestLen = m, i, #n end
                end
            end
        end
        if best then return best, bestIdx end
    end
    return nil
end

function Core.MarkMobHere()
    if not HasTarget() then return false, "先选中一只怪" end
    local nm = ReadTargetName()
    if not nm then return false, "读不到目标名字" end
    -- GetPlayerPos 返回三值: uiMapID, x, y
    local ok, mapID, px, py
    if IL.Nav and IL.Nav.GetPlayerPos then
        ok, mapID, px, py = pcall(IL.Nav.GetPlayerPos)
    end
    if not (ok and IL.Num(mapID) and IL.Num(px) and IL.Num(py)) then
        return false, "读不到你的位置(先走进地图里)"
    end
    local lv = (IL.APINum and IL.APINum(UnitLevel, "target")) or 0
    if lv <= 0 then return false, "读不到目标等级" end
    IL.DB = IL.DB or {}
    if IL.DB.mobPts ~= nil and (type(IL.DB.mobPts) ~= "table"
        or (IL.DB.mobPts[mapID] ~= nil and not PersonalPoints(mapID))) then
        return false, "个人刷点存档格式异常，未覆盖原记录"
    end
    IL.DB.mobPts = IL.DB.mobPts or {}
    IL.DB.mobPts[mapID] = IL.DB.mobPts[mapID] or {}
    local id = IL.NpcIdOf and IL.NpcIdOf("target")
    IL.DB.mobPts[mapID][id or nm] = { px, py, lv, lv, name = nm }
    Core.ClearMobCache()
    return true, string.format("%s Lv%d 已记录 (%.1f, %.1f)", nm, lv, px, py)
end

-- 清掉"本段可打怪"缓存(黑名单/类型表变了要清)
function Core.ClearMobCache()
    mobCache = {}
    mobCacheCount = 0
end

-- 拉黑/取消拉黑某种怪(不再出现在推荐列表)
function Core.SkipMob(name, on)
    if type(name) ~= "string" or name == "" then return false end
    IL.DB = IL.DB or {}
    IL.DB.mobSkip = IL.DB.mobSkip or {}
    if on == false then
        IL.DB.mobSkip[name] = nil
    else
        IL.DB.mobSkip[name] = true
    end
    Core.ClearMobCache()
    if IL.Efficiency then IL.Efficiency.Refresh(IL.PlayerLevel(), "skip") end
    return true
end

function Core.IsMobSkipped(name)
    return (IL.DB and IL.DB.mobSkip and IL.DB.mobSkip[name]) and true or false
end

function Core.ListSkipped()
    local out = {}
    for nm in pairs((IL.DB and IL.DB.mobSkip) or {}) do out[#out + 1] = nm end
    table.sort(out)
    return out
end

-- 当前生效的怪名:玩家选过就返回选的;
-- 没选过时用"本段可打怪"列表第一个(路线首步优先),列表空才退回段里配的(可能是 "A / B")
local function FindPickedMob(seg, name, mapID, npcID)
    local _, _, lineKey = Core.GetSegKey(seg)
    local gold = lineKey == "GoldHumanoid"
    if mapID and mapID ~= SegMapID(seg) then
        seg = { key = "mob-map:" .. mapID, mapID = mapID, synthetic = true, minL = seg.minL,
            hardcore = seg.hardcore }
    end
    for _, mob in ipairs(Core.GetSegMobs(seg, "map")) do
        if MatchesPick(mob, name, mapID, npcID) and (not gold or mob.kind == "h") then return mob end
    end
end

function Core.GetMobName(seg)
    if not seg then return nil end
    local key, _, lineKey = Core.MobPickKey(seg)
    local pick = key and IL.DB and IL.DB.mobPick and IL.DB.mobPick[key]
    local hardcore = seg.hardcore or Core.IsHardcore()
    local limited = hardcore or Core.RequiredLevelGap() > 0
    if pick and pick ~= "" and (not limited and lineKey ~= "GoldHumanoid" or Core.GetMobPoint(seg, pick)) then
        return pick
    end
    local target = IL.Efficiency and IL.Efficiency.Get(seg)
    if target and not hardcore and (not limited or Core.MobWithinGap(target, IL.PlayerLevel(), Core.RequiredLevelGap())) then return target.name end
    local mobs = Core.GetSegMobs(seg)
    if mobs and mobs[1] and mobs[1].name then return mobs[1].name end
    if not limited then return seg.mob end
end

-- 玩家在路线页点选某种怪;name 为空表示恢复默认
function Core.SetMobPick(seg, name, mapID, npcID)
    local key, _, lineKey = Core.MobPickKey(seg)
    if not key then return false end
    mapID, npcID = tonumber(mapID), tonumber(npcID)
    if name and name ~= "" and (seg.hardcore or Core.RequiredLevelGap() > 0 or lineKey == "GoldHumanoid")
        and not FindPickedMob(seg, name, mapID, npcID) then return false end
    IL.DB = IL.DB or {}
    IL.DB.mobPick = IL.DB.mobPick or {}
    IL.DB.mobPickMap = IL.DB.mobPickMap or {}
    IL.DB.mobPickID = IL.DB.mobPickID or {}
    if not name or name == "" then
        IL.DB.mobPick[key] = nil
        IL.DB.mobPickMap[key] = nil
        IL.DB.mobPickID[key] = nil
    else
        IL.DB.mobPick[key] = name
        IL.DB.mobPickMap[key] = mapID
        IL.DB.mobPickID[key] = npcID
    end
    Core.ClearMobCache()
    if IL.Efficiency then IL.Efficiency.Refresh(IL.PlayerLevel(), "route") end
    -- 选了怪要让"导航"和"M 地图"立刻跟上:
    --   * Nav 把自动导航拨回第 1 步(第 1 步的坐标已经换成这只怪的营地)
    --   * WorldMap 清掉图钉签名,下次刷新重画第 1 个图钉到新坐标
    if IL.Nav and IL.Nav.OnMobPick then pcall(IL.Nav.OnMobPick, seg) end
    -- 大地图:立刻重画并标一个专属金色图钉(只清签名不会重画,看起来像没反应)
    if IL.WorldMap then
        if IL.WorldMap.OnMobPick then pcall(IL.WorldMap.OnMobPick)
        elseif IL.WorldMap.InvalidatePins then pcall(IL.WorldMap.InvalidatePins) end
    end
    return true
end

-- 取指定怪名的营地坐标(给 Nav 用)
function Core.GetMobPoint(seg, name, stepIndex)
    if not seg or not name or name == "" then return nil end
    local key, db = Core.MobPickKey(seg, stepIndex), IL.DB or {}
    local mapID, npcID
    if key and db.mobPick and db.mobPick[key] == name then
        mapID = db.mobPickMap and tonumber(db.mobPickMap[key])
        npcID = db.mobPickID and tonumber(db.mobPickID[key])
    end
    return FindPickedMob(seg, name, mapID, npcID)
end

-- 扁平 x/y 列表，只有代表坐标时回退到一个点。
function Core.GetMobSpawns(mob)
    if not mob then return {} end
    if type(mob.pts) == "table" then
        local points = {}
        for _, p in ipairs(mob.pts) do
            if type(p) == "table" then
                local x, y = tonumber(p[1]), tonumber(p[2])
                if x and x > 0 and x <= 100 and y and y > 0 and y <= 100 then
                    points[#points+1], points[#points+2] = x, y
                end
            end
        end
        return points
    end
    local ZD = IL.ZoneData
    local mapID, npcID = tonumber(mob.mapID), tonumber(mob.npcID)
    if ZD and ZD.GetSpawns and mapID then
        if not npcID then
            for _, row in ipairs((ZD.ALL and ZD.ALL[mapID]) or {}) do
                if row[3] == mob.name or row[3] == mob.clientName then
                    if npcID and npcID ~= row[7] then npcID = nil; break end
                    npcID = row[7]
                end
            end
        end
        local points = npcID and ZD.GetSpawns(mapID, npcID)
        if points and #points >= 2 then return points end
    end
    local x, y = tonumber(mob.x), tonumber(mob.y)
    if not mob.noPos and x and y and x > 0 and y > 0 and x <= 100 and y <= 100 then
        return { x, y }
    end
    return {}
end

-- 某段属于哪条线路（返回线路定义表）
-- ============================================================
-- 默认最优路线(用户点一下就够):
--   1-30 用"本种族起手线"(已按怪级+密度 DP 选过),31-60 用通用主线,
--   拼成一条完整 1-60 链路.玩家不用懂 7 条线路,点一下就是这套.
-- ============================================================
-- v4.10.9: 同一阵营+同一起手线的计划是固定的,缓存起来.
--   面板每次刷新都会问一遍(最快每杀一只怪一次),以前每次都重建 17 段链表再排序.
local planCache = {}
function Core.BuildOptimalPlan(faction, db)
    db = db or IL.DB or {}
    faction = faction or db.faction
    if Core.IsHardcore(db) then
        local key = HardcoreLineKey(faction)
        return Core.GetLineSegs(key), key
    end
    local special = SpecialLine(db, faction)
    if special then
        return Core.GetLineSegs(special), special
    end
    local cacheKey = tostring(faction or "") .. "|" .. tostring(db.startLine or "")
    local hit = planCache[cacheKey]
    if hit then return hit[1], hit[2] end
    local def = db.startLine and Core.GetLineDef(db.startLine)
    if not def or def.hardcore or Core.IsSpecialLine(def.key) or (def.faction ~= "All" and faction and def.faction ~= faction) then
        def = RaceStarter(faction)
    end
    local lineKey = def and def.key or nil
    local plan = {}
    if lineKey == "Shared" then
        local starter = RaceStarter(faction)
        for _, seg in ipairs(Core.GetLineSegs(starter and starter.key)) do
            if seg.minL > 30 then break end
            plan[#plan + 1] = seg
            if seg.maxL >= 30 then break end
        end
        for _, seg in ipairs(Core.GetLineSegs(lineKey)) do plan[#plan + 1] = seg end
        planCache[cacheKey] = { plan, lineKey }
        return plan, lineKey
    end
    if lineKey then
        local segs = Core.GetLineSegs(lineKey) or {}
        for i = 1, #segs do
            -- 以前只收 minL<=30 的段,默认最优链路到 30 就断,5 天路线 36-60 段永远用不上.
            -- 现在:本线自带 day(5 天路线)的段全部收进来,其余仍按 30 级截断.
            if segs[i].minL <= 30 or segs[i].day then plan[#plan + 1] = segs[i] end
        end
    end
    -- Shared 只补"本线没覆盖到的等级",否则 31-60 会和 5 天路线抢同一级
    local covered = {}
    for _, sg in ipairs(plan) do
        for lv = sg.minL, sg.maxL do covered[lv] = true end
    end
    local sh = Core.GetLineSegs("Shared") or {}
    for i = 1, #sh do
        if sh[i].maxL >= 31 then
            local free = false
            for lv = math.max(31, sh[i].minL), sh[i].maxL do
                if not covered[lv] then free = true; break end
            end
            if free then plan[#plan + 1] = sh[i] end
        end
    end
    table.sort(plan, function(a, b)
        if a.minL ~= b.minL then return a.minL < b.minL end
        -- 同起点时 5 天路线优先,避免每次会话在两条线之间随机跳
        return (a.day or 99) < (b.day or 99)
    end)
    planCache[cacheKey] = { plan, lineKey }
    return plan, lineKey
end

-- optimal 模式:只在最优链路里按等级取段
function Core.GetOptimalRoute(level, faction, db)
    db = db or IL.DB
    local plan, planLine = Core.BuildOptimalPlan(faction, db)
    local hardcore = Core.IsHardcore(db)
    -- 段边界允许重叠(例如 18-22 石爪 与 22-24 陶拉祖 都含 22 级):
    -- 以前取"第一个命中的段",重叠时总是拿到前面那段,要把 22 级也按打分选.
    local hit, hi2, hs
    local shared = planLine == "Shared" and level >= 31
    for i = 1, #plan do
        local seg = plan[i]
        if level >= seg.minL and level <= seg.maxL and (not shared or seg.minL >= 31)
            and (not hardcore or Core.HardcoreSegSafe(seg, level, db)) then
            local sc = Core.ScoreSeg(seg, level, planLine)
            if not hs or sc < hs then hit, hi2, hs = seg, i, sc end
        end
    end
    if hit then return hit, hi2, plan end
    if hardcore then return nil, nil, plan end
    local best, bi, gap = nil, 1, 999
    for i = 1, #plan do
        local seg = plan[i]
        local g = math.min(math.abs(level - seg.minL), math.abs(level - seg.maxL))
        if g < gap then best, bi, gap = seg, i, g end
    end
    return best, bi, plan
end

-- 打印 1-60 完整最优路线(聊天框)
function Core.PrintPlan(faction, preview)
    faction = faction or (IL.DB and IL.DB.faction) or "Horde"
    local plan, lineKey = Core.BuildOptimalPlan(faction, preview)
    local def = lineKey and Core.GetLineDef(lineKey) or nil
    if #plan == 0 then
        print("[纯打怪升级] 没有可用的最优路线数据.")
        return
    end
    print(string.format("|cff8fbad1[纯打怪升级]|r %s(%d-%d, 共 %d 段)  起手线: %s",
        Core.RouteModeName(preview), plan[1].minL, plan[#plan].maxL, #plan, (def and def.name) or "通用"))
    for i = 1, #plan do
        local s2 = plan[i]
        local lo, hi = Core.SegMobRange(s2)
        local band = (lo and hi) and ((lo == hi) and tostring(lo) or string.format("%d-%d", lo, hi)) or "?"
        print(string.format("  %2d. %2d-%2d 级  %-8s  怪%s级  %s",
            i, s2.minL, s2.maxL, s2.map or "?", band, s2.mob or "-"))
    end
    -- 库统计:一眼确认"这次用的是最新数据"
    local counts = IL.ZoneData.counts
    local nmap, nmob, scanN = 0, 0, 0
    for _, n in pairs(counts.ALL) do
        nmap, nmob = nmap + 1, nmob + n
    end
    for _, n in pairs(counts.SCAN) do scanN = scanN + n end
    print(string.format("  怪物库: %d 条 / %d 张图   内置刷点记录: %d 条   插件 v%s",
        nmob, nmap, scanN, tostring(IL.Version or "?")))
    if preview then
        print("  这是路线预览，当前路线保持不变。")
    else
        print("  用这条路线: /il optimal    查看当前段: /il route")
    end
end

function Core.GetSegLine(seg)
    local _, _, lineKey = Core.GetSegKey(seg)
    return lineKey and Core.GetLineDef(lineKey) or nil
end

-- 取路线段在对应线路中的索引(兼容旧调用)
function Core.GetRouteIndex(seg, faction)
    local _, idx = Core.GetSegKey(seg)
    return idx or 0
end

-- 解析怪物经验:按当前模式返回 baseXP
-- mode: "learn" | "manual" | "estimate"
function Core.GetBaseXP(mode, manualXP, playerLevel, mobLevel, isElite)
    if mode == "manual" then
        return tonumber(manualXP) or 0, "manual"
    end
    if mode ~= "estimate" then
        local learned, source = Core.GetLearnedXP(playerLevel)
        if learned and learned > 0 then return learned, source or "learn" end
    end
    local xp = Core.EstimateMobXP(playerLevel, mobLevel or playerLevel, isElite)
    if xp <= 0 and mode ~= "estimate" then xp = Core.EstimateMobXP(playerLevel, playerLevel, isElite) end
    return xp, "estimate"
end

-- 把一次 XP 事件转换成"基础经验"样本.
-- dXP: 本次增加的经验;dRest: 双倍额度减少量(击杀消耗的部分)
-- 实机 250 经验消耗 250 额度，其中 125 是奖励。超出增量的读数视为状态跳变。
function Core.XPDeltaToBase(dXP, dRest)
    if dXP <= 0 then return nil end
    if not dRest or dRest <= 0 or dRest > dXP then return dXP end
    return dXP - math.floor(dRest / 2)
end

-- 聊天框彩色输出
local function hex(color, text) return "|c" .. color .. text .. "|r" end

function Core.PrintSummary(state, calc, seg, mobXP, mode)
    if not state then print("|cff8fbad1[纯打怪升级]|r 无法读取角色经验状态") return end
    if state.isMax then print("|cff8fbad1[纯打怪升级]|r 已满级,无需计算") return end
    print("|cff8fbad1[纯打怪升级]|r ==== 升级计算 ====")
    print(string.format("等级 %d | 经验 %d/%d | 还需 %d",
        state.level, state.curXP, state.maxXP, state.need))
    print(string.format("剩余双倍额度: %d (可省 %d 只怪的升级时间)",
        state.rest, calc and calc.doubled or 0))
    local modeName = ({learn="自动学习", history="本级均值", manual="手动输入", estimate="公式估算"})[mode] or mode
    print(string.format("每只怪基础经验: %d(来源: %s)", mobXP or 0, modeName))
    if calc and calc.valid then
        print(hex("cca154", string.format("还需打 %d 只怪升级  ~ %.1f 分钟", calc.kills, calc.minutes)))
        print(string.format("其中双倍 %d 只 / 普通 %d 只,预计获得经验 %d",
            calc.doubled, calc.normal, calc.totalGain))
    else
        print("|cffd15e58[纯打怪升级]|r 无法计算:未取得有效的怪物经验,请先打几只怪或手动设置 /il mob <经验>")
    end
    if seg then
        local lo, hi, _, measured = Core.SegMobRange(seg)
        local band = (lo and hi) and ((lo == hi) and tostring(lo) or string.format("%d-%d", lo, hi)) or "?"
        local line = Core.GetSegLine(seg)
        if line then print("线路: " .. line.name .. (line.main and " [主线]" or "")) end
        print(hex("add6e6", string.format("推荐路线: %d-%d 级 %s | %s", seg.minL, seg.maxL, seg.map, seg.mob)))
        print(string.format("  怪物等级: %s 级 %s   坐标: %s", band,
            measured and "(游戏内实测)" or "(QuestieDB 真实怪级)",
            seg.spots or "-"))
        if seg.alt and seg.alt ~= "无" then print("备选地图: " .. seg.alt) end
        if type(seg.alts) == "table" and #seg.alts > 0 then
            for i, a in ipairs(seg.alts) do
                print(string.format("  备选点%d: %s(%s) 坐标 %.0f,%.0f", i, a.map, a.mob, a.x, a.y))
            end
        end
        print("要点: " .. (seg.note or ""))
    end
end

-- ============================================================
-- 纯打怪向统计:本次登录杀了多少只 / 累计经验 / 每小时经验
-- 只统计"打怪获得的经验",任务/交物等不混进来(靠 XP 增量 + 击杀判定)
-- ============================================================
IL.KillStat = { kills = 0, xp = 0, base = 0, start = nil }

function Core.AddKillStat(rawXP, baseXP, level, fightSeconds)
    if IL.Pace then IL.Pace.Record(rawXP, nil, level or IL.PlayerLevel(), fightSeconds) end
    if IL.Strategy then IL.Strategy.ResetWatch() end
    local st = IL.KillStat
    if not st.start then
        local first = type(fightSeconds) == "number" and fightSeconds or 0
        st.start = (time and time() or 0) - ((first>0 and first<=120) and first or 0)
    end
    st.kills = st.kills + 1
    st.xp = st.xp + (tonumber(rawXP) or 0)
    st.base = st.base + (tonumber(baseXP) or 0)
end

function Core.ResetKillStat()
    if IL.Pace then IL.Pace.Reset() end
    IL.KillStat = { kills = 0, xp = 0, base = 0, start = time and time() or 0 }
end

-- 返回 kills, xp, baseXP, 已过秒数, 每小时经验
function Core.GetKillStat()
    local st = IL.KillStat
    local secs = 0
    if st.start and time then secs = math.max(0, time() - st.start) end
    local perHour = 0
    if secs > 30 then perHour = math.floor(st.xp / secs * 3600) end
    return st.kills, st.xp, st.base, secs, perHour
end

-- 下一段路线(打完当前段该去哪),找不到返回 nil
function Core.NextSeg(seg)
    if not seg then return nil end
    local _, idx, lineKey = Core.GetSegKey(seg)
    if not idx or not lineKey then return nil end
    local segs = Core.GetLineSegs(lineKey)
    return segs[idx + 1], lineKey
end
