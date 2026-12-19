-- InfiniteLeveling / ZoneData.lua
-- 自包含地图数据库:全地图等级区间 + 真实怪物坐标点.
-- 数据来源:OpenMap/Levels.lua(等级,源自 Warcraft Wiki Zones by level)+
--           DungeonsForever/Data_NPCLoc.lua(客户端验证的真实坐标).
-- 已内嵌到插件,运行时不依赖任何外部插件.

local addonName, IL = ...
IL.ZoneData = {}
local ZD = IL.ZoneData

-- 经典旧世等级差经验系数表(Zero Difference):怪比玩家低多少级开始衰减
IL.ZD = {
    {max=7, zd=5}, {max=9, zd=6}, {max=11, zd=7}, {max=15, zd=8},
    {max=19, zd=9}, {max=23, zd=10}, {max=27, zd=11}, {max=31, zd=12},
    {max=35, zd=13}, {max=39, zd=14}, {max=43, zd=15}, {max=47, zd=16},
    {max=51, zd=17}, {max=55, zd=18}, {max=59, zd=19}, {max=60, zd=20},
}

-- 全地图等级区间 [uiMapID] = {minL, maxL}
ZD.LEVELS = {
    [1411] = {1, 10},
    [1412] = {1, 10},
    [1413] = {10, 25},
    [1416] = {30, 40},
    [1417] = {30, 40},
    [1418] = {35, 45},
    [1419] = {45, 55},
    [1420] = {1, 10},
    [1421] = {10, 20},
    [1422] = {51, 58},
    [1423] = {53, 60},
    [1424] = {20, 30},
    [1425] = {40, 50},
    [1426] = {1, 10},
    [1427] = {45, 50},
    [1428] = {50, 58},
    [1429] = {1, 10},
    [1430] = {55, 60},
    [1431] = {18, 30},
    [1432] = {10, 20},
    [1433] = {15, 25},
    [1434] = {30, 45},
    [1435] = {35, 45},
    [1436] = {10, 20},
    [1437] = {20, 30},
    [1438] = {1, 10},
    [1439] = {10, 20},
    [1440] = {18, 30},
    [1441] = {25, 35},
    [1442] = {15, 27},
    [1443] = {30, 40},
    [1444] = {40, 50},
    [1445] = {35, 45},
    [1446] = {40, 50},
    [1447] = {45, 55},
    [1448] = {48, 55},
    [1449] = {48, 55},
    [1450] = {55, 60},
    [1451] = {55, 60},
    [1452] = {55, 60},
    [2521] = {1, 12},
    [2548] = {35, 45},
}

-- 地图ID -> 中文名
ZD.NAMES = {
    [51] = "灼热峡谷",
    [491] = "剃刀沼泽",
    [719] = "黑暗深渊",
    [721] = "诺莫瑞根",
    [722] = "剃刀高地",
    [796] = "血色修道院",
    [1337] = "奥达曼",
    [1411] = "杜隆塔尔",
    [1412] = "莫高雷",
    [1413] = "贫瘠之地",
    [1415] = "东部王国",
    [1416] = "奥特兰克山脉",
    [1417] = "阿拉希高地",
    [1418] = "荒芜之地",
    [1419] = "诅咒之地",
    [1420] = "提瑞斯法林地",
    [1421] = "银松森林",
    [1422] = "西瘟疫之地",
    [1423] = "东瘟疫之地",
    [1424] = "希尔斯布莱德丘陵",
    [1425] = "辛特兰",
    [1426] = "丹莫罗",
    [1427] = "灼热峡谷",
    [1428] = "燃烧平原",
    [1429] = "艾尔文森林",
    [1431] = "暮色森林",
    [1432] = "洛克莫丹",
    [1433] = "赤脊山",
    [1434] = "荆棘谷",
    [1435] = "悲伤沼泽",
    [1436] = "西部荒野",
    [1437] = "湿地",
    [1438] = "泰达希尔",
    [1439] = "黑海岸",
    [1440] = "灰谷",
    [1441] = "闪光平原",
    [1442] = "石爪山脉",
    [1443] = "凄凉之地",
    [1444] = "菲拉斯",
    [1445] = "尘泥沼泽",
    [1446] = "塔纳利斯",
    [1447] = "艾萨拉",
    [1448] = "费伍德森林",
    [1449] = "安戈洛环形山",
    [1450] = "月光林地",
    [1451] = "希利苏斯",
    [1452] = "冬泉谷",
    [1453] = "暴风城",
    [1454] = "奥格瑞玛",
    [1455] = "铁炉堡",
    [1456] = "雷霆崖",
    [1457] = "达纳苏斯",
    [1458] = "幽暗城",
    [2017] = "斯坦索姆",
    [2437] = "怒焰裂谷",
    [2548] = "河林",
    [2557] = "厄运之槌",
}

-- 地图ID -> 真实怪物坐标点 {{npcID, x, y}, ...}
local data = IL.Data
ZD.POINTS = data.Tables("POINTS", 3)
-- 目录只保存各地图记录数，地图总览和统计无需解码内容。
ZD.counts = {}
for _, key in ipairs({"POINTS", "CAMPS", "ALL", "SCAN"}) do
    ZD.counts[key] = assert(data.Load(key))
end

-- 营地坐标、平均怪级、刷点数、名称、等级上下限。
ZD.CAMPS = data.Tables("CAMPS", 3)

-- 取地图等级区间,返回 minL, maxL(无数据返回 nil)
function ZD.GetLevel(uiMapID)
    local r = ZD.LEVELS[uiMapID]
    if r then return r[1], r[2] end
    return nil
end

-- 取地图中文名
function ZD.GetName(uiMapID)
    return ZD.NAMES[uiMapID]
end

-- 取地图怪物点列表
function ZD.GetPoints(uiMapID)
    return ZD.POINTS[uiMapID]
end

-- 按等级区间查找适合的地图(返回列表:{id, name, minL, maxL, pointCount})
function ZD.FindZonesForLevel(level, maxResults)
    local res = {}
    for id, r in pairs(ZD.LEVELS) do
        if level >= r[1] and level <= r[2] then
            local count = ZD.counts.POINTS[id] or 0
            table.insert(res, { id = id, name = ZD.NAMES[id] or ("地图" .. id),
                minL = r[1], maxL = r[2], pointCount = count })
        end
    end
    table.sort(res, function(a, b)
        if a.pointCount ~= b.pointCount then return a.pointCount > b.pointCount end
        return a.id < b.id
    end)
    if maxResults and #res > maxResults then
        local t = {}
        for i = 1, maxResults do t[i] = res[i] end
        return t
    end
    return res
end

-- 取某地图的全部营地 {x,y,平均怪级,刷新点数,代表怪名}
function ZD.GetCamps(uiMapID)
    return ZD.CAMPS[uiMapID]
end

-- 全地图营地按"与玩家等级的贴合度"排序
function ZD.FindCampsForLevel(level, maxResults, allowHigh)
    local res = {}
    for id in pairs(ZD.counts.CAMPS) do
        local list = ZD.CAMPS[id]
        local zn = ZD.NAMES[id]
        for i = 1, #list do
            local c = list[i]
            local lv, lo, hi = c[3], c[6] or c[3], c[7] or c[3]
            -- 用营地的真实怪级区间判断,而不是平均等级:
            --   怪级上限不能比角色高太多(打不动),下限不能比角色低太多(经验衰减)
            local highCap = allowHigh and 7 or 4
            local ok = (lo <= level + highCap) and (hi >= level - 3)
            if ok then
                local diff = 0
                if lv < level then diff = lv - level elseif lo > level then diff = lo - level end
                res[#res + 1] = {
                    mapID = id, mapName = zn, x = c[1], y = c[2],
                    lv = lv, lo = lo, hi = hi, n = c[4], mob = c[5], diff = diff,
                    score = math.abs(diff) - math.min(c[4], 40) * 0.02,
                }
            end
        end
    end
    table.sort(res, function(a, b) return a.score < b.score end)
    if maxResults and #res > maxResults then
        local t = {}
        for i = 1, maxResults do t[i] = res[i] end
        return t
    end
    return res
end

-- 地图取推荐区间最近的边界，区间内始终适合。
function ZD.ZoneDifficulty(lo, hi, level)
    if not level or level <= 0 then return nil, 0 end
    local delta = math.max(lo, math.min(level, hi)) - level
    local gap = math.abs(delta)
    if delta == 0 then return "yellow", 0 end
    if delta < 0 then return gap >= 5 and "gray" or "green", gap end
    return gap >= 5 and "red" or "orange", gap
end

-- 所有地图总览:按是否适合当前等级排序
function ZD.ZoneSummary(level)
    local res = {}
    for id, r in pairs(ZD.LEVELS) do
        local nCamp = ZD.counts.CAMPS[id] or 0
        local nPoint = ZD.counts.POINTS[id] or 0
        if nCamp > 0 or nPoint > 0 then
            local color, gap = ZD.ZoneDifficulty(r[1], r[2], level)
            res[#res + 1] = {
                id = id, name = ZD.NAMES[id] or ("地图" .. id),
                minL = r[1], maxL = r[2], camps = nCamp,
                points = nPoint, gap = gap, color = color,
            }
        end
    end
    table.sort(res, function(a, b)
        if a.gap ~= b.gap then return a.gap < b.gap end
        if a.minL ~= b.minL then return a.minL < b.minL end
        if a.camps ~= b.camps then return a.camps > b.camps end
        return a.id < b.id
    end)
    return res
end

-- 每张地图"没有刷点数据"的怪种(名字/等级),由 tmp/build_mobs.py 生成
--   这些怪在游戏里真实存在,只是 QuestieDB 没收录坐标;列表里要显示出来(标"无刷点")
ZD.MOBS = data.Tables("MOBS", 3)

-- 每张地图的全部可打怪种(有刷点的带质心坐标,没有的只给等级)
--   由 tmp/build_all_mobs.py / tmp/emit_scan_only.py 生成. 每项:{lo, hi, "名字", x, y, 刷点数, NPCID}
ZD.ALL = data.Tables("ALL", 3)

-- 玩家实测采集(作者要求"打怪采到的直接写死进库")
--   每项: [NPCID]={最低级, 最高级, "客户端名", 类型代码, 是否可剥皮(1/0),
--                  分类代码, x, y, 实测点数, 最大血量}
ZD.SCAN = data.Tables("SCAN", 3)

-- 此表提供简体中文显示别名。英文键与数据库中的原始名称一致。
ZD.mobAliases = data.Names("Alias")

-- NPC 最大血量参考（非无限服实测）。按 NPC ID 匹配并排除等级无交集的记录。
-- https://github.com/cmangos/classic-db  creature_template.MaxLevelHealth (SQL SHA256 4f92db520868ab4e566726f68b5b2e380ae781209beaf22237b4f7f04600d0c0)
-- Wowhead Forever Quick Facts 覆盖 ID: 36,114,115,1727,7052,221171,221200
ZD.health = setmetatable({}, {__index = data.Health})
