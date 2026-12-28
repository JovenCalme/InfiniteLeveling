-- Node IDs, Chinese names, item icons and minimum skill from DungeonsForeverProf 2.0.4
-- (Data/Entities.lua and Data/Locales/zhCN.lua). Store client FileDataIDs for textures.
-- Forever skill-up colors (first point of each band):
-- https://www.wowhead.com/forever/guide/professions/mining/overview-leveling
-- https://warcraft.wiki.gg/wiki/Forever_herbalism_techniques
-- https://www.method.gg/wow-forever/mining-in-wow-forever-leveling-guide-mining-items-enchants-trainers
-- The green band starts 15 points later than in Classic.
-- Hakkari Thorium requires 275 in the local data and https://wow-forever-wiki.com/w/Hakkari_Thorium_Vein.
-- Heavy Thorium uses the standard Forever color bands above its confirmed 300 requirement.
local _, IL = ...

IL.GatherItems = {
    [1731] = { name = "铜矿", item = 2770, icon = 134566, skill = 1, yellow = 25, green = 65, gray = 100 },
    [1732] = { name = "锡矿", item = 2771, icon = 134579, skill = 65, yellow = 90, green = 130, gray = 165 },
    [1733] = { name = "银矿", item = 2775, icon = 135242, skill = 75, yellow = 100, green = 140, gray = 175 },
    [1734] = { name = "金矿石", item = 2776, icon = 134571, skill = 155, yellow = 180, green = 220, gray = 255 },
    [1735] = { name = "铁矿石", item = 2772, icon = 134572, skill = 125, yellow = 150, green = 190, gray = 225 },
    [2040] = { name = "秘银矿脉", item = 3858, icon = 134576, skill = 175, yellow = 200, green = 240, gray = 275 },
    [2047] = { name = "真银矿石", item = 7911, icon = 134580, skill = 230, yellow = 255, green = 295, gray = 330 },
    [324] = { name = "瑟银矿脉", item = 10620, icon = 134578, skill = 245, yellow = 270, green = 310, gray = 345 },
    [175404] = { name = "富瑟银矿", item = 10620, icon = 134578, skill = 275, yellow = 300, green = 340, gray = 375 },
    [165658] = { name = "黑铁矿脉", item = 11370, icon = 134575, skill = 230, yellow = 255, green = 295, gray = 330 },
    [180215] = { name = "哈卡莱瑟银矿脉", item = 10620, icon = 134578, skill = 275, yellow = 300, green = 340, gray = 375 },
    [181068] = { name = "小型黑曜石碎块", item = 22202, icon = 134455, skill = 305, yellow = 330, green = 370, gray = 405 },
    [181069] = { name = "大型黑曜石碎块", item = 22203, icon = 135241, skill = 305, yellow = 330, green = 370, gray = 405 },
    [562111] = { name = "劣质铜矿", item = 2770, icon = 134566, skill = 1, yellow = 25, green = 65, gray = 100 },
    [566779] = { name = "沉重的瑟银矿", item = 248815, icon = 3608331, skill = 300, yellow = 325, green = 365, gray = 400 },
    [656332] = { name = "琥珀块", item = 2770, icon = 134566, skill = 1, yellow = 25, green = 65, gray = 100 },
    [656333] = { name = "大块琥珀", item = 2770, icon = 134566, skill = 1, yellow = 25, green = 65, gray = 100 },

    [1617] = { name = "银叶草", item = 765, icon = 134190, skill = 1, yellow = 25, green = 65, gray = 100 },
    [1618] = { name = "宁神花", item = 2447, icon = 133939, skill = 1, yellow = 25, green = 65, gray = 100 },
    [1619] = { name = "地根草", item = 2449, icon = 134187, skill = 15, yellow = 40, green = 80, gray = 115 },
    [1620] = { name = "魔皇草", item = 785, icon = 133436, skill = 50, yellow = 75, green = 115, gray = 150 },
    [1621] = { name = "石南草", item = 2450, icon = 134412, skill = 70, yellow = 95, green = 135, gray = 170 },
    [1622] = { name = "跌打草", item = 2453, icon = 134181, skill = 100, yellow = 125, green = 165, gray = 200 },
    [1623] = { name = "野钢花", item = 3355, icon = 133938, skill = 115, yellow = 140, green = 180, gray = 215 },
    [1624] = { name = "皇血草", item = 3356, icon = 134183, skill = 125, yellow = 150, green = 190, gray = 225 },
    [1628] = { name = "墓地苔", item = 3369, icon = 133849, skill = 120, yellow = 145, green = 185, gray = 220 },
    [2041] = { name = "活根草", item = 3357, icon = 134413, skill = 150, yellow = 175, green = 215, gray = 250 },
    [2042] = { name = "枯叶草", item = 3818, icon = 134193, skill = 160, yellow = 185, green = 225, gray = 260 },
    [2043] = { name = "卡德加的胡须", item = 3358, icon = 134188, skill = 185, yellow = 210, green = 250, gray = 285 },
    [2044] = { name = "冬刺草", item = 3819, icon = 133940, skill = 195, yellow = 220, green = 260, gray = 295 },
    [2045] = { name = "荆棘藻", item = 3820, icon = 134191, skill = 85, yellow = 110, green = 150, gray = 185 },
    [2046] = { name = "金棘草", item = 3821, icon = 134196, skill = 170, yellow = 195, green = 235, gray = 270 },
    [2866] = { name = "火焰花", item = 4625, icon = 134200, skill = 205, yellow = 230, green = 270, gray = 305 },
    [142140] = { name = "紫莲花", item = 8831, icon = 134198, skill = 210, yellow = 235, green = 275, gray = 310 },
    [142141] = { name = "阿尔萨斯之泪", item = 8836, icon = 134194, skill = 220, yellow = 245, green = 285, gray = 320 },
    [142142] = { name = "太阳草", item = 8838, icon = 134199, skill = 230, yellow = 255, green = 295, gray = 330 },
    [142143] = { name = "盲目草", item = 8839, icon = 134195, skill = 235, yellow = 260, green = 300, gray = 335 },
    [142144] = { name = "幽灵菇", item = 8845, icon = 134529, skill = 245, yellow = 270, green = 310, gray = 345 },
    [142145] = { name = "格罗姆之血", item = 8846, icon = 134197, skill = 250, yellow = 275, green = 315, gray = 350 },
    [176583] = { name = "黄金参", item = 13464, icon = 134221, skill = 260, yellow = 285, green = 325, gray = 360 },
    [176584] = { name = "梦叶草", item = 13463, icon = 134204, skill = 270, yellow = 295, green = 335, gray = 370 },
    [176586] = { name = "山鼠草", item = 13465, icon = 134215, skill = 280, yellow = 305, green = 345, gray = 380 },
    [176587] = { name = "瘟疫花", item = 13466, icon = 134219, skill = 285, yellow = 310, green = 350, gray = 385 },
    [176588] = { name = "冰盖草", item = 13467, icon = 134212, skill = 290, yellow = 315, green = 355, gray = 390 },
    [176589] = { name = "黑莲花", item = 13468, icon = 134202, skill = 300, yellow = 325, green = 365, gray = 400 },
    [566786] = { name = "恶魔贤者", item = 248821, icon = 458175, skill = 300, yellow = 325, green = 365, gray = 400 },
    [566788] = { name = "梦魇草", item = 248823, icon = 348547, skill = 300, yellow = 325, green = 365, gray = 400 },
    [656160] = { name = "枯萎的宁神花", item = 2447, icon = 133939, skill = 1, yellow = 25, green = 65, gray = 100 },
    [656161] = { name = "矮小的银叶草", item = 765, icon = 134190, skill = 1, yellow = 25, green = 65, gray = 100 },
}

-- Approximate mob levels for common leathers and hides. Actual loot varies by creature.
-- https://www.wowhead.com/classic/guide/skinning-leveling-1-300-wow-classic
-- Forever adds skinnable creatures from level 1 and two materials in Mount Hyjal.
-- https://www.wowhead.com/forever/guide/professions/skinning/overview-leveling
-- https://foreverartisan.app/guides/skinning/
IL.GatherLeather = {
    { name = "破烂的皮革", item = 2934, icon = 134360, low = 1, high = 20 },
    { name = "轻皮", item = 2318, icon = 134252, low = 6, high = 17 },
    { name = "轻毛皮", item = 783, icon = 134369, low = 11, high = 25 },
    { name = "中皮", item = 2319, icon = 134254, low = 16, high = 35 },
    { name = "中毛皮", item = 4232, icon = 134364, low = 16, high = 35 },
    { name = "重皮", item = 4234, icon = 134256, low = 25, high = 45 },
    { name = "重毛皮", item = 4235, icon = 134370, low = 25, high = 45 },
    { name = "厚皮", item = 4304, icon = 134257, low = 36, high = 63 },
    { name = "厚毛皮", item = 8169, icon = 134356, low = 40, high = 60 },
    { name = "硬甲皮", item = 8170, icon = 134251, low = 46, high = 63 },
    { name = "硬甲毛皮", item = 8171, icon = 134357, low = 46, high = 63 },
    { name = "邪能皮革", item = 248825, icon = 134259, low = 56, high = 60, mapID = 2482 },
    { name = "魔皮", item = 248824, icon = 134262, low = 56, high = 60, mapID = 2482 },
}
