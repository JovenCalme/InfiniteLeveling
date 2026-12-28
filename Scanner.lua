-- InfiniteLeveling / Scanner.lua  (v4.12.0 新建)
-- ============================================================
-- 寻怪采集(自动扫描当前地图的怪,输出 ID + 名字 + 等级 + 坐标)
--
-- 为什么要这个:QuestieDB 那份社区库既缺怪也缺刷点(NPC ID 也对不上本服新增的
-- 200000+ 号怪),而暴雪没有给无限服开放全量 creature 接口。唯一可靠的办法是
-- "玩家自己在游戏里跑图,插件把亲眼见到的怪记下来",再交给作者并进 ZoneData。
--
-- 采集来源(按可靠性排序,三路互补,客户端不支持哪路就自动跳过):
--   1) 姓名板 C_NamePlate.GetNamePlates()  —— 一次能拿到身边十几只(默认 40 码内)
--   2) 当前目标 / 鼠标指向 / 焦点
--   3) 0.3 秒定时补扫(有些客户端不发 NAME_PLATE_UNIT_ADDED)
--
-- 坐标怎么来:
--   a) C_Map.GetPlayerMapPosition(mapID, unit) 有些私服对任意 unit 都返回 -> 精确
--   b) UnitPosition(unit) 世界坐标 -> Nav.WorldToZone 换算成地图百分比   -> 精确
--   c) 都不支持时用"玩家坐标 + 距离 < 45 码"兜底                         -> 近似
--   近似点只要求 1.6% 间距,所以不会把一片区域刷成几百个点。
--
-- 存档:写在账号级 ILRDB.scan 里(WTF\Account\<账号>\SavedVariables\InfiniteLeveling.lua),
--       换角色/重装插件都不丢;导出的副本另外落在 ILScanShare,方便整份发给作者。
-- ============================================================

local addonName, IL = ...
local S = {}
IL.Scan = S

-- 灵魂/死亡状态:游戏不会把怪物姓名板下发给客户端,插件拿不到任何怪物数据,
-- 此时采集一定是空的,直接跳过(顺便给界面一个"暂停中"的信号)。
local function IsGhost()
    if type(UnitIsDeadOrGhost) ~= "function" then return false end
    local ok, dead = pcall(UnitIsDeadOrGhost, "player")
    return ok and dead == true
end
S.IsGhost = IsGhost

local MAX_PTS       = 24     -- 每种怪每张图最多存多少个刷点
local MIN_DIST      = 0.6    -- 精确点之间的最小间距(地图百分比)
local MIN_DIST_NEAR = 1.6    -- 近似点(拿玩家位置代替)的最小间距
local EVICT_DIST    = 2.5    -- 点满之后,新点至少离老点这么远才值得腾位置
local TICK          = 0.3    -- 定时补扫间隔(秒);0.5 -> 0.3,走近后记上更快
local MAX_MOBS      = 400    -- 单张图最多收录多少种怪(防存档膨胀)
local MAX_UNITS     = 30     -- 一次扫描最多处理多少个单位
local NEAR_RANGE    = 45     -- 码:超过这个距离就不拿玩家位置冒充怪位置
local DB_VER        = 1

local ticker, tickErrN = nil, 0
local mapNameCache = {}
S.dirty = false
S.rev = 0            -- 数据变更计数(每次采集/清空 +1),给 MapSummary 之类做缓存失效
S.lastAdd = nil      -- 最近一次采集:{ id, name, lv, mapID }

-- ============================================================
-- 存档
-- ============================================================
local function ScanDB()
    if type(ILRDB) ~= "table" then ILRDB = {} end
    local db = ILRDB.scan
    if type(db) ~= "table" then
        db = { ver = DB_VER, maps = {} }
        ILRDB.scan = db
    end
    if type(db.maps) ~= "table" then db.maps = {} end
    if db.ver ~= DB_VER then db.ver = DB_VER end
    return db
end

-- 仅用于展示。参考库不写入采集记录，也不随实测数据导出。
function S.HealthText(m, mapID)
    local id = tonumber(m.npcID or m.id)
    local entry = ScanDB().maps[tonumber(m.mapID or mapID)]
    local rec = entry and entry.mobs and entry.mobs[id]
    local hp = tonumber(rec and rec.hp) or 0
    if hp <= 0 then hp = tonumber(m.hp) or 0 end
    if hp > 0 then return tostring(hp) end
    local ref = IL.ZoneData and IL.ZoneData.health and IL.ZoneData.health[id]
    return ref and ("≈" .. ref) or "—"
end

local function MapEntry(mapID, mapName)
    if not mapID then return nil end
    local db = ScanDB()
    local e = db.maps[mapID]
    if type(e) ~= "table" then
        e = { name = mapName, mobs = {}, t = 0 }
        db.maps[mapID] = e
    end
    if mapName and mapName ~= "" and (not e.name or e.name == "") then e.name = mapName end
    if type(e.mobs) ~= "table" then e.mobs = {} end
    return e
end

local function Now()
    local ok, t = pcall(function() return time() end)
    if ok and type(t) == "number" then return t end
    return 0
end

-- 清掉采集数据(带二次确认由调用方负责)
function S.ClearMap(mapID)
    local db = ScanDB()
    if mapID then db.maps[mapID] = nil else db.maps = {} end
    S.dirty = true
    S.rev = (S.rev or 0) + 1
end

function S.ClearAll()
    local db = ScanDB()
    db.maps = {}
    S.dirty = true
end

-- ============================================================
-- 基础信息
-- ============================================================
function S.On()
    return not (IL.DB and IL.DB.scanOn == false)
end

function S.Toggle()
    IL.DB = IL.DB or {}
    local want = not S.On()
    IL.DB.scanOn = want
    if not want then S.lastAdd = nil end
    return want
end

-- 当前 uiMapID + 地图名(城市/副本也照收,方便副本里也补数据)
local mapCacheAt, mapCacheID, mapCacheName = nil, nil, nil
function S.CurrentMap()
    -- 1 秒缓存:同一 tick 里几十个姓名板都问一遍太浪费;换图最多迟 1 秒才认,可接受
    if type(GetTime) == "function" and mapCacheID then
        local t = GetTime()
        if t and t - (mapCacheAt or 0) < 1.0 then return mapCacheID, mapCacheName end
    end
    local mapID
    if C_Map and type(C_Map.GetBestMapForUnit) == "function" then
        local ok, id = pcall(C_Map.GetBestMapForUnit, "player")
        if ok then mapID = IL.Num(id) end
    end
    if not mapID and IL.Nav and IL.Nav.GetPlayerPos then
        local ok, id = pcall(IL.Nav.GetPlayerPos)
        if ok then mapID = IL.Num(id) end
    end
    if not mapID then return nil end
    local name = mapNameCache[mapID]
    if not name then
        if C_Map and type(C_Map.GetMapInfo) == "function" then
            local ok, info = pcall(C_Map.GetMapInfo, mapID)
            if ok and type(info) == "table" and type(info.name) == "string" then name = info.name end
        end
        if not name and type(GetMapInfo) == "function" then
            local ok, n = pcall(GetMapInfo)
            if ok and type(n) == "string" then name = n end
        end
        name = name or ("地图" .. tostring(mapID))
        mapNameCache[mapID] = name
    end
    if type(GetTime) == "function" then
        mapCacheAt, mapCacheID, mapCacheName = GetTime(), mapID, name
    end
    return mapID, name
end

-- ============================================================
-- 坐标换算
-- ============================================================
local function Dist2(x1, y1, x2, y2)
    local dx, dy = (x1 or 0) - (x2 or 0), (y1 or 0) - (y2 or 0)
    return dx * dx + dy * dy
end

-- 单位的地图百分比坐标;第三返回值 precise=true 表示是真实单位坐标
local function UnitPos(unit, mapID)
    -- a) 客户端直接给该单位的地图坐标(部分私服对任意 unit 都支持)
    if C_Map and type(C_Map.GetPlayerMapPosition) == "function" then
        local ok, pos = pcall(C_Map.GetPlayerMapPosition, mapID, unit)
        if ok and pos then
            local x, y
            if type(pos.GetXY) == "function" then
                local ok2, a, b = pcall(pos.GetXY, pos)
                if ok2 then x, y = a, b end
            end
            if x == nil then x, y = pos.x, pos.y end
            local nx, ny = IL.Num(x), IL.Num(y)
            if nx and ny and nx > 0.0005 and ny > 0.0005 then
                return nx * 100, ny * 100, true
            end
        end
    end
    -- b) 世界坐标 -> 地图百分比(UnitPosition 第一个返回值是 y,别弄反)
    if type(UnitPosition) == "function" and IL.Nav and IL.Nav.WorldToZone then
        local ok, wy, wx = pcall(UnitPosition, unit)
        if ok then
            wy, wx = IL.Num(wy), IL.Num(wx)
            if wx and wy and not (wx == 0 and wy == 0) then
                local mx, my = IL.Nav.WorldToZone(mapID, wx, wy)
                mx, my = IL.Num(mx), IL.Num(my)
                if mx and my and mx > 0 and my > 0 then return mx, my, true end
            end
        end
    end
    return nil
end

local function PlayerPos(mapID)
    local x, y = UnitPos("player", mapID)
    return x, y
end

-- ============================================================
-- 点位去重 / 上限
-- ============================================================
-- 删掉"最挤"的那个点(到最近邻距离最小),给新区域腾位置
local function EvictCrowded(pts)
    if #pts < 3 then return end
    local worstI, worstD = nil, nil
    for i = 1, #pts do
        local best
        for j = 1, #pts do
            if i ~= j then
                local d = Dist2(pts[i][1], pts[i][2], pts[j][1], pts[j][2])
                if not best or d < best then best = d end
            end
        end
        if best and (not worstD or best < worstD) then worstD, worstI = best, i end
    end
    if worstI then table.remove(pts, worstI) end
end

local function AddPoint(rec, x, y, precise)
    x, y = tonumber(x), tonumber(y)
    if not x or not y or x <= 0 or y <= 0 then return false end
    local pts = rec.pts
    if type(pts) ~= "table" then pts = {}; rec.pts = pts end
    local minD = precise and MIN_DIST or MIN_DIST_NEAR
    local minD2 = minD * minD
    local nearest
    for i = 1, #pts do
        local d = Dist2(pts[i][1], pts[i][2], x, y)
        if d < minD2 then return false end
        if not nearest or d < nearest then nearest = d end
    end
    if #pts >= MAX_PTS then
        -- 满了:只有新点明显在"新区域"才腾位置,否则丢弃(避免同一营地把点刷满)
        if not nearest or nearest < EVICT_DIST * EVICT_DIST then return false end
        EvictCrowded(pts)
    end
    pts[#pts + 1] = { math.floor(x * 10 + 0.5) / 10, math.floor(y * 10 + 0.5) / 10 }
    return true
end

-- ============================================================
-- 记录一只怪
-- ============================================================
local function CountMobs(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

function S.Record(mapID, mapName, id, name, lv, x, y, precise, src, meta)
    id = tonumber(id)
    if not mapID or not id or id <= 0 then return false end
    local entry = MapEntry(mapID, mapName)
    if not entry then return false end
    local mobs = entry.mobs
    local rec = mobs[id]
    local isNew = (type(rec) ~= "table")
    if isNew then
        if CountMobs(mobs) >= MAX_MOBS then return false end
        rec = { name = name, lo = lv or 0, hi = lv or 0, pts = {}, t = 0, src = src }
        mobs[id] = rec
    end
    if type(rec.pts) ~= "table" then rec.pts = {} end
    if name and name ~= "" then rec.name = name end
    -- 类型/分类:采集时补;已有的不覆盖(第一次看到的往往是完整单位)
    local oldHP = rec.hp
    if meta then
        -- 类型/分类/血量:采集时补;已有值不覆盖(第一次看到的单位信息最完整)
        if meta.ctype and meta.ctype ~= "" and (not rec.ct or rec.ct == "") then rec.ct = meta.ctype end
        if meta.cls and meta.cls ~= "" and (not rec.cl or rec.cl == "") then rec.cl = meta.cls end
        if meta.cnum ~= nil and rec.cn == nil then rec.cn = meta.cnum end
        if meta.hp and meta.hp > 0 and (not rec.hp or meta.hp > rec.hp) then rec.hp = meta.hp end
    end
    if lv and lv > 0 then
        if not rec.lo or rec.lo <= 0 or lv < rec.lo then rec.lo = lv end
        if not rec.hi or lv > rec.hi then rec.hi = lv end
    end
    local added = false
    if x and y then added = AddPoint(rec, x, y, precise) end
    local now = Now()
    rec.t = now
    entry.t = now
    entry.name = entry.name or mapName
    -- 只有"新怪/新点/新血量"才让界面重排:同一只怪反复出现不必每 0.5 秒刷一次
    if isNew or added or oldHP ~= rec.hp then
        S.dirty = true
        S.rev = (S.rev or 0) + 1
    end
    S.lastAdd = { id = id, name = name, lv = lv, mapID = mapID, precise = precise and true or false,
                  added = added }
    return true
end

-- ============================================================
-- 扫一个单位
-- ============================================================
-- 单位节流表(见 ScanUnit 内注释)
local guidSeenAt, guidSeenN = {}, 0
local GUID_TTL = 2.5

local function ScanUnit(unit, src)
    if IL.instancePaused or not S.On() then return false end
    if type(unit) ~= "string" or unit == "" then return false end
    if type(UnitExists) ~= "function" then return false end

    local okE, exists = pcall(UnitExists, unit)
    if not okE or exists ~= true then return false end

    -- 尸体不采:坐标是死亡位置,不是刷点
    if type(UnitIsDead) == "function" then
        local okD, dead = pcall(UnitIsDead, unit)
        if okD and dead == true then return false end
    end

    -- 友方 NPC(任务给予者/守卫/商人)不进库:只收敌对和可攻击的中立黄名
    if type(UnitIsFriend) == "function" then
        local okF, isFriend = pcall(UnitIsFriend, "player", unit)
        if okF and isFriend == true then return false end
    end

    local id = IL.NpcIdOf and IL.NpcIdOf(unit) or nil
    if not id or id <= 0 then return false end

    -- 同一个单位 2.5 秒内只扫一次:站在怪堆里时 tick 每 0.5 秒会把同一批姓名板
    -- 反复问 UnitCreatureType/UnitHealthMax/UnitPosition,白烧 CPU.
    -- 按 GUID 而不是按 NPC ID 节流:同种怪的不同个体仍然各记各的点(不会丢覆盖).
    if type(UnitGUID) == "function" and type(GetTime) == "function" then
        local okG, guid = pcall(UnitGUID, unit)
        local now = GetTime()
        if okG and type(guid) == "string" and guid ~= "" and now and now > 0 then
            local last = guidSeenAt[guid]
            if last and (now - last) < GUID_TTL then return false end
            if not last then
                guidSeenN = guidSeenN + 1
                if guidSeenN > 400 then       -- 简单防膨胀:满了整表清掉重算
                    guidSeenAt, guidSeenN = {}, 0
                end
            end
            guidSeenAt[guid] = now
        end
    end

    local mapID, mapName = S.CurrentMap()
    if not mapID then return false end

    local name = IL.NpcNameCached and IL.NpcNameCached(id) or nil
    if not name then
        local okN, n = pcall(UnitName, unit)
        if okN and type(n) == "string" and n ~= "" then name = n end
    end

    local lv
    if type(UnitLevel) == "function" then
        local okL, v = pcall(UnitLevel, unit)
        if okL then lv = IL.Num(v) end
    end

    -- 图腾单位不是打怪目标(作者在灰谷采到过"灼热图腾 II""大地之力图腾 II").
    --   注意别误杀"污林图腾师/黑喉图腾师"这类巨魔萨满:
    --   只有"图腾"结尾、或"图腾 + 空格/罗马数字"才算图腾单位.
    if name and (string.find(name, "图腾%s*[IVX]*%s*$")
        or string.find(name, "结界", 1, true)
        or string.find(name, "传送门", 1, true)) then
        return false
    end

    local ctype, cls, cnum
    if IL.MobMeta then
        local okm, a, b, c = pcall(IL.MobMeta, unit, id)
        if okm then ctype, cls, cnum = a, b, c end
    end

    -- 最大血量:路线优化用来估算"打一只要多久"(精英/首领一眼就看出血厚)
    local hp
    if type(UnitHealthMax) == "function" then
        local okH, v = pcall(UnitHealthMax, unit)
        if okH then
            hp = IL.Num(v)
            if hp and hp <= 0 then hp = nil end
        end
    end

    local x, y, precise = UnitPos(unit, mapID)
    if not x then
        -- 看得到但拿不到坐标:距离够近就用玩家位置顶一下(刷怪区域采集足够了)
        local d2
        if type(UnitDistanceSquared) == "function" then
            local okR, v = pcall(UnitDistanceSquared, unit)
            if okR then d2 = IL.Num(v) end
        end
        -- 客户端不给距离时也允许兜底(至少把 ID/名字/等级收进来,点后面再补)
        if not d2 or d2 <= NEAR_RANGE * NEAR_RANGE then
            x, y = PlayerPos(mapID)
            precise = false
        end
    end

    return S.Record(mapID, mapName, id, name, lv, x, y, precise, src,
        { ctype = ctype, cls = cls, cnum = cnum, hp = hp })
end

-- 从姓名板对象里取 unit token(字段名各客户端不一样,三路都试)
local function PlateUnit(plate)
    if type(plate) ~= "table" then return nil end
    local cand = { plate.namePlateUnitToken, plate.unit, plate.displayedUnit, plate.unitToken }
    for i = 1, #cand do
        local u = cand[i]
        if type(u) == "string" and u ~= "" then return u end
    end
    return nil
end

-- ============================================================
-- 定时补扫 / 事件入口
-- ============================================================
function S.Tick()
    if IL.instancePaused or not S.On() then return end
    -- 灵魂状态直接跳过:游戏不下发怪物姓名板,采也是空的
    if IsGhost() then return end
    local n = 0

    if C_NamePlate and type(C_NamePlate.GetNamePlates) == "function" then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)
        if ok and type(plates) == "table" then
            for i = 1, #plates do
                if n >= MAX_UNITS then break end
                local unit = PlateUnit(plates[i])
                if unit then
                    pcall(ScanUnit, unit, "plate")
                    n = n + 1
                end
            end
        end
    end

    local extra = { "target", "mouseover", "focus" }
    for i = 1, #extra do
        if n >= MAX_UNITS then break end
        pcall(ScanUnit, extra[i], extra[i])
        n = n + 1
    end

    if S.dirty then
        S.dirty = false
        if IL.UI and IL.UI.IsShown and IL.UI.IsShown() then
            if IL.UI.GetTab and IL.UI.GetTab() == 8 and IL.UI.RefreshScanPage then
                pcall(IL.UI.RefreshScanPage)
            elseif IL.UI.GetTab and IL.UI.GetTab() == 2 and IL.UI.RefreshMobPick then
                pcall(IL.UI.RefreshMobPick)
            end
        end
    end
end

function S.OnNamePlate(unit)
    pcall(ScanUnit, unit, "plate")
end

function S.OnTargetChanged()
    pcall(ScanUnit, "target", "target")
end

function S.OnZoneChanged()
    pcall(S.CurrentMap)          -- 换图后先缓存新地图名
    if IL.UI and IL.UI.IsShown and IL.UI.IsShown() then
        if IL.UI.GetTab and IL.UI.GetTab() == 8 and IL.UI.RefreshScanPage then
            pcall(IL.UI.RefreshScanPage)
        end
    end
end

function S.Init()
    if not ticker and C_Timer and C_Timer.NewTicker then
        local ok, t = pcall(C_Timer.NewTicker, TICK, function()
            local okr, err = pcall(S.Tick)
            if not okr and tickErrN < 3 then
                tickErrN = tickErrN + 1
                print("|cffd15e58[纯打怪升级]|r 寻怪失败，将重试：" .. tostring(err))
            end
        end)
        if ok then ticker = t end
    end
end

-- ============================================================
-- 和本地库(ZD.ALL)对账:哪些怪是库里没有的 / 名字不一致 / 等级超出
-- ============================================================

-- 本图采集列表(按点位数降序)
function S.List(mapID)
    local out = {}
    local db = ScanDB()
    local entry = db.maps[mapID]
    if type(entry) ~= "table" or type(entry.mobs) ~= "table" then return out end
    for id, rec in pairs(entry.mobs) do
        if type(rec) == "table" then
            local row, mid = IL.Data.NPC(id, mapID)
            local lib = row and {name = row[3], lo = row[1], hi = row[2], mapID = mid}
            local clientName = IL.NpcNameCached and IL.NpcNameCached(id) or nil
            local nm = clientName or rec.name or ("ID" .. tostring(id))
            local lo, hi = tonumber(rec.lo) or 0, tonumber(rec.hi) or 0
            local pts = type(rec.pts) == "table" and rec.pts or {}
            -- 可剥皮:经典规则只有野兽/龙类;类型没采到就留 nil(显示 "?")
            local kindCode = rec.ct and IL.MobKindOf and IL.MobKindOf(rec.ct) or nil
            -- 注意:不能写 kindCode and (kindCode=="b" or kindCode=="d") or nil
            -- 那样 false 会被 or 吃掉,非野兽/龙类全变 nil,界面永远显示 "?"
            local skin
            if kindCode then skin = (kindCode == "b" or kindCode == "d") end
            out[#out + 1] = {
                id = id,
                name = nm,
                dbname = rec.name,
                clientName = clientName,
                lo = lo, hi = hi,
                n = #pts,
                pts = pts,
                ctype = rec.ct, cls = rec.cl, clsCode = rec.cn, hp = rec.hp,
                kindCode = kindCode, skin = skin,
                isNew = not lib,
                nameDiff = (lib and lib.name and rec.name and lib.name ~= rec.name) and true or false,
                lvOut = (lib and lo > 0 and (lo < lib.lo or hi > lib.hi)) and true or false,
                lib = lib,
            }
        end
    end
    table.sort(out, function(a, b)
        local an, bn = a.n or 0, b.n or 0
        if an ~= bn then return an > bn end
        local al, bl = a.lo or 0, b.lo or 0
        if al ~= bl then return al < bl end
        return tostring(a.name) < tostring(b.name)
    end)
    return out
end

-- 本图统计:怪种 / 点位 / 库里新增 / 名字不一致 / 等级超出
function S.Stats(mapID, list)
    list = list or S.List(mapID)
    local pts, newN, nameDiffN, lvOutN, noPos = 0, 0, 0, 0, 0
    for i = 1, #list do
        local m = list[i]
        pts = pts + (m.n or 0)
        if m.isNew then newN = newN + 1 end
        if m.nameDiff then nameDiffN = nameDiffN + 1 end
        if m.lvOut then lvOutN = lvOutN + 1 end
        if (m.n or 0) == 0 then noPos = noPos + 1 end
    end
    return #list, pts, newN, nameDiffN, lvOutN, noPos
end

-- 各图汇总(作者看采集进度用):每图 种数/点数/可剥皮种数/等级区间
function S.MapSummary()
    -- 界面 0.3 秒刷一次,而这张表要把全库 2400+ 项走一遍:按 rev 缓存,没变更直接返回上次结果
    local rev = S.rev or 0
    if S._sumCache and S._sumRev == rev then return S._sumCache end
    local db = ScanDB()
    local out = {}
    for mapID, e in pairs(db.maps) do
        if type(e) == "table" and type(e.mobs) == "table" then
            local n, pts, skin = 0, 0, 0
            local lo, hi = nil, nil
            for _, rec in pairs(e.mobs) do
                if type(rec) == "table" then
                    n = n + 1
                    if type(rec.pts) == "table" then pts = pts + #rec.pts end
                    local k = rec.ct and IL.MobKindOf and IL.MobKindOf(rec.ct) or nil
                    if k == "b" or k == "d" then skin = skin + 1 end
                    local a, b = tonumber(rec.lo), tonumber(rec.hi)
                    if a and a > 0 and (not lo or a < lo) then lo = a end
                    if b and b > 0 and (not hi or b > hi) then hi = b end
                end
            end
            if n > 0 then
                out[#out + 1] = { mapID = mapID, name = e.name or tostring(mapID),
                                  mobs = n, pts = pts, skin = skin,
                                  lo = lo or 0, hi = hi or 0 }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.mobs ~= b.mobs then return a.mobs > b.mobs end
        return tostring(a.name) < tostring(b.name)
    end)
    S._sumCache, S._sumRev = out, rev
    return out
end

-- 全部地图汇总
function S.Total()
    local db = ScanDB()
    local maps, mobs, pts = 0, 0, 0
    for _, e in pairs(db.maps) do
        if type(e) == "table" and type(e.mobs) == "table" then
            maps = maps + 1
            for _, rec in pairs(e.mobs) do
                mobs = mobs + 1
                if type(rec) == "table" and type(rec.pts) == "table" then
                    pts = pts + #rec.pts
                end
            end
        end
    end
    return maps, mobs, pts
end

-- ============================================================
-- 导出
-- ============================================================
local function Esc(s)
    s = tostring(s or "")
    s = string.gsub(s, "\\", "\\\\")
    s = string.gsub(s, '"', '\\"')
    s = string.gsub(s, "\n", " ")
    s = string.gsub(s, "\r", " ")
    return s
end

local function Stamp()
    local ok, t = pcall(date, "*t")
    if ok and type(t) == "table" then
        return string.format("%04d-%02d-%02d %02d:%02d",
            t.year or 0, t.month or 0, t.day or 0, t.hour or 0, t.min or 0)
    end
    return os.date and tostring(os.date("%Y-%m-%d %H:%M")) or "?"
end

-- 结构化导出(数组,作者写脚本好读):maps = { {mapID, name, {{id,name,lo,hi,x,y,...},...}} }
function S.ExportData()
    local db = ScanDB()
    local maps = {}
    for mapID, e in pairs(db.maps) do
        if type(e) == "table" and type(e.mobs) == "table" then
            local list = {}
            for id, rec in pairs(e.mobs) do
                if type(rec) == "table" then
                    local row = { id = id, name = rec.name or "", lo = rec.lo or 0, hi = rec.hi or 0,
                                  ctype = rec.ct or "", cls = rec.cl or "",
                                  clsCode = rec.cn, hp = rec.hp or 0, pts = {} }
                    if type(rec.pts) == "table" then
                        for i = 1, #rec.pts do row.pts[i] = { rec.pts[i][1], rec.pts[i][2] } end
                    end
                    list[#list + 1] = row
                end
            end
            table.sort(list, function(a, b) return (a.id or 0) < (b.id or 0) end)
            maps[#maps + 1] = { mapID = mapID, name = e.name or tostring(mapID), mobs = list }
        end
    end
    table.sort(maps, function(a, b) return tostring(a.name) < tostring(b.name) end)
    return { ver = 2, at = Now(), addon = IL.Version or "?", maps = maps }
end

-- 人可读的 Lua 文本(直接发给作者,不用找文件也能看)
function S.ExportText()
    local data = S.ExportData()
    local L = {}
    L[#L + 1] = "-- InfiniteLeveling 怪物采集导出 (插件 v" .. tostring(IL.Version or "?") .. ")"
    L[#L + 1] = "-- 生成时间: " .. Stamp() .. "   坐标为地图百分比 0-100;类型/分类来自客户端 UnitCreatureType/UnitClassification"
    L[#L + 1] = "-- 一行一只: { NPCID, 名字, 最低级, 最高级, 类型, 分类, 最大血量, x1,y1, x2,y2, ... }"
    L[#L + 1] = "IL_SCAN_EXPORT = {"
    L[#L + 1] = "  ver = 2,"
    L[#L + 1] = '  at = "' .. Esc(Stamp()) .. '",'
    L[#L + 1] = "  maps = {"
    for i = 1, #data.maps do
        local m = data.maps[i]
        L[#L + 1] = string.format('    ["%s"] = { %d, {', Esc(m.name), tonumber(m.mapID) or 0)
        for j = 1, #m.mobs do
            local r = m.mobs[j]
            local one = { tostring(r.id), '"' .. Esc(r.name) .. '"',
                          tostring(r.lo or 0), tostring(r.hi or 0),
                          '"' .. Esc(r.ctype or "") .. '"', '"' .. Esc(r.cls or "") .. '"',
                          tostring(r.hp or 0) }
            for k = 1, #(r.pts or {}) do
                local p = r.pts[k]
                one[#one + 1] = string.format("%.1f", tonumber(p[1]) or 0)
                one[#one + 1] = string.format("%.1f", tonumber(p[2]) or 0)
            end
            L[#L + 1] = "      {" .. table.concat(one, ", ") .. "},"
        end
        L[#L + 1] = "    } },"
    end
    L[#L + 1] = "  },"
    L[#L + 1] = "}"
    return table.concat(L, "\n")
end

-- 落进 ILScanShare(TOC 已声明 SavedVariables),/reload 后就在存档文件里
function S.PushExport()
    local txt = S.ExportText()
    local data = S.ExportData()
    -- 只存结构化数据:文本每次现生成,存档里不重复存一份(否则体积翻倍)
    _G.ILScanShare = {
        ver = DB_VER,
        at = Now(),
        addon = IL.Version or "?",
        data = data,
    }
    S.lastShare = { at = Now(), bytes = #txt, maps = #data.maps }
    return #txt, #data.maps
end

-- 存档文件位置(游戏内读不到账号名,给了模板;能问到就填上)
function S.SavePath()
    local account = "你的账号"
    if type(GetCVar) == "function" then
        local ok, v = pcall(GetCVar, "accountName")
        if ok and type(v) == "string" and v ~= "" then account = v end
    end
    if type(_G.GetAccountName) == "function" then
        local ok, v = pcall(_G.GetAccountName)
        if ok and type(v) == "string" and v ~= "" then account = v end
    end
    return "_forever_\\WTF\\Account\\" .. account .. "\\SavedVariables\\InfiniteLeveling.lua"
end

function S.PathHint()
    return "游戏目录下 " .. S.SavePath() .. "  (整个文件发给作者即可,里面有 IL_SCAN_EXPORT)"
end

-- ============================================================
-- 分享窗口(和记录页那套一样:全选 Ctrl+C)
-- ============================================================
local shareFrame, shareBox, pathBox

-- 颜色:直接用全插件共用的暗黑主题,不再拷贝一份旧色值
local CL = IL.Theme

local function MakeBox(parent, w)
    local sf = IL.ScrollFrame(parent, nil)
    local eb = IL.EditBox(sf, true)
    eb:SetWidth(w)
    eb:HookScript("OnEditFocusGained", function(self)
        if self.HighlightText then self:HighlightText() end
    end)
    if sf.SetScrollChild then sf:SetScrollChild(eb) end
    return sf, eb
end

local function EnsureShare()
    if shareFrame then return end
    shareFrame = CreateFrame("Frame", "IL_ScanShareFrame", UIParent)
    shareFrame:SetSize(640, 520)
    shareFrame:SetPoint("CENTER", 0, 0)
    pcall(function() shareFrame:SetFrameStrata("DIALOG") end)
    shareFrame:EnableMouse(true)
    shareFrame:SetMovable(true)
    IL.BindWindowPosition(shareFrame, "scanSharePos")

    local bg = shareFrame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(shareFrame)
    bg:SetColorTexture(CL.bg[1], CL.bg[2], CL.bg[3], CL.bg[4])
    local edge = shareFrame:CreateTexture(nil, "BORDER")
    edge:SetAllPoints(shareFrame)
    IL.ThemeSurface(edge, "header")
    local bar = shareFrame:CreateTexture(nil, "ARTWORK")
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", -1, -1)
    bar:SetHeight(3)
    IL.ThemeSurface(bar, "progress")

    local title = IL.Text(shareFrame, 15)
    title:SetPoint("TOPLEFT", 16, -14)
    IL.ThemeText(title)
    title:SetText("导出采集数据")

    -- 醒目联系方式:玩家在这里就能看到该发给谁
    local contact = IL.Text(shareFrame, 12)
    contact:SetPoint("TOPLEFT", 16, -36)
    IL.ThemeText(contact)
    contact:SetText("作者：网易 DD 15771534（岛民大叔）")

    local close = IL.CloseButton(shareFrame)
    close:SetPoint("TOPRIGHT", -4, -4)
    close:SetScript("OnClick", function() shareFrame:Hide() end)

    local psf, peb = MakeBox(shareFrame, 590)
    psf:SetPoint("TOPLEFT", 16, -58)
    psf:SetSize(590, 26)
    pathBox = peb
    pathBox:SetText(S.SavePath())

    local copyPath = IL.ActionButton(shareFrame, "")
    IL.SetButtonFont(copyPath, 12, IL.Theme.title)
    copyPath:SetSize(110, 22)
    copyPath:SetPoint("TOPLEFT", 16, -90)
    copyPath:SetText("全选路径")
    copyPath:SetScript("OnClick", function()
        pathBox:SetFocus()
        if pathBox.HighlightText then pathBox:HighlightText() end
    end)
    local openTip = IL.Text(shareFrame, 11)
    openTip:SetPoint("TOPLEFT", 134, -94)
    openTip:SetWidth(470)
    IL.ThemeText(openTip)
    openTip:SetText("选择路径或文本后，按 Ctrl+C 复制")

    local sf, eb = MakeBox(shareFrame, 590)
    sf:SetPoint("TOPLEFT", 16, -122)
    sf:SetPoint("BOTTOMRIGHT", -24, 54)
    shareBox = eb

    local copyAll = IL.ActionButton(shareFrame, "")
    IL.SetButtonFont(copyAll, 12, IL.Theme.title)
    copyAll:SetSize(110, 24)
    copyAll:SetPoint("BOTTOMLEFT", 16, 18)
    copyAll:SetText("全选文本")
    copyAll:SetScript("OnClick", function()
        shareBox:SetFocus()
        if shareBox.HighlightText then shareBox:HighlightText() end
    end)

    local regen = IL.ActionButton(shareFrame, "")
    IL.SetButtonFont(regen, 12, IL.Theme.title)
    regen:SetSize(130, 24)
    regen:SetPoint("BOTTOMLEFT", 132, 18)
    regen:SetText("重新生成")
    regen:SetScript("OnClick", function()
        local n, maps = S.PushExport()
        shareBox:SetText(S.ExportText())
        print(string.format("[纯打怪升级] 已生成 %d 张地图 · %d 字节 · /reload 保存到文件",
            maps, n))
    end)

    shareFrame:Hide()
end

-- showFresh=true 时重新生成;false 只显示现有数据
local BIG_TEXT = 90000   -- 超过这个就别往 EditBox 里塞了,会卡

local function FillShareBox(txt)
    if #txt > BIG_TEXT then
        shareBox:SetText(string.format(
            "(采集文本有 %d 字节,太大不在窗口里显示,免得卡住)\n\n" ..
            "请直接把这个文件发给作者:\n%s\n\n" ..
            "或者用 /il scanexport 后只复制你最近跑的那几张地图。", #txt, S.SavePath()))
    else
        shareBox:SetText(txt)
    end
end

function S.PauseForInstance()
    S.dirty = false
    if shareFrame then shareFrame:Hide() end
end

function S.ShowShare(showFresh)
    if IL.instancePaused then return end
    EnsureShare()
    if showFresh ~= false or (shareBox:GetText() or "") == "" then
        FillShareBox(S.ExportText())
    end
    shareFrame:Show()
    IL.FadeIn(shareFrame)
    -- 自动全选:玩家开框直接按 Ctrl+C 就行,不用再手动划
    if shareBox then
        if shareBox.SetFocus then pcall(function() shareBox:SetFocus() end) end
        if shareBox.HighlightText then pcall(function() shareBox:HighlightText() end) end
    end
end

-- ============================================================
-- 命令行辅助
-- ============================================================
function S.Print(mapID)
    if not mapID then mapID = S.CurrentMap() end
    if not mapID then print("[纯打怪升级] 无法读取当前地图"); return end
    local db = ScanDB()
    local entry = db.maps[mapID]
    local mapName = (entry and entry.name) or select(2, S.CurrentMap()) or tostring(mapID)
    local n, pts, newN, nameDiff, lvOut, noPos = S.Stats(mapID)
    print(string.format("|cff8fbad1[纯打怪升级]|r 寻怪采集 · %s (mapID %d)", tostring(mapName), mapID))
    print(string.format("  已收录 %d 种怪 / %d 个点 | 库里没有 %d 种 | 名字不一致 %d | 等级超出 %d | 无坐标 %d",
        n, pts, newN, nameDiff, lvOut, noPos))
    if n == 0 then
        print("  暂无采集。开启寻怪并靠近怪物")
        return
    end
    local list = S.List(mapID)
    for i = 1, math.min(#list, 30) do
        local m = list[i]
        local tag = m.isNew and "|cffd15e58新增|r" or (m.nameDiff and "|cffcca154改名|r" or "")
        local lvTxt = IL.MobLevelText(m.lo, m.hi)
        local kindTxt = (m.ctype and m.ctype ~= "") and (m.ctype .. (m.cls and ("/" .. m.cls) or "")) or "-"
        local skinTxt = (m.skin == true and "可剥") or (m.skin == false and "不可") or "?"
        print(string.format("  %-16s id=%-7d %-8s %-12s %s 点%d  %s",
            IL.MobDisplayName(m.name), m.id, lvTxt, kindTxt, skinTxt, m.n, tag))
    end
    if #list > 30 then print(string.format("  共 %d 种 · 完整列表见寻怪页", #list)) end
end
