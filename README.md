# InfiniteLeveling

**魔兽世界无限服 · 1–60 级刷怪升级助手**

**A level 1–60 grinding guide for World of Warcraft Forever**

[中文简介](#中文简介) · [English](#english) · [常用命令 / Commands](#commands)

## 中文简介

InfiniteLeveling 帮你决定下一站去哪刷、打哪种怪，以及还要打多久才能升级。它会根据最近的击杀经验和耗时更新预测，把剩余击杀数、预计用时和经验进度放在同一个追踪面板里。

- **选路线**　按阵营匹配「5天满级」路线。动态推荐会参考怪物等级、击杀效率和赶路时间，样本不足时仍可沿用预设路线。
- **找营地**　在世界地图上比较营地的等级、坐标、刷点和剥皮要求。点击营地即可查看方向指引，角色移动和战斗由你操作。
- **看进度**　追踪每小时经验、上一只怪的击杀耗时和双倍经验。主城祝福与屠龙者的咆哮显示剩余时间，未获得时图标为灰色。
- **回顾升级**　按等级查看击杀和用时记录。进入副本后，野外追踪与导航会自动暂停。

### 安装与使用

1. 关闭游戏，下载 [ZIP 压缩包](https://github.com/JovenCalme/InfiniteLeveling/archive/refs/heads/main.zip) 并解压。
2. 将包含 `InfiniteLeveling.toc` 的目录改名为 `InfiniteLeveling`，整个复制到 `_forever_\Interface\AddOns\`。保留 `Libs`、`Media` 和所有 Lua 文件。
3. 启动游戏并启用插件。输入 `/il` 打开面板，选择「路线」查看推荐目标。

适用于无限服客户端，当前界面为简体中文。「5天满级」是预设路线名称，实际用时取决于角色、装备和刷怪节奏。

## English

InfiniteLeveling helps you choose where to grind, which enemies to target, and when to expect your next level. The HUD uses recent kills to estimate how many enemies remain and how long the level will take.

- **Plan a route.** Start with a faction-specific 1–60 route. Dynamic recommendations factor in enemy levels, kill efficiency, and travel time. The preset route remains available when data is sparse.
- **Find a camp.** Compare levels, coordinates, spawn counts, and skinning requirements on the world map. Select a camp for directions. You control movement and combat.
- **Track each session.** See XP per hour, your last kill time, and rested XP. Timers show your faction's city buff and Rallying Cry of the Dragonslayer. Inactive buffs appear in gray.
- **Review each level.** Check past kill counts and time spent fighting. Outdoor tracking and navigation pause in instances.

### Installation

1. Close the game, [download the ZIP](https://github.com/JovenCalme/InfiniteLeveling/archive/refs/heads/main.zip), and extract it.
2. Rename the folder containing `InfiniteLeveling.toc` to `InfiniteLeveling`. Copy it into `_forever_\Interface\AddOns\` with `Libs`, `Media`, and all Lua files intact.
3. Launch the game, enable the addon, and type `/il`. Open the **路线** tab to see your recommended target.

The addon targets the Forever client. The in-game interface is currently in Simplified Chinese. “5天满级” (Five Days to Max Level) is the name of a preset route. Actual leveling time varies.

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
