-- 主线、打钱线和一命路线由 tools/import_data.lua 写入 TOC。
-- 路线段使用常驻缓存，保持 GetSegKey 等按对象引用查找的逻辑。
local addonName, IL = ...

IL.Version = "4.52.19"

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
    { key="GoldHumanoid", name="人形怪打钱线", faction="All", races={}, desc="全等级通用:专打人形怪(更常掉金币),人形密集/洞穴点,边升级边掉G", gold=true },
    { key="MiningHorde", name="部落采矿打怪线", faction="Horde", races={}, mining=true, startHint="部落矿区起步", desc="出生地练到 10 级，经过杜隆塔尔、贫瘠之地等矿区，39 级起与原采矿线汇合。" },
    { key="Mining", name="采矿打怪线", faction="All", races={}, mining=true, startHint="联盟矿区起步", desc="5 级起从联盟矿区出发，沿途清怪采矿，56 级转海加尔山做任务。" },
    { key="HardcoreHorde", name="部落-一命安全线", faction="Horde", races={}, hardcore=true, desc="6 级起推荐至少比你低 4 级的怪物，可进一步提高等级差。" },
    { key="HardcoreAlliance", name="联盟-一命安全线", faction="Alliance", races={}, hardcore=true, desc="6 级起推荐至少比你低 4 级的怪物，可进一步提高等级差。" },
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
