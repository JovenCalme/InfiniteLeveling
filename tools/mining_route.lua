-- 矿区与转场等级取自 2026-12-28 的录像。红圈只表示区域，右下角是玩家坐标。
-- 矿洞使用区域内可复查的怪物刷点，不表示矿脉刷新位置。等级相接时从新段开始。
local z = ...
local route = {}
local function stop(id, x, y, place) return {id=id, x=x, y=y, place=place} end

local function segment(level, map, area, note, ...)
    local steps, mobs, low, high = {}, {}
    for _, point in ipairs({...}) do
        local row
        for _, r in ipairs(z.ALL[map]) do
            if r[7] == point.id then row = r; break end
        end
        assert(row, area)
        local found, points = false, z.SCANPTS[map][point.id]
        for i=1,#points,2 do
            if points[i] == point.x and points[i+1] == point.y then found = true; break end
        end
        assert(found, "请重新核对矿区刷点 " .. area)
        steps[#steps+1] = {mapID=map, x=point.x, y=point.y, npcID=point.id,
            name=(point.place or area).."-"..row[3], lvLo=row[1], lvHi=row[2]}
        mobs[#mobs+1] = row[3]
        low, high = math.min(low or row[1], row[1]), math.max(high or row[2], row[2])
    end
    local name = assert(z.NAMES[map])
    route[#route+1] = {minL=level, mapID=map, map=name, mapName=name, mining=true,
        mob=table.concat(mobs, " / "), mobLo=low, mobHi=high, spots=area, note=note, steps=steps}
end

-- 00:01–00:09。出生地由客户端按种族调整，5 级开始按视频走联盟矿区。
segment(1, 1429, "出生地", "先在出生地打怪，5 级后去闪金镇南侧。", stop(6,49,37))
segment(5, 1429, "法戈第矿洞", "从闪金镇向南进狗头人矿洞，沿洞壁找矿。", stop(475,41,81))
segment(8, 1429, "玉石矿洞", "转往闪金镇东北的矿洞，清理狗头人。", stop(40,61,53))
-- 00:10–00:21
segment(11, 1436, "詹戈洛德矿洞", "到西部荒野西北侧矿洞，沿隧道清怪采矿。", stop(1236,45,21))
segment(15, 1436, "金海岸矿洞", "沿西海岸向南，进矿洞找河爪矿工。", stop(1426,31,45))
segment(19, 1433, "赤脊山西侧矿洞", "从湖畔镇往西北，先清西侧矿洞。", stop(430,23,31))
segment(24, 1433, "赤脊山西北矿洞", "继续向北，转到黑石兽人出没的矿洞。", stop(435,27,13))
-- 00:22–00:35
segment(27, 1431, "暮色森林南部矿洞", "到暮色森林南侧，在食人魔洞内打怪采矿。", stop(212,35,77))
segment(33, 1416, "奥特兰克北部双矿洞", "北洞和东洞轮换，背包满了可在附近卖杂物。",
    stop(2245,53,27,"北侧矿洞"), stop(2242,57,43,"东侧矿洞"))
segment(39, 1418, "荒芜之地西南矿洞", "转到地图西南角，沿食人魔洞穴找矿。", stop(2718,11,79))
-- 00:36–00:49
segment(44, 1444, "恐怖之岛娜迦矿洞", "前往菲拉斯西部的南岛，在岛北侧清娜迦。", stop(5333,25,65))
segment(49, 1428, "巨槌石矿洞", "回到燃烧平原东侧，在巨槌石清火腹食人魔。", stop(7033,79,45))
-- 末段视频没有圈出矿点。用本地营地指南的玛洛恩庇护所作为任务区参照。
route[#route+1] = {minL=56, map="海加尔山", mapName="海加尔山", mapID=2482, mining=true,
    spots="玛洛恩庇护所周边", mob="任务怪 · 沿途采富瑟银矿", note="跟随当地任务打怪，沿途留意富瑟银矿。导航指向任务区。",
    steps={{mapID=2482,x=29,y=71,name="玛洛恩庇护所 · 任务区参考点"}}}
for i, seg in ipairs(route) do
    seg.maxL = route[i+1] and route[i+1].minL - 1 or 60
end
return route
