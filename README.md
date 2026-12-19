# InfiniteLeveling

魔兽世界无限服 1–60 级刷怪升级助手 · A level 1–60 grinding guide for WoW Forever

**[下载插件 / Download v4.52.13 ZIP][package]** · [最新版本与更新说明 / Latest release notes][latest]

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

### 安装与更新

1. 退出游戏，下载 [InfiniteLeveling-4.52.13.zip][package]。在 [最新发布页][latest] 也可以找到安装包，请在 **Assets** 下选择 `InfiniteLeveling-版本号.zip`。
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

### Install or update

1. Close the game and download [InfiniteLeveling-4.52.13.zip][package]. You can also find the ZIP under **Assets** on the [latest release page][latest]. Choose `InfiniteLeveling-<version>.zip`.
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
| `/il optimal` | 恢复推荐路线 | Return to the recommended route |
| `/il run` · `/il stop` | 开始或停止导航 | Start or stop navigation |
| `/il learn` | 自动学习每只怪的经验 | Learn XP from recent kills |
| `/il skin` | 查看剥皮技能与可剥等级 | Check skinning skill and eligible levels |
| `/il help` | 查看帮助 | Show help |

[package]: https://github.com/JovenCalme/InfiniteLeveling/releases/download/v4.52.13/InfiniteLeveling-4.52.13.zip
[latest]: https://github.com/JovenCalme/InfiniteLeveling/releases/latest
