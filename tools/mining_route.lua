-- 矿区与转场等级取自 2026-12-28 和 29 日的两段录像。红圈只表示区域，右下角是玩家坐标。
-- 矿洞使用区域内可复查的怪物刷点，不表示矿脉刷新位置。等级相接时从新段开始。
local z = ...
local route = {}
local function stop(id, x, y, place, alternateMap)
    return {id=id, x=x, y=y, place=place, alternateMap=alternateMap}
end

local function segment(level, map, area, note, ...)
    local steps, mobs, low, high, autoSteps = {}, {}
    for _, point in ipairs({...}) do
        local pointMap = point.alternateMap or map
        local row
        for _, r in ipairs(z.ALL[pointMap]) do
            if r[7] == point.id then row = r; break end
        end
        assert(row, area)
        local found, points = false, z.SCANPTS[pointMap][point.id]
        for i=1,#points,2 do
            if points[i] == point.x and points[i+1] == point.y then found = true; break end
        end
        assert(found, "请重新核对矿区刷点 " .. area)
        local step = {mapID=pointMap, x=point.x, y=point.y, npcID=point.id,
            name=(point.place or area).."-"..row[3], lvLo=row[1], lvHi=row[2]}
        if point.alternateMap then
            -- 备选保留地图图钉和手动导航，自动循环只走前面的主线点。
            assert(#steps > 0 and point.place, area)
            autoSteps = autoSteps or #steps
            step.alternate, step.mapName = point.place, assert(z.NAMES[pointMap])
            step.name = "备选·" .. step.name
        else
            assert(not autoSteps, "主线点必须排在备选之前 " .. area)
            mobs[#mobs+1] = row[3]
            low, high = math.min(low or row[1], row[1]), math.max(high or row[2], row[2])
        end
        steps[#steps+1] = step
    end
    local name = map == 1441 and "千针石林" or assert(z.NAMES[map])
    route[#route+1] = {minL=level, mapID=map, map=name, mapName=name, mining=true,
        mob=table.concat(mobs, " / "), mobLo=low, mobHi=high, spots=area, note=note, steps=steps, autoSteps=autoSteps}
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
local alliance = route
route = {}
-- 部落录像 00:00–00:14。出生地由客户端按种族调整。
segment(1, 1411, "出生地", "在出生地打怪，沿途采铜矿，10 级转杜隆塔尔。", stop(3098,43,67))
segment(10, 1411, "杜隆塔尔双矿洞", "两洞轮换。也可在「矿区」选择十字路口东北的野猪人营地。",
    stop(3198,53,9,"杜隆塔尔北洞"), stop(3199,53,27,"剃刀岭北侧矿洞"),
    stop(3266,57,23,"野猪人营地",1413))
segment(15, 1413, "巨石矿洞", "沿贫瘠之地东北山脚进巨石矿洞，清理风险投资公司的守卫。", stop(3286,61,5))
-- 00:14–00:23。碎木营地取营地西侧的野外刷点。
segment(19, 1442, "石爪山脉蜘蛛区", "清完蜘蛛沿东侧山脚找铜矿，也可在「矿区」改去南侧矿洞。",
    stop(4006,55,71), stop(11918,61,91,"南侧矿洞",1442))
segment(24, 1440, "碎木营地周边", "沿灰谷碎木岗哨西侧的山脚找矿，清理沿路的蜘蛛。", stop(3820,69,61))
segment(29, 1441, "千针石林半人马矿洞", "从乱风岗往北，沿山壁找半人马矿洞。", stop(7404,43,31))
-- 00:23–00:29。二选一，奥特兰克的两座洞均可手动选择。
segment(35, 1417, "阿拉希高地巨魔矿洞", "前往落锤镇以南的枯木巨魔洞，也可在「矿区」选择奥特兰克双洞。",
    stop(2556,69,73), stop(2245,53,27,"奥特兰克北洞",1416), stop(2252,55,43,"奥特兰克东洞",1416))
-- 00:29 起两条线合流。生成时共用定义，游戏内按线路独立解码，存档键互不影响。
for _, seg in ipairs(alliance) do
    if seg.minL >= 39 then route[#route+1] = seg end
end
for _, plan in ipairs({alliance, route}) do
    for i, seg in ipairs(plan) do
        seg.maxL = plan[i+1] and plan[i+1].minL - 1 or 60
    end
end
return alliance, route
