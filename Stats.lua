-- InfiniteLeveling / Stats.lua
-- 击杀统计(v4.6):
--   1) 官方统计接口(GetStatistic)里读"消灭总数 / 世界消灭总数 / 各类型击杀";
--   2) 本插件自己累计一份(不同怪物种类数 / 最常消灭的类型 / 小动物),
--      因为官方统计在老客户端或私服上可能整个接口不可用,自建这份永远有数.
--
-- 官方 API 说明(不同客户端版本签名不一样,这里全部 pcall + 多签名兼容):
--   GetNumStatisticsCategories()            -> 分类数(不一定有)
--   GetStatisticsCategoryList(i) / ()       -> 分类名(有参/无参两种写法都有)
--   GetNumStatistics(ci)                    -> 该分类条目数(不一定有)
--   GetStatistic(ci, si)                    -> 有的是 (value,name),有的是 (name,value)
--   GetComparisonStatistic(ci, si)          -> 对比值(统计面板右侧"全服/世界"那一列)
--
-- 自建数据存在角色存档 ILDB.stats 里,不影响账号级的升级记录.

local addonName, IL = ...

IL.Stats = {}
local S = IL.Stats

-- 类型名归一:英文/中文/复数都收,统一成中文简称
local TYPE_ORDER = { "野兽", "龙类", "恶魔", "元素", "巨人", "人型", "机械", "亡灵", "小动物", "未分类" }

local TYPE_ALIAS = {
    ["野兽"] = "野兽", ["Beast"] = "野兽", ["Beasts"] = "野兽",
    ["龙类"] = "龙类", ["龙族"] = "龙类", ["Dragonkin"] = "龙类", ["Dragon"] = "龙类",
    ["恶魔"] = "恶魔", ["Demon"] = "恶魔", ["Demons"] = "恶魔",
    ["元素"] = "元素", ["Elemental"] = "元素", ["Elementals"] = "元素",
    ["巨人"] = "巨人", ["Giant"] = "巨人", ["Giants"] = "巨人",
    ["人型"] = "人型", ["人形"] = "人型", ["Humanoid"] = "人型", ["Humanoids"] = "人型",
    ["机械"] = "机械", ["Mechanical"] = "机械", ["Mechanicals"] = "机械", ["Machine"] = "机械",
    ["亡灵"] = "亡灵", ["Undead"] = "亡灵",
    ["小动物"] = "小动物", ["Critter"] = "小动物", ["Critters"] = "小动物",
    ["Vermin"] = "小动物", ["Wild Pet"] = "小动物",
    ["未分类"] = "未分类", ["Not specified"] = "未分类", ["Uncategorized"] = "未分类",
    ["Unknown"] = "未分类", ["Other"] = "未分类",
    ["畸变"] = "未分类", ["Aberration"] = "未分类", ["图腾"] = "未分类", ["Totem"] = "未分类",
}

local function PlainString(value)
    if type(value) == "string" and not IL.IsSecret(value) and value ~= "" then return value end
end

local function APIStr(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if ok then return PlainString(value) end
end

local function NormType(s)
    if not PlainString(s) then return nil end
    if TYPE_ALIAS[s] then return TYPE_ALIAS[s] end
    local low = string.lower(s)
    -- 长词优先,避免 "Beast" 先命中 "Beasts" 之外的怪名字
    for k, v in pairs(TYPE_ALIAS) do
        if string.find(low, string.lower(k), 1, true) then return v end
    end
    return nil
end

local function Num(v)
    if IL.Num then return IL.Num(v) end
    if type(v) == "number" then return v end
    return nil
end

local function Notify(msg)
    print("|cff8fbad1[纯打怪升级]|r " .. tostring(msg))
end

-- ============================================================
-- 一、自建累计(一定有数)
-- ============================================================
local npcCache = {}      -- [guid] = {id=, type=, name=}
local cacheN = 0
local MAX_CACHE = 800

function S.DB()
    IL.DB = IL.DB or {}
    local st = IL.DB.stats
    if type(st) ~= "table" then st = {}; IL.DB.stats = st end
    if type(st.npc) ~= "table" then st.npc = {} end
    if type(st.npcNames) ~= "table" then st.npcNames = {} end
    if type(st.types) ~= "table" then st.types = {} end
    st.kills = tonumber(st.kills) or 0
    st.critters = tonumber(st.critters) or 0
    if not st.since then st.since = (type(time) == "function" and time()) or 0 end
    return st
end

-- GUID 倒数第二段就是 NPC ID(Creature-0-服务器-地图-怪ID-刷新码)
function S.NPCID(guid)
    if not PlainString(guid) then return nil end
    local body = string.match(guid, "^Creature%-(.+)$")
    if not body then return nil end
    local parts = {}
    for p in string.gmatch(body, "([^-]+)") do parts[#parts + 1] = p end
    if #parts < 3 then return nil end
    return tonumber(parts[#parts - 1])
end

local function CacheUnit(unit)
    if not PlainString(unit) or type(UnitExists) ~= "function" then return end
    local ok, exists = pcall(UnitExists, unit)
    if not ok or IL.IsSecret(exists) or not exists then return end
    local guid = APIStr(UnitGUID, unit)
    if not guid or npcCache[guid] then return end
    local id = S.NPCID(guid)
    if not id then return end
    local creatureType = NormType(APIStr(UnitCreatureType, unit))
    local name = APIStr(UnitName, unit)
    npcCache[guid] = { id = id, type = creatureType, name = name }
    cacheN = cacheN + 1
    if cacheN > MAX_CACHE then
        -- 缓存只是用来补类型,满了整批丢掉,下次重新扫
        npcCache = {}
        cacheN = 0
    end
end

-- 扫一遍当前目标 + 姓名板,把怪的类型/ID 记下来,击杀时就能对上
function S.Scan()
    if IL.instancePaused then return end
    CacheUnit("target")
    local got = false
    if type(C_NamePlate) == "table" and type(C_NamePlate.GetNamePlates) == "function" then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)
        if ok and type(plates) == "table" and not IL.IsSecret(plates) then
            for i = 1, #plates do
                local plate = plates[i]
                if not IL.IsSecret(plate) and plate then
                    local unit = PlainString(plate.namePlateUnitToken) or PlainString(plate.unit)
                    if unit then CacheUnit(unit); got = true end
                end
            end
        end
    end
    if not got then
        for i = 1, 40 do
            local fr = _G["NamePlate" .. i]
            local unit = fr and PlainString(fr.unit)
            if unit then CacheUnit(unit); got = true end
        end
    end
    if not got then
        for i = 1, 30 do
            local u = "nameplate" .. i
            CacheUnit(u)
        end
    end
end

-- 一只怪被打死:由主入口在 CLEU 的 PARTY_KILL 里调用
function S.OnKill(guid, name)
    local st = S.DB()
    st.kills = st.kills + 1

    guid = PlainString(guid)
    local c = guid and npcCache[guid] or nil
    local cn = c and c.type or nil
    if not cn and guid and APIStr(UnitGUID, "target") == guid then
        -- 刚死时目标可能仍是尸体，GUID 一致时可以补足怪物类型。
        cn = NormType(APIStr(UnitCreatureType, "target"))
    end
    if cn then
        st.types[cn] = (st.types[cn] or 0) + 1
        if cn == "小动物" then st.critters = st.critters + 1 end
    end

    local id = S.NPCID(guid) or (c and c.id)
    if id then
        st.npc[id] = (st.npc[id] or 0) + 1
        local nm = PlainString(name) or (c and c.name)
        if nm and st.npcNames[id] == nil then
            st.npcNames[id] = IL.Clean and IL.Clean(nm) or nm
        end
    end
    if guid then npcCache[guid] = nil end
end

-- 自建汇总:kills 总只数 / kinds 不同种类数 / critters 小动物 / 最常类型 / 最常怪
function S.Count()
    local st = S.DB()
    local kinds, topID, topN = 0, nil, 0
    for id, n in pairs(st.npc) do
        kinds = kinds + 1
        if (tonumber(n) or 0) > topN then topN, topID = tonumber(n) or 0, id end
    end
    local topType, topTypeN = nil, 0
    local typeTotal = 0
    for _, cn in ipairs(TYPE_ORDER) do
        local n = tonumber(st.types[cn]) or 0
        typeTotal = typeTotal + n
        if n > topTypeN then topTypeN, topType = n, cn end
    end
    return {
        kills = st.kills,
        kinds = kinds,
        critters = st.critters,
        types = st.types,
        typeTotal = typeTotal,
        topType = topType,
        topTypeN = topTypeN,
        topName = topID and st.npcNames[topID] or nil,
        topNameN = topN,
        since = st.since,
    }
end

function S.Reset()
    local st = S.DB()
    st.kills, st.critters, st.types, st.npc, st.npcNames = 0, 0, {}, {}, {}
    st.since = (type(time) == "function" and time()) or 0
    -- v4.48:金币单独存 stats.gold,普通 /il statsreset 不动它;清零走 /il goldreset -> S.ResetGold()
end

-- ============================================================
-- 二点五、金币统计(v4.48)
--   拾取金币 / 卖东西金币,按角色存 IL.DB.stats.gold(铜币单位).
--   来源判定(只认 PLAYER_MONEY 的正增量,绝不重复计):
--     - 商人窗口打开(或刚关闭 1 秒内) -> 卖东西
--     - 刚拾取过(LOOT_OPENED / CHAT_MSG_LOOT,3 秒窗) -> 拾取
--     - 其余(任务/邮件/交易等) -> 不计入,避免污染打怪收益
--   每次拾取金额取"本次拾取会话"内的增量合计(一次 loot 可能多笔).
-- ============================================================
local LOOT_WINDOW = 3.0
local MERCHANT_GRACE = 1.0
local lastMoney = nil          -- 上一次读到的金币(铜);nil=尚未取基准
local lastLootAt = -999         -- 最近一次拾取信号时刻
local merchantAt = -999         -- 最近一次商人窗口打开/关闭时刻
local merchantOpen = false
local sessionLoot = 0           -- 当前这次拾取会话累计的铜币

local function Now()
    if type(GetTime) ~= "function" then return 0 end
    local ok, v = pcall(GetTime)
    if not ok then return 0 end
    return Num(v) or 0
end

local function ReadMoney()
    if type(GetMoney) ~= "function" then return nil end
    local ok, v = pcall(GetMoney)
    if not ok then return nil end
    return Num(v)
end

function S.GoldDB()
    local st = S.DB()
    if type(st.gold) ~= "table" then st.gold = {} end
    st.gold.loot = tonumber(st.gold.loot) or 0
    st.gold.sell = tonumber(st.gold.sell) or 0
    st.gold.lastLoot = tonumber(st.gold.lastLoot) or 0
    return st.gold
end

-- 退出副本后从当前金币重新计算增量，保留之前显示的拾取收益。
function S.RebaseMoney()
    lastMoney = ReadMoney()
    lastLootAt, merchantAt = -999, -999
    merchantOpen, sessionLoot = false, 0
end

function S.GoldInit()
    S.RebaseMoney()
    local g = S.GoldDB()
    g.lastLoot = 0   -- "本次拾取"是会话口径,跨登录清零;累计 loot/sell 保留
end

-- 拾取信号:开尸体/拾取金币聊天,只是打时间戳,不加钱(钱以 MONEY 差值为准)
-- 距上次信号超过拾取窗,视为新的一次拾取,本次拾取金额重新起算.
function S.OnLootHint()
    local now = Now()
    if now - lastLootAt > LOOT_WINDOW then sessionLoot = 0 end
    lastLootAt = now
end

function S.OnMerchant(show)
    merchantOpen = show and true or false
    merchantAt = Now()
end

-- PLAYER_MONEY:用金币差值算增量,按来源分别累计
function S.OnMoney()
    local cur = ReadMoney()
    if not cur then return end
    if lastMoney == nil then lastMoney = cur; return end
    local delta = cur - lastMoney
    lastMoney = cur
    if not delta or delta <= 0 then return end   -- 花钱/坐骑/修理不计

    local now = Now()
    local st = S.GoldDB()
    -- 关闭商人后 1 秒宽限期内若来了更晚的拾取信号,按拾取算(避免刚卖完就开尸体被记成卖货)
    local inMerchant = merchantOpen or
        ((now - merchantAt <= MERCHANT_GRACE) and lastLootAt <= merchantAt)
    local fromLoot = (not inMerchant) and (now - lastLootAt <= LOOT_WINDOW)
    if inMerchant then
        st.sell = st.sell + delta
    elseif fromLoot then
        st.loot = st.loot + delta
        sessionLoot = sessionLoot + delta
        st.lastLoot = sessionLoot
    end
    -- 其它来源(任务/邮件/交易)不记,保证是"打怪收益"口径
end

-- 供 HUD 读取:累计拾取 / 累计卖货 / 最近一次拾取(铜)
function S.Gold()
    local g = S.GoldDB()
    return g.loot, g.sell, g.lastLoot
end

-- 三种面额始终保留，统一使用客户端钱币图标。
function S.GoldText(copper)
    copper = math.floor(tonumber(copper) or 0)
    if copper < 0 then copper = 0 end
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    return string.format("%d|T237618:13:13:1:0|t  %d|T237620:13:13:1:0|t  %d|T237617:13:13:1:0|t", g, s, c)
end

-- 清零(仅显式请求,如 /il goldreset)
function S.ResetGold()
    local st = S.DB()
    st.gold = { loot = 0, sell = 0, lastLoot = 0 }
    sessionLoot = 0
end

-- ============================================================
-- 二、官方统计接口(尽力而为,读不到就是读不到)
-- ============================================================
local officialCache, officialAt = nil, -999
local CACHE_SECS = 30

local function CatCount()
    if type(GetNumStatisticsCategories) == "function" then
        local ok, n = pcall(GetNumStatisticsCategories)
        if ok and Num(n) and n > 0 then return n end
    end
    if type(GetStatisticsCategoryList) == "function" then
        local n = 0
        for i = 1, 60 do
            local ok, v = pcall(GetStatisticsCategoryList, i)
            if not ok or not PlainString(v) then break end
            n = i
        end
        if n > 0 then return n end
        -- 无参形式:一次返回全部名字
        local t = { pcall(GetStatisticsCategoryList) }
        if t[1] and PlainString(t[2]) then return #t - 1 end
    end
    return 0
end

local function CatName(i)
    if type(GetStatisticsCategoryList) ~= "function" then return nil end
    local ok, v = pcall(GetStatisticsCategoryList, i)
    if ok and PlainString(v) then return v end
    local t = { pcall(GetStatisticsCategoryList) }
    if t[1] then return PlainString(t[i + 1]) end
    return nil
end

local function StatCount(ci)
    if type(GetNumStatistics) == "function" then
        local ok, n = pcall(GetNumStatistics, ci)
        if ok and Num(n) then return n end
    end
    for i = 1, 400 do
        local ok, a = pcall(GetStatistic, ci, i)
        if not ok or IL.IsSecret(a) or a == nil then return i - 1 end
    end
    return 400
end

-- 读一条:返回 value, name, cmp(对比值)
local function StatAt(ci, si)
    if type(GetStatistic) ~= "function" then return nil end
    local ok, a, b = pcall(GetStatistic, ci, si)
    if not ok then return nil end
    local value, name
    if Num(a) then value, name = a, b
    elseif type(a) == "string" then name, value = a, b end
    name = PlainString(name)
    if not Num(value) then value = nil end
    local cmp
    if type(GetComparisonStatistic) == "function" then
        local ok2, v2 = pcall(GetComparisonStatistic, ci, si)
        if ok2 and Num(v2) then cmp = v2 end
    end
    return value, name, cmp
end

local function HasKillWord(s)
    if type(s) ~= "string" then return false end
    local low = string.lower(s)
    return (string.find(s, "击杀", 1, true) or string.find(s, "消灭", 1, true)
        or string.find(s, "杀敌", 1, true) or string.find(s, "杀死", 1, true)
        or string.find(low, "kill", 1, true) or string.find(low, "slain", 1, true)) and true or false
end

local function IsWorldWord(s)
    if type(s) ~= "string" then return false end
    local low = string.lower(s)
    return (string.find(s, "世界", 1, true) or string.find(s, "全服", 1, true)
        or string.find(low, "world", 1, true) or string.find(low, "all players", 1, true)
        or string.find(low, "realm", 1, true)) and true or false
end

local function IsTotalWord(s)
    if type(s) ~= "string" then return false end
    local low = string.lower(s)
    return (string.find(s, "总数", 1, true) or string.find(s, "总计", 1, true)
        or string.find(s, "总数量", 1, true) or string.find(low, "total", 1, true)) and true or false
end

-- 找"击杀/消灭"分类:先按分类名匹配,匹配不到就全分类扫一遍
local function FindKillCat()
    local n = CatCount()
    if n <= 0 then return nil end
    for i = 1, n do
        local nm = CatName(i)
        if nm and HasKillWord(nm) then return i, nm end
    end
    return nil
end

local function ReadCategory(ci)
    local out = { ok = false, types = {}, total = nil, world = nil,
                  worldAvg = nil, source = "官方统计", count = 0 }
    if not ci then return out end
    local cnt = StatCount(ci)
    out.count = cnt
    for si = 1, cnt do
        local value, name, cmp = StatAt(ci, si)
        if name then
            local cn = NormType(name)
            local kill = HasKillWord(name)
            if cn and kill and value then
                out.types[cn] = (out.types[cn] or 0) + value
            end
            local isWorld = IsWorldWord(name)
            local isTotal = IsTotalWord(name)
            if isWorld and kill and value then
                out.world = (out.world or 0) + value
            elseif isTotal and kill and not cn and value then
                if not out.total or value > out.total then out.total = value end
            end
            if cmp and isTotal and kill and not cn then
                if not out.worldAvg or cmp > out.worldAvg then out.worldAvg = cmp end
            end
        end
    end
    local hasType = false
    for _ in pairs(out.types) do hasType = true break end
    out.ok = (out.total ~= nil) or (out.world ~= nil) or hasType
    return out
end

function S.ReadOfficial(force)
    local now = (type(GetTime) == "function" and GetTime()) or 0
    if not force and officialCache and (now - officialAt) < CACHE_SECS then
        return officialCache
    end
    local res = { ok = false, types = {}, source = "官方统计" }
    local okAll, err = pcall(function()
        local ci, catName = FindKillCat()
        if not ci then
            -- 有的客户端分类名不含"击杀",就直接全扫,取名字像击杀的条目
            local n = CatCount()
            for i = 1, n do
                local r = ReadCategory(i)
                if r.ok then
                    res = r
                    res.cat = CatName(i)
                    return
                end
                -- 至少把类型数据攒起来
                for k, v in pairs(r.types) do res.types[k] = (res.types[k] or 0) + v end
            end
            local has = false
            for _ in pairs(res.types) do has = true break end
            res.ok = has
            return
        end
        res = ReadCategory(ci)
        res.cat = catName
    end)
    if not okAll then
        res.ok = false
        res.err = tostring(err)
    end
    officialCache, officialAt = res, now
    return res
end

-- ============================================================
-- 三、对外:合并视图 / 打印 / 初始化
-- ============================================================
function S.Get(force)
    local mine = S.Count()
    local off = S.ReadOfficial(force)
    local types = {}
    for _, cn in ipairs(TYPE_ORDER) do
        local a = tonumber(off.types and off.types[cn]) or 0
        local b = tonumber(mine.types and mine.types[cn]) or 0
        if a > 0 or b > 0 then types[cn] = math.max(a, b) end
    end
    local topType, topN = nil, 0
    for _, cn in ipairs(TYPE_ORDER) do
        local n = types[cn] or 0
        if n > topN then topN, topType = n, cn end
    end
    return {
        mine = mine,
        official = off,
        types = types,
        topType = topType,
        topTypeN = topN,
    }
end

local function Comma(n)
    local s = tostring(math.floor(tonumber(n) or 0))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    out = string.gsub(out, "^,", "")
    return out
end
S.Comma = Comma

function S.Print()
    local g = S.Get(true)
    local off, mine = g.official, g.mine
    Notify("==== 击杀统计 ====")
    if off.ok then
        local catName = off.cat and (" [" .. tostring(off.cat) .. "]") or ""
        print(string.format("  官方统计%s: 消灭总数 %s", catName,
            off.total and Comma(off.total) or "读不到"))
        if off.world then
            print(string.format("  世界(全服)消灭总数: %s", Comma(off.world)))
        elseif off.worldAvg then
            print(string.format("  全服平均消灭数: %s", Comma(off.worldAvg)))
        end
    else
        print("  官方统计接口:本客户端读不到(下面用本插件自己的累计)")
    end
    print(string.format("  本插件累计: 消灭 %s 只 / 不同种类 %d 种 / 小动物 %d 只",
        Comma(mine.kills), mine.kinds, mine.critters))
    if mine.topType then
        print(string.format("  最常消灭类型: %s (%s 只)", mine.topType, Comma(mine.topTypeN)))
    end
    if mine.topName then
        print(string.format("  最常消灭的怪: %s (%s 只)", tostring(mine.topName), Comma(mine.topNameN)))
    end
    print("  明细表:面板 [统计] 页.  清零: /il statsreset")
end

function S.Init()
    S.DB()
    S.GoldInit()
    if not S._ticker and C_Timer and C_Timer.NewTicker then
        local ok, t = pcall(C_Timer.NewTicker, 1.0, function()
            pcall(S.Scan)
        end)
        if ok then S._ticker = t end
    end
    S.Scan()
end
