-- InfiniteLeveling / Config.lua  (v4.5 精确怪级版)
-- 数据来源:本服自带 QuestieDB(v4, 2026-11 版)的 baked 元数据,离线重建成
-- 664 个"纯空间聚类"营地:每个营地只统计真正刷在那里的怪,记录代表怪的真实
-- 等级区间(lvLo/lvHi)与纯度,不再把邻近高等级哨塔怪平均进来.
--
-- 每条线路独立跑一次动态规划:角色等级必须落在营地的真实怪级区间内才便宜,
-- 怪比自己高 3 级以上 / 低 4 级以上都重罚,所以不会出现"22 级被送去 14 级矿场".
-- 老路线 1-30 级按种族分 6 条起手线,31-60 级两阵营通用;老段每段 3 个主刷点 + 2 个备选营地.
-- 5 天满级路线(v4.22.0):部落两条(杜隆塔尔/莫高雷) + 联盟三条都带 day=1..5,
--   1-12 走种族出生图(新手村),12-60 用作者在游戏里标的坐标 —— 每段只有 1 个
--   "作者标记点"、alts 为空;Shared 只给某条线没覆盖到的等级补位.
--
-- 字段:minL/maxL 适用等级 | map/mapName 地图 | mob 主要怪 | mobLo/mobHi 真实怪级
--       steps 主刷点(x/y 为地图百分比 0-100,mapID 为 uiMapID,lvLo/lvHi 该点真实怪级)
--       alts 备选营地(带 lo/hi 真实怪级)| alt 备选地图文字 | note 说明

local addonName, IL = ...

IL.Version = "4.51.0"   -- 面板标题用(改动功能时同步 deploy.py 的 TOC 版本)

IL.Routes = IL.Data.Tables("Routes")

-- 线路清单:faction=Horde/Alliance/All,races 为对应种族(UnitRace 的 fileName)
IL.RouteLines = {
    { key="HordeDurotar", name="部落-杜隆塔尔线", faction="Horde", races={"Orc", "Troll"}, desc="兽人/巨魔起手:杜隆塔尔 -> 贫瘠之地 -> 石爪山/灰谷", main=true },
    { key="HordeMulgore", name="部落-莫高雷线", faction="Horde", races={"Tauren"}, desc="牛头人起手:莫高雷 -> 贫瘠之地 -> 石爪山/灰谷" },
    { key="HordeTirisfal", name="部落-提瑞斯法线", faction="Horde", races={"Scourge", "Undead"}, desc="亡灵起手:提瑞斯法 -> 银松森林 -> 希尔斯布莱德" },
    { key="AllianceElwynn", name="联盟-艾尔文线", faction="Alliance", races={"Human"}, desc="人类起手:艾尔文 1-12 -> 西部荒野 -> 赤脊山 -> 暮色 -> 尘泥 -> 塔纳利斯 -> 环形山 -> 冬泉", main=true },
    { key="AllianceLoch", name="联盟-丹莫罗线", faction="Alliance", races={"Dwarf", "Gnome"}, desc="矮人/侏儒起手:丹莫罗 1-12 -> 西部荒野 -> 赤脊山 -> 暮色 -> 尘泥 -> 塔纳利斯 -> 环形山 -> 冬泉" },
    { key="AllianceTeldrassil", name="联盟-泰达希尔线", faction="Alliance", races={"NightElf"}, desc="暗夜精灵起手:泰达希尔 1-12 -> 西部荒野 -> 赤脊山 -> 暮色 -> 尘泥 -> 塔纳利斯 -> 环形山 -> 冬泉" },
    { key="Shared", name="通用 31-60 主线", faction="All", races={}, desc="两阵营通用:荆棘谷/凄凉/菲拉斯 -> 艾萨拉/冬泉谷" },
}

-- 种族 -> 起手线路(UnitRace 的 fileName)
IL.RaceLine = {
    ["Orc"]="HordeDurotar",
    ["Troll"]="HordeDurotar",
    ["Tauren"]="HordeMulgore",
    ["Scourge"]="HordeTirisfal",
    ["Undead"]="HordeTirisfal",
    ["Human"]="AllianceElwynn",
    ["Dwarf"]="AllianceLoch",
    ["Gnome"]="AllianceLoch",
    ["NightElf"]="AllianceTeldrassil",
}
