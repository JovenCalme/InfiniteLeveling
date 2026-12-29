# InfiniteLeveling

魔兽世界无限服 1–60 级刷怪升级助手 · A level 1–60 grinding guide for WoW Forever

**[下载最新版 / Download latest ZIP][package]** · [更新说明 / Release notes][latest]

原作者 / Original author　[**fuhesong**](https://bbs.nga.cn/nuke.php?func=ucp&uid=555067) · [NGA 原帖 / Original NGA thread](https://bbs.nga.cn/read.php?tid=47977944)

[中文简介](#中文简介) · [English](#english) · [实机截图 / Screenshots](#screenshots) · [常用命令 / Commands](#commands)

<p align="center">
  <a href="docs/screenshots/leveling-hud.png"><img src="docs/screenshots/leveling-hud.png" width="502" alt="升级追踪面板，显示经验进度、剩余击杀数和世界增益倒计时 / Leveling HUD with XP progress, kills remaining, and world buff timers"></a>
</p>

## 中文简介

InfiniteLeveling 帮你选刷怪地点、比较目标，并根据最近的击杀记录估算还要打多少只、多久能升级。适用于魔兽世界无限服，游戏内界面为简体中文。

- **选路线**　按阵营匹配「5天满级」预设路线。动态推荐会结合怪物等级、击杀效率和赶路时间选择目标，升级后会重新评估并更新已开启的导航。
- **找营地**　在世界地图上按难度比较区域，查看营地的代表怪物、坐标、刷点和剥皮要求。点击营地即可查看方向指引，移动和战斗由你操作。
- **看进度**　经验槽显示百分比和升级所需经验。展开详情可查看每只怪的经验、上次击杀耗时、双倍经验，以及阵营祝福和龙头增益的剩余时间。
- **回顾升级**　按等级查看击杀数与战斗用时。进入副本后，野外追踪和导航自动暂停。

「5天满级」是路线名称，实际用时取决于装备和刷怪节奏。

查看 [路线设置说明][v416] 和 [专业与采集说明][v417]。

### [v4.52.19 更新说明][v419]

- **部落采矿打怪线**　10–14 级在杜隆塔尔双洞轮换时，途中升级会继续前往当前矿洞。手选的备选矿区会保留到换段，也可以在「矿区」中点「跟随主线」提前返回。
- **39 级转场**　开启自动跟随后，从阿拉希高地或奥特兰克双洞升到 39 级，会先显示赶路指引，抵达荒芜之地后再标出西南矿洞（11, 79）。关闭跟随时只更新路线预览。
- **地图与路点**　野外切换矿区时，已打开的地图会跟随目标。主城和副本保留当前地图。自动导航会保留你的个人路点，清除后自动补回路线标记。
- **旧标记清理**　停止导航、乘坐航线或新目标不符合等级差时，旧的插件路点会清除。奥特兰克两个备选矿洞改按北洞、东洞标注，坐标不变。

### [部落采矿打怪线指南][v418]

- **部落采矿打怪线**　部落角色输入 `/il`，在「路线 → 线路」选择「部落采矿打怪线」。全程 11 段，出生地按种族匹配。原「采矿打怪线」和已有选择保持不变。
- **按等级换段**　10 级起在杜隆塔尔双洞轮换，15 级去贫瘠之地巨石矿洞，19 级去石爪山脉蜘蛛区，24 级去灰谷碎木岗哨周边，29 级去千针石林半人马矿洞，35 级去阿拉希高地巨魔洞。39 级起与原采矿线汇合，56 级转海加尔山。
- **备选矿区**　10–14 级可改去十字路口东北的野猪人营地，19–23 级可选南侧矿洞，35–38 级可选奥特兰克北洞或东洞。在「矿区」下拉菜单里选点，点「跟随主线」返回。自动导航会跳过这些备选点。
- **矿区导航**　切换矿区后，箭头、地图和怪物列表同步更新。各矿区分别保存锁定的怪物。路标指向刷怪区或任务区，矿脉需沿途寻找。

### 安装与更新

1. 退出游戏，下载最新版 [InfiniteLeveling.zip][package]。也可在[最新发布页][latest]的 **Assets** 下下载同名安装包。
2. 解压后，将整个 `InfiniteLeveling` 文件夹放入 `_forever_\Interface\AddOns\`，无需改名。更新时替换同名插件文件夹。
3. 启动游戏并启用插件。输入 `/il` 打开面板，选择「路线」查看推荐目标。

安装后，插件文件应位于 `_forever_\Interface\AddOns\InfiniteLeveling\InfiniteLeveling.toc`。

## English

InfiniteLeveling helps you choose a grinding spot, compare targets, and estimate how many kills and how much time remain until your next level. It runs on the WoW Forever client. The in-game interface is in Simplified Chinese.

- **Plan a route.** Start with the five-day preset for your faction. Dynamic recommendations weigh enemy levels, kill efficiency, and travel time. When you level up, the addon reassesses your target and updates active navigation.
- **Find a camp.** Compare zones by difficulty and check each camp’s featured enemy, coordinates, spawn count, and skinning requirements. Select a camp for directions. You control movement and combat.
- **Track progress.** The XP bar shows your progress and XP remaining. Expand the HUD for XP per kill, your last kill time, rested XP, and timers for your faction’s city buff and Rallying Cry of the Dragonslayer.
- **Review each level.** Check kill counts and time spent fighting by level. Outdoor tracking and navigation pause in instances.

“5天满级” (Five Days to Max Level) is the name of a preset route. Actual leveling time varies with gear and pace.

See the [route settings guide][v416] and the [professions and gathering guide][v417].

### [What's new in v4.52.19][v419]

- **Horde Mining and Grinding** — At levels 10–14, leveling up between the two Durotar caves keeps your current destination. An optional mining area stays selected until the next stage. Choose **矿区 → 跟随主线** to return sooner.
- **Level 39** — With automatic guidance on, you get travel directions from Arathi Highlands or either Alterac cave. Once you reach the Badlands, the southwest cave is marked at (11, 79). With guidance off, only the route preview changes.
- **Maps and waypoints** — Switching mining areas updates the open map outdoors. In cities and instances the map stays put. Automatic guidance respects your personal waypoint and restores the route marker when you clear it.
- **Old markers** — Stopping navigation, taking a flight or filtering out the next target by level gap clears the old addon waypoint. The two optional Alterac caves now use north and east labels. Their coordinates are unchanged.

### [Horde Mining and Grinding guide][v418]

- **Horde Mining and Grinding** — On a Horde character, type `/il` and choose **路线 → 线路 → 部落采矿打怪线**. The 11 stages start in your race’s home zone. The original mining route and your saved route choice are unchanged.
- **Level milestones** — Alternate between the two Durotar caves at 10. Move to Boulder Lode Mine in the Barrens at 15, the Stonetalon spiders at 19, the area around Splintertree Post in Ashenvale at 24, the centaur cave in Thousand Needles at 29, and the troll cave in Arathi Highlands at 35. Both routes meet in the Badlands at 39 and reach Mount Hyjal at 56.
- **Optional stops** — Use **矿区** to visit the quilboar camp northeast of the Crossroads at 10–14, the southern Stonetalon cave at 19–23, or the north or east cave in Alterac Mountains at 35–38. Select **跟随主线** to resume the main route. Automatic navigation skips optional stops.
- **Navigation** — The arrow, map and mob list follow the selected area. Each mining stop remembers its own pinned mob. Waypoints lead to grinding or quest areas. Look for ore as you travel.

### Install or update

1. Close the game and download the latest [InfiniteLeveling.zip][package]. You can also find this file under **Assets** on the [latest release page][latest].
2. Extract the ZIP and copy the included `InfiniteLeveling` folder directly into `_forever_\Interface\AddOns\`. Keep the folder name as is. When updating, replace the existing addon folder.
3. Launch the game, enable the addon, and type `/il`. Open **路线** (Routes) to see your recommended target.

The installed file should be at `_forever_\Interface\AddOns\InfiniteLeveling\InfiniteLeveling.toc`.

## Screenshots

以下截图均来自无限服客户端，点击可查看原图。<br>
Captured in the Forever client. Select an image to view it at full size.

### 升级路线与推荐怪物 · Routes and suggested targets

<p align="center">
  <a href="docs/screenshots/routes.png"><img src="docs/screenshots/routes.png" width="640" alt="西部荒野路线与推荐怪物列表 / Westfall route and recommended mobs"></a>
</p>

| 全部地图 · Zone difficulty | 营地列表 · Camps and skinning |
| --- | --- |
| [![按角色等级标注地图难度 / Zones by difficulty](docs/screenshots/zones.png)](docs/screenshots/zones.png) | [![银松森林营地与剥皮要求 / Silverpine Forest camps and skinning requirements](docs/screenshots/camps.png)](docs/screenshots/camps.png) |

## Commands

| 命令 | 用途 | Action |
| --- | --- | --- |
| `/il` | 打开或关闭主面板 | Toggle the main panel |
| `/il hud` | 显示或隐藏升级追踪 | Toggle the leveling HUD |
| `/il routes` | 选择普通、采矿打怪、打钱或一命路线 | Choose a standard, mining, gold farming or Hardcore route |
| `/il optimal` | 恢复推荐路线 | Return to the recommended route |
| `/il run` · `/il stop` | 开始或停止导航 | Start or stop navigation |
| `/il learn` | 自动学习每只怪的经验 | Learn XP from recent kills |
| `/il skin` | 打开专业页并查看剥皮技能与可剥等级 | Open Professions and check skinning skill and eligible levels |
| `/il help` | 查看帮助 | Show help |

## 发布版本 / Publishing a release

维护者将正式版本标签 `v主版本.次版本.修订号` 推送到 GitHub 即可发布。标签应指向已测试、包含发布工作流的提交。以下以 `v4.52.14` 为例。

Maintainers can publish a stable release by pushing a `vMAJOR.MINOR.PATCH` tag on a tested commit that includes the release workflow. The example below uses `v4.52.14`.

```sh
git tag -a v4.52.14 -m "InfiniteLeveling 4.52.14"
git push origin v4.52.14
```

工作流只在安装包内更新 TOC 版本号。它会根据上一个版本以来的变化生成中英文摘要，校验版本包和固定下载包后再公开发布。在 Actions 中手动运行 **Release InfiniteLeveling** 只做测试和打包。

The workflow stamps the TOC inside the ZIP, generates a bilingual summary of changes since the previous version, and verifies both ZIPs before publishing. Running **Release InfiniteLeveling** manually in Actions only tests and builds the package.

可在提交说明末尾成对添加以下两行，补充面向玩家的具体变化。

Optionally add paired lines to a commit message to describe a change in both languages.

```text
Release-ZH: 经验槽现在显示升级还需的经验。
Release-EN: The XP bar now shows how much XP remains until the next level.
```

[package]: https://github.com/JovenCalme/InfiniteLeveling/releases/latest/download/InfiniteLeveling.zip
[latest]: https://github.com/JovenCalme/InfiniteLeveling/releases/latest
[v416]: https://github.com/JovenCalme/InfiniteLeveling/releases/tag/v4.52.16
[v417]: https://github.com/JovenCalme/InfiniteLeveling/releases/tag/v4.52.17
[v418]: https://github.com/JovenCalme/InfiniteLeveling/releases/tag/v4.52.18
[v419]: https://github.com/JovenCalme/InfiniteLeveling/releases/tag/v4.52.19
