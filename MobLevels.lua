-- InfiniteLeveling / MobLevels.lua
-- 游戏内"真实怪物等级"学习器.
-- 为什么需要它:本服没有公开的怪物等级数据库(wiki 的 Cargo NPC 表连 level 字段都没有),
-- 但客户端自己知道:你把鼠标放到怪身上,选中它,或它出现在姓名板上时,UnitLevel() 就是真实等级.
-- 插件把这些真实等级记下来(按"怪名"和"当前路线营地"两个维度),
-- 之后路线推荐,最优路线排序,HUD 提示都以"实测怪级"为准,静态表只作兜底.
--
-- 存档:ILDB.mobLv[怪名] = {lo, hi, n}
--       ILDB.campLv[路线段键] = {lo, hi, n}  (例如 HordeDurotar:5)

local addonName, IL = ...

IL.MobLevels = {}
local ML = IL.MobLevels

local ticker
local lastMapID, lastMapName = nil, nil
local campSeen, campSeenN = {}, 0

local function DB()
    IL.DB = IL.DB or {}
    return IL.DB
end

-- 姓名板令牌在部分客户端会触发保护异常,所有 Unit* 调用都隔离.
local function U(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if ok and not IL.IsSecret(value) then return value end
    return nil
end

-- 每次都重新取地图 ID,名字才允许按 ID 缓存;否则换图后 3 秒缓存会串图.
local function CurMapName()
    if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
    local ok, id = pcall(C_Map.GetBestMapForUnit, "player")
    id = ok and IL.Num and IL.Num(id) or nil
    if not id then return nil end
    if lastMapID ~= id then
        lastMapID = id
        lastMapName = IL.Nav and IL.Nav.GetMapNameByID and IL.Nav.GetMapNameByID(id) or nil
    end
    return lastMapName, id
end

-- 只有同图、且怪名属于当前路线目标时,才按路线段键记录实测怪级.
local function CurCampKey(mapID, name)
    if not mapID or not (IL.Core and IL.Core.GetActiveRoute) then return nil end
    local state = IL.Core.GetPlayerState and IL.Core.GetPlayerState()
    local level = state and state.level
    if not level then return nil end
    local seg = IL.Core.GetActiveRoute(level, IL.DB and IL.DB.faction, IL.DB)
    if not seg or not (IL.Nav and IL.Nav.ResolveMapID) then return nil end
    local segMap = seg.mapName and IL.Nav.ResolveMapID(seg.mapName) or nil
    if not segMap or segMap ~= mapID then return nil end
    local matched = false
    for part in string.gmatch(tostring(seg.mob or ""), "[^/]+") do
        part = part:gsub("^%s+", ""):gsub("%s+$", "")
        if part ~= "" and (string.find(name, part, 1, true)
            or string.find(part, name, 1, true)) then matched = true break end
    end
    if not matched then return nil end
    return IL.Core.GetSegKey and IL.Core.GetSegKey(seg) or nil
end

local function Bump(tbl, key, lvl)
    local r = tbl[key]
    if not r then
        r = { lo = lvl, hi = lvl, n = 0 }
        tbl[key] = r
    end
    if lvl < r.lo then r.lo = lvl end
    if lvl > r.hi then r.hi = lvl end
    r.n = (r.n or 0) + 1
end

-- 记录一只怪的真实等级
function ML.Record(name, lvl, mapName, campKey, guid)
    if type(name) ~= "string" or name == "" then return end
    lvl = tonumber(lvl)
    if not lvl or lvl <= 0 or lvl > 63 then return end
    local db = DB()
    db.mobLv = db.mobLv or {}
    Bump(db.mobLv, name, lvl)
    if mapName and mapName ~= "" then
        db.mapLv = db.mapLv or {}
        Bump(db.mapLv, mapName, lvl)
    end
    if campKey and campKey ~= "" then
        local seenKey = guid and (tostring(guid) .. "|" .. campKey) or nil
        if seenKey and campSeen[seenKey] then return end
        if seenKey then
            campSeen[seenKey] = true
            campSeenN = campSeenN + 1
            if campSeenN > 2000 then campSeen, campSeenN = {}, 0 end
        end
        db.campLv = db.campLv or {}
        Bump(db.campLv, campKey, lvl)
    end
end

-- 扫描一个单位(目标/鼠标悬停/姓名板)
function ML.ScanUnit(unit)
    if IL.instancePaused or IL.IsSecret(unit) then return end
    if not unit or U(UnitExists, unit) ~= true then return end
    if U(UnitIsPlayer, unit) == true then return end
    if U(UnitIsDead, unit) == true then return end
    if type(UnitCanAttack) == "function" and U(UnitCanAttack, "player", unit) ~= true then return end
    -- 敌方等级可能是 secret value:拿不到就跳过这只(不猜、不比较)
    local lvl = (IL.APINum and IL.APINum(UnitLevel, unit)) or nil
    if not lvl or lvl == 0 or lvl < 0 then return end   -- -1 = 首领,无具体等级
    local name = U(UnitName, unit)
    if not name then return end
    local mapName, mapID = CurMapName()
    ML.Record(name, lvl, mapName, CurCampKey(mapID, name), U(UnitGUID, unit))
end

-- 扫一遍姓名板(最多 12 个),路过顺手就能学到怪级
function ML.ScanNamePlates()
    if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
    local ok, plates = pcall(C_NamePlate.GetNamePlates)
    if not ok or type(plates) ~= "table" then return end
    local n = 0
    for _, plate in ipairs(plates) do
        local unit = plate.unitToken
        if not unit and plate.GetNamePlateUnitToken then
            local okUnit, value = pcall(plate.GetNamePlateUnitToken, plate)
            if okUnit then unit = value end
        end
        if unit then
            ML.ScanUnit(unit)
            n = n + 1
            if n >= 12 then break end
        end
    end
end

-- ===== 查询 =====
function ML.GetMob(name)
    local t = DB().mobLv
    local r = t and t[name]
    if r then return r.lo, r.hi, r.n end
    return nil
end

function ML.GetCampRange(seg)
    if type(seg) ~= "table" then return nil end
    local key = IL.Core and IL.Core.GetSegKey and IL.Core.GetSegKey(seg) or nil
    local t = DB().campLv
    local r = key and t and t[key] or nil
    if r then return r.lo, r.hi, r.n end
    return nil
end

function ML.GetMapRange(mapName)
    local t = DB().mapLv
    local r = t and t[mapName]
    if r then return r.lo, r.hi, r.n end
    return nil
end

function ML.Count()
    local n = 0
    for _ in pairs(DB().mobLv or {}) do n = n + 1 end
    return n
end

function ML.Clear()
    local db = DB()
    db.mobLv = {}
    db.mapLv = {}
    db.campLv = {}
    campSeen, campSeenN = {}, 0
    print("[纯打怪升级] 已清空实测怪物等级记录.")
end

-- 打印实测数据(按怪名等级排序)
function ML.Print(filter)
    local db = DB()
    local rows = {}
    for name, r in pairs(db.mobLv or {}) do
        if not filter or filter == "" or name:lower():find(filter:lower(), 1, true) then
            rows[#rows + 1] = { name = name, lo = r.lo, hi = r.hi, n = r.n }
        end
    end
    if #rows == 0 then
        print("[纯打怪升级] 还没有实测记录:把鼠标放到怪身上,选中它,或让姓名板显示出来即可自动记录.")
        return
    end
    table.sort(rows, function(a, b)
        if a.lo ~= b.lo then return a.lo < b.lo end
        return a.name < b.name
    end)
    print(string.format("[纯打怪升级] 实测怪物等级(共 %d 种):", #rows))
    local shown = 0
    for _, r in ipairs(rows) do
        if r.hi > r.lo then
            print(string.format("  %s:%d-%d 级(%d 次)", r.name, r.lo, r.hi, r.n))
        else
            print(string.format("  %s:%d 级(%d 次)", r.name, r.lo, r.n))
        end
        shown = shown + 1
        if shown >= 40 then
            print("  ...(只显示前 40 条,可用 /il moblv <关键字> 过滤)")
            break
        end
    end
end

function ML.Init()
    if ticker then return end
    local f = CreateFrame("Frame")
    -- 逐个 pcall:个别事件被客户端禁用时不影响其余,也不中断 Init
    pcall(function() f:RegisterEvent("PLAYER_TARGET_CHANGED") end)
    pcall(function() f:RegisterEvent("UPDATE_MOUSEOVER_UNIT") end)
    pcall(function() f:RegisterEvent("NAME_PLATE_UNIT_ADDED") end)
    f:SetScript("OnEvent", function(_, event, arg1)
        if IL.instancePaused or IL.IsSecret(arg1) then return end
        pcall(function()
            if event == "NAME_PLATE_UNIT_ADDED" then
                if arg1 then ML.ScanUnit(arg1) end
            elseif event == "PLAYER_TARGET_CHANGED" then
                ML.ScanUnit("target")
            else
                ML.ScanUnit("mouseover")
            end
        end)
    end)
    -- 每 3 秒扫一遍周围姓名板,站着不动也能把附近的怪级收集齐
    ticker = C_Timer.NewTicker(3, function()
        if IL.instancePaused then return end
        pcall(function()
            if InCombatLockdown and InCombatLockdown() then return end
            ML.ScanNamePlates()
        end)
    end)
end
