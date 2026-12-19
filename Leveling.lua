-- InfiniteLeveling / Leveling.lua
-- 1-60 升级计时记录 + 每次升级自动通报 + 全职业技能学习/升 Rank 提醒.
-- 路线与经验计算本身与职业无关;本模块按玩家实际职业给出对应提醒.
-- 数据保存在 ILDB.levelTimes(按"刚完成的等级"为 key,秒),跨角色独立.

local addonName, IL = ...

IL.Leveling = {}
local L = IL.Leveling

-- 本级"打怪用时"只累计真正打死怪的那几段战斗:
--   1) 只有"你(或宠物)对怪造成了伤害"才开始计时(被怪打/只是进战斗不算);
--   2) 击杀成功才把这段时间结算进本级;怪跑了/你逃了/放弃 = 这段时间丢弃.
-- 这样挂机、被偷袭、拉怪跑路都不会污染统计.
-- fightStart 是运行时变量(刻意不存档),强退/重载不会把离线时间算进来.
local fightStart = nil      -- 本次对怪造成伤害的第一击时刻
local fightGUID, fightName = nil, nil
local pendingElapsed, pendingUntil = nil, 0  -- 脱战后给紧随的 XP 事件一个短结算窗口
local inCombat = false      -- 仅用于界面显示"战斗中"

----------------------------------------------------------------------
-- 通用提醒(所有职业)
----------------------------------------------------------------------
local COMMON_TIPS = {
    [1]  = "找职业训练师学起始技能，把常用技能拖到快捷栏。",
    [10] = "*本职业核心机制解锁(宠物 / 姿态 / 变形 / 图腾 / 暗影等)，务必做对应任务。",
    [30] = "回城找训练师提升技能。",
    [40] = "*回城查看骑术和护甲训练。",
    [50] = "检查技能等级和武器熟练度。",
    [60] = "*检查天赋和技能，准备满级装备。",
}

local GENERIC_REMINDER = "10 级起记得分配天赋，回城时检查技能和装备。"

----------------------------------------------------------------------
-- 各职业技能提醒(经典旧世，私服以本服训练师实际可学为准)
----------------------------------------------------------------------
local CLASS_TIPS = {
    HUNTER = {
        [1]  = "新技能：追踪野兽(找训练师学)。自动射击/猛击已自带。",
        [4]  = "*学技能：毒蛇钉刺(1级)，雄鹿守护。去猎人训练师。",
        [6]  = "*学技能：奥术射击(1级)，猎人印记(1级)。这是主力输出技能。",
        [8]  = "*学技能：震荡射击(近身脱战用)。",
        [10] = "**宠物级！做驯兽任务:驯服野兽/召唤/解散/喂养/复活宠物 + 野兽训练。\n*学技能：鹰之守护(1级)，追踪人型生物。宠物=猎人一半伤害，务必完成！",
        [12] = "*学技能：翼钉，治疗宠物(1级)，干扰射击。",
        [14] = "*学技能：鹰眼，野兽之眼，恐吓野兽。",
        [16] = "*学技能：猎豹守护，灼烧陷阱，猫鼬撕咬。",
        [18] = "*学技能：多重射击(1级)，追踪亡灵。升级技能：鹰之守护，毒蛇钉刺。",
        [20] = "*学技能：蝰蛇守护，脱离，冰冻陷阱。升级技能：奥术射击，治疗宠物。",
        [22] = "升级技能：猎人印记。学技能：蝎刺。",
        [24] = "学技能：野兽知识，追踪隐藏。",
        [26] = "*学技能：急速射击，追踪元素。升级技能：毒蛇钉刺。",
        [28] = "学技能：冰霜陷阱。升级技能：奥术射击，鹰之守护，治疗宠物。",
        [30] = "*学技能：假死，雄鹿守护。升级技能：多重射击。假死必学。",
        [32] = "学技能：照明弹，追踪恶魔。",
        [34] = "学技能：爆炸陷阱(1级)。升级技能：毒蛇钉刺，脱离。",
        [36] = "学技能：毒蛇之刺。升级技能：奥术射击，治疗宠物。",
        [38] = "*升级技能：奥术射击，鹰之守护，毒蛇钉刺，翼钉，灼烧陷阱。",
        [40] = "**可穿锁甲！学技能：猎群守护，齐射，追踪巨人。升级技能：猎人印记。",
        [42] = "升级技能：多重射击，毒蛇钉刺。",
        [44] = "升级技能：奥术射击，治疗宠物，爆炸陷阱。",
        [46] = "学技能：雄鹿守护。升级技能：毒蛇之刺。",
        [48] = "升级技能：鹰之守护，脱离。",
        [50] = "*学技能：稳固射击，追踪龙类。升级技能：齐射，毒蛇钉刺。",
        [52] = "升级技能：奥术射击，治疗宠物。",
        [54] = "升级技能：多重射击，爆炸陷阱。",
        [56] = "升级技能：毒蛇之刺。",
        [58] = "升级技能：鹰之守护，猎人印记，毒蛇钉刺，齐射。",
        [60] = "*学技能：驱散射击，威慑。补满所有等级。",
    },
    WARRIOR = {
        [1]  = "学英勇打击，战斗姿态。",
        [4]  = "*学破甲攻击，坦克核心。",
        [6]  = "学撕裂。",
        [10] = "*学雷霆一击，防御姿态，想坦怪必学。",
        [12] = "学嘲讽，拉怪核心。",
        [20] = "*学旋风斩，狂暴姿态，检查武器技能(双手/双持)。",
        [30] = "检查斩杀/顺劈斩等级，武器技能跟上一级。",
        [40] = "*可穿板甲！买坐骑，补防御/战斗技能等级。",
    },
    MAGE = {
        [1]  = "火球术为起始输出技能。",
        [4]  = "*学寒冰箭(带减速)。",
        [6]  = "学冰甲术。",
        [8]  = "学火焰冲击(瞬发补刀)。",
        [10] = "*学冰霜新星(群体控制)。",
        [12] = "学变形术(变羊)。",
        [16] = "*学闪现术(保命/位移)。",
        [20] = "*查看暴风雪和奥术爆炸，按情况切换群刷。",
        [40] = "*传送门/传送技能与坐骑，检查法术等级。",
    },
    PRIEST = {
        [1]  = "学真言术:韧(耐力加成)。",
        [4]  = "*学暗言术:痛(持续伤害)。",
        [6]  = "学真言术:盾。",
        [8]  = "学渐隐术，恢复。",
        [10] = "*学心灵震爆，复活术。",
        [12] = "学心灵之火。",
        [40] = "*高级治疗/复活技能与坐骑，补法术等级。",
    },
    ROGUE = {
        [1]  = "检查匕首/剑类武器技能与起始技能。",
        [10] = "*武器技能(匕首/剑/锤)练上去，补连击点技能等级。",
        [20] = "*毒药/剔骨等新技能与等级(以本服训练师为准)。",
        [40] = "*买坐骑，检查武器与毒药技能。",
    },
    PALADIN = {
        [1]  = "学祝福/圣印等起始技能。",
        [10] = "*祝福/圣印/审判等级补齐，检查武器技能。",
        [20] = "学清洁术/神圣盾等新技能(以本服训练师为准)。",
        [40] = "*可穿板甲！买坐骑，补技能等级。",
    },
    SHAMAN = {
        [1]  = "学闪电箭，治疗波等起始技能。",
        [10] = "*图腾/闪电箭/治疗波等级补齐，检查武器技能。",
        [20] = "学新图腾与闪电链(以本服训练师为准)。",
        [40] = "*可穿锁甲！买坐骑，补技能等级。",
    },
    WARLOCK = {
        [1]  = "学暗影箭，腐蚀术等起始技能。",
        [10] = "*宠物技能(小鬼/虚空行者)训练，暗影箭/腐蚀术等级。",
        [20] = "检查痛苦/恶魔系新技能与宠物技能(以本服训练师为准)。",
        [40] = "*买坐骑，补法术与宠物技能等级。",
    },
    DRUID = {
        [1]  = "学愤怒/月火术等起始技能。",
        [10] = "*熊形态任务务必做(变熊坦怪，血厚)。",
        [16] = "*猫形态任务(变猫输出/潜行)，以任务实际可接为准。",
        [20] = "*旅行形态(户外加速)，补法术等级。",
        [40] = "*买坐骑，补治疗/输出法术等级。",
    },
}

local CLASS_NAMES = {
    WARRIOR="战士", MAGE="法师", PRIEST="牧师", ROGUE="潜行者", PALADIN="圣骑士",
    SHAMAN="萨满祭司", WARLOCK="术士", DRUID="德鲁伊", HUNTER="猎人",
}

local function GetPlayerClass()
    local localized, english = UnitClass("player")
    english = (english or ""):upper()
    return english, localized or CLASS_NAMES[english] or "玩家"
end

----------------------------------------------------------------------
-- 数据存取
----------------------------------------------------------------------
local function EnsureDB()
    if type(ILDB) ~= "table" then ILDB = {} end
    if type(ILDB.levelTimes) ~= "table" then ILDB.levelTimes = {} end
    if ILDB.announce == nil then ILDB.announce = true end
    -- activeSecs:本级累计的"战斗中"秒数(只统计打怪消耗的时间)
    if type(ILDB.activeSecs) ~= "number" or ILDB.activeSecs < 0 then
        ILDB.activeSecs = 0
    end
    if type(ILDB.levelStart) ~= "number" or ILDB.levelStart <= 0 then
        ILDB.levelStart = time()
    end
end

-- 前向声明:OnLogin 里进战斗那条分支会先用到 Now(),定义在它下面
local Now

-- 登录/重载:不恢复未结算的战斗段(避免把离线时间算进来)
function L.OnLogin()
    EnsureDB()
    local now = time()
    if now - ILDB.levelStart > 86400 then
        ILDB.levelStart = now
    end
    fightStart, fightGUID, fightName = nil, nil, nil
    pendingElapsed, pendingUntil = nil, 0
    inCombat = (UnitAffectingCombat and UnitAffectingCombat("player")) and true or false
    if inCombat and IL.skipEvents and IL.skipEvents["COMBAT_LOG_EVENT_UNFILTERED"] then
        fightStart = Now()
    end
end

Now = function()
    return (GetTime and GetTime()) or time() or 0
end

-- 进入战斗(只记录状态,不开始计时:还没打伤害不算)
function L.OnCombatEnter()
    EnsureDB()
    inCombat = true
    pendingElapsed, pendingUntil = nil, 0
    -- 本客户端默认禁用战斗日志:没有"造成伤害"可用,退化成"进入战斗就开始计时".
    -- 口径比精确计时略宽(含跑位),但至少能统计用时;脱战没击杀仍然作废.
    if IL.skipEvents and IL.skipEvents["COMBAT_LOG_EVENT_UNFILTERED"] then
        L.OnDamage()
    end
end

-- 离开战斗:保留 0.75 秒结算窗口,容纳 XP 晚于 REGEN_ENABLED 的事件顺序.
function L.OnCombatLeave()
    EnsureDB()
    inCombat = false
    if fightStart then
        local d = Now() - fightStart
        if d >= 0 and d <= 3600 then pendingElapsed, pendingUntil = d, Now() + 0.75 end
    end
    fightStart = nil
end

-- 你对怪造成了伤害(主入口用 COMBAT_LOG 调):第一击才开始计时
function L.OnDamage(guid, name)
    EnsureDB()
    if not fightStart then
        fightStart = Now()
        fightGUID, fightName = guid, name
    end
    pendingElapsed, pendingUntil = nil, 0
    inCombat = true
end

-- 本次战斗已进行的秒数(没有在打返回 nil)
function L.GetFightElapsed()
    if fightStart then
        local d = Now() - fightStart
        if d < 0 or d > 3600 then return nil end
        return d
    end
    if pendingElapsed and Now() <= pendingUntil then return pendingElapsed end
    pendingElapsed, pendingUntil = nil, 0
    return nil
end

-- 击杀成功:结算并返回 用时, 伤害目标GUID, 伤害目标名.
-- 默认无战斗日志时,连续战斗中的下一杀从下一只怪重新起计.
function L.OnKill()
    EnsureDB()
    local d = L.GetFightElapsed()
    local guid, name = fightGUID, fightName
    fightStart, fightGUID, fightName = nil, nil, nil
    pendingElapsed, pendingUntil = nil, 0
    if d then ILDB.activeSecs = (ILDB.activeSecs or 0) + d end
    if inCombat and IL.skipEvents and IL.skipEvents["COMBAT_LOG_EVENT_UNFILTERED"] then
        fightStart = Now()
    end
    return d, guid, name
end

-- 退出游戏前结算(只有确实击杀了才会计入,这里不补)
function L.OnLogout()
    -- 未击杀的战斗段不结算;已结算的都写进 activeSecs 了
end

-- 当前是否正在计时(已对怪造成伤害且还没结算)
function L.IsTiming()
    return L.GetFightElapsed() ~= nil
end

function L.InCombat()
    return inCombat
end

-- 本级已用秒数(已结算 + 正在打的那一段,用于界面实时显示)
function L.GetElapsed()
    EnsureDB()
    local d = L.GetFightElapsed() or 0
    return (ILDB.activeSecs or 0) + d
end

-- 只返回已结算(确定打死过怪)的秒数,记录/分享用这个
function L.GetCommitted()
    EnsureDB()
    return ILDB.activeSecs or 0
end

-- 某级耗时(秒);未记录返回 nil
function L.GetLevelTime(level)
    EnsureDB()
    local v = ILDB.levelTimes[tonumber(level) or -1]
    return (type(v) == "number" and v > 0) and v or nil
end

function L.FormatDuration(sec)
    sec = floor(tonumber(sec) or 0)
    if sec < 0 then sec = 0 end
    local h = floor(sec / 3600)
    local m = floor((sec % 3600) / 60)
    local s = sec % 60
    if h > 0 then return string.format("%d小时%d分%d秒", h, m, s) end
    if m > 0 then return string.format("%d分%d秒", m, s) end
    return string.format("%d秒", s)
end

-- 按当前职业取该等级的技能提醒(classToken 可选,默认当前角色职业)
function L.GetSkillTip(level, classToken)
    level = tonumber(level) or 0
    local token = (classToken or select(1, GetPlayerClass()) or ""):upper()
    local tips = {}
    local classTable = CLASS_TIPS[token]
    if classTable and classTable[level] then tinsert(tips, classTable[level]) end
    local common = COMMON_TIPS[level]
    if common then tinsert(tips, common) end
    if level >= 10 and level < 60 then
        tinsert(tips, "*加天赋点(10 级起每级 1 点).")
    end
    if #tips == 0 then
        tinsert(tips, "暂无特别提醒,继续刷怪;进城时顺路找训练师看看有无新技能.")
    end
    return table.concat(tips, "\n")
end

----------------------------------------------------------------------
-- 大字通报窗口(自绘,不依赖任何第三方插件)
----------------------------------------------------------------------
local alertFrame, alertTimer

local function EnsureAlertFrame()
    if alertFrame then return end
    alertFrame = CreateFrame("Frame", "IL_LevelUpAlert", UIParent)
    alertFrame:SetFrameStrata("DIALOG")
    alertFrame:SetToplevel(true)
    alertFrame:SetSize(354, 120)
    local offset = math.min(340, math.max(0, UIParent:GetWidth() / 2 - 190))
    alertFrame:SetPoint("TOP", offset, -78)
    alertFrame:SetMovable(true)
    alertFrame:EnableMouse(true)
    IL.BindWindowPosition(alertFrame, "levelAlertPos")

    local T = IL.Theme
    local bg = alertFrame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    IL.ThemeSurface(bg, "header")
    local gold = alertFrame:CreateTexture(nil, "ARTWORK")
    gold:SetPoint("TOPLEFT")
    gold:SetPoint("TOPRIGHT")
    gold:SetHeight(2)
    IL.ThemeSurface(gold, "progress")
    local function Text(key, size, color, x, y, width)
        local f = IL.Text(alertFrame, size)
        f:SetPoint("TOPLEFT", x, -y)
        f:SetWidth(width)
        f:SetJustifyH("CENTER")
        f:SetWordWrap(true)
        IL.ThemeText(f, color == T.accent and "muted" or "ink")
        alertFrame[key] = f
    end
    Text("level", 21, T.gold, 26, 11, 302)
    local keys = {"time", "kills", "average"}
    for i, label in ipairs({"战斗用时", "击杀数", "平均每只"}) do
        local x = 6 + (i-1)*114
        Text(keys[i], 14, T.title, x, 44, 114)
        Text(keys[i].."Label", 11, T.accent, x, 65, 114)
        alertFrame[keys[i].."Label"]:SetText(label)
    end
    local line = alertFrame:CreateTexture(nil, "ARTWORK")
    line:SetPoint("TOPLEFT", 14, -87)
    line:SetSize(326, 1)
    IL.ThemeSurface(line, "tint")
    Text("skill", 12, T.text, 14, 98, 326)

    local close = IL.CloseButton(alertFrame)
    close:SetSize(22, 22)
    close:SetPoint("TOPRIGHT", -2, -2)
    close:SetScript("OnClick", function() alertFrame:Hide() end)

    alertFrame:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" then self:Hide() end
    end)
    alertFrame:Hide()
end

-- 弹大字通报:level 新等级, elapsed 刚完成那一级的耗时(秒), tip 技能提醒
-- kills 可选:那一级杀了多少只怪(来自荣耀记录)
-- recall 可选:true 表示是"回忆查看",标题与自动隐藏时间不同
local function HasUnspentTalents()
    local check = C_ClassTalents and C_ClassTalents.HasUnspentTalentPoints
    if not check then return nil end
    local ok, value = pcall(check)
    if ok and not (issecretvalue and issecretvalue(value)) and type(value) == "boolean" then
        return value
    end
end

local function FillAlert(level, elapsed, tip, kills, recall)
    EnsureAlertFrame()

    local title = recall and "升级回顾" or (level == 60 and "已满级" or "达到")
    alertFrame.level:SetText(string.format("%s  %d 级", title, level))
    local sec = tonumber(elapsed) or 0
    local count = tonumber(kills) or 0
    local duration = sec > 0 and string.format("%d:%02d", floor(sec/60), floor(sec%60)) or "--"
    if sec >= 3600 then
        duration = string.format("%d:%02d:%02d", floor(sec/3600), floor(sec/60)%60, floor(sec%60))
    end
    alertFrame.time:SetText(duration)
    alertFrame.kills:SetText(kills ~= nil and tostring(count) or "--")
    local avg = count > 0 and sec/count or 0
    local average = avg >= 60 and string.format("%d:%02d", floor(avg/60), floor(avg%60))
        or (avg > 0 and string.format("%.1f 秒", avg) or "--")
    alertFrame.average:SetText(average)

    -- 弹窗只保留一条提醒，完整职业说明仍可通过 /il skills 查看。
    local first = (tip or L.GetSkillTip(level)):match("[^\n]+") or ""
    first = first:gsub("^%*+", ""):gsub("升 Rank", "升级技能"):gsub(" Rank", "等级")
    local unspent
    if not recall and level >= 10 then unspent = HasUnspentTalents() end
    if first:find("^加天赋点") then
        first = (recall or unspent) and "分配天赋点" or "回城时查看可学技能"
    end
    if first:find("^暂无特别提醒") then first = "回城时可向训练师学习技能" end
    if first:find("^宠物级") then first = "找猎人训练师接取驯兽任务" end
    if level == 60 then first = "准备满级装备" end
    if unspent and not first:find("天赋", 1, true) then first = first .. " · 有未分配天赋" end
    first = first:gsub("技能:", "技能："):gsub(",", "，"):gsub("%.$", "")
    alertFrame.skill:SetText(IL.Clean(first))
    alertFrame:Show()
    alertFrame:SetHeight(110 + math.max(14, alertFrame.skill:GetStringHeight()))
    IL.FadeIn(alertFrame)

    if alertTimer then alertTimer:Cancel() end
    alertTimer = C_Timer.NewTimer(recall and 20 or 8, function()
        alertFrame:Hide()
        alertTimer = nil
    end)
end

function L.Announce(level, elapsed, tip, prev)
    EnsureDB()
    if ILDB.announce == false then return end
    local kills = (prev and IL.Records and IL.Records.GetKills) and IL.Records.GetKills(prev) or nil
    FillAlert(level, elapsed, tip, kills, false)

    print(string.format("|cffcca154[升级] %d 级  战斗 %s|r", level, L.FormatDuration(elapsed)))
end

-- 回忆:重看某一级(level = 已完成的那一级,1-59)的升级弹框
function L.Recall(level)
    EnsureDB()
    level = tonumber(level) or 0
    if level < 1 or level > 59 then
        print("[纯打怪升级] 用法:/il recall <1-59>,查看那一级完成时的升级弹框")
        return
    end
    local r = IL.Records and IL.Records.GetLevel and IL.Records.GetLevel(level) or nil
    local secs = (r and r.secs) or L.GetLevelTime(level) or 0
    local tip = (r and r.tip) or L.GetSkillTip(level + 1)
    local kills = r and r.kills or nil
    if secs <= 0 and not kills then
        print(string.format("[纯打怪升级] 还没有 %d 级的记录(打完这一级会自动保存).", level))
        return
    end
    FillAlert(level + 1, secs, tip, kills, true)
end

----------------------------------------------------------------------
-- 升级事件处理:记录刚完成等级的耗时,然后立即通报
----------------------------------------------------------------------
function L.PauseForInstance()
    fightStart, fightGUID, fightName = nil, nil, nil
    pendingElapsed, pendingUntil, inCombat = nil, 0, false
    if alertTimer then alertTimer:Cancel(); alertTimer=nil end
    if alertFrame then alertFrame:Hide() end
end

-- 副本升级只封存已有的野外进度，不补副本击杀、空白等级、通报或截图。
function L.ResumeAfterInstance(level, previous)
    EnsureDB()
    if previous and level and level>previous then
        local elapsed=ILDB.activeSecs or 0
        local cur=ILDB.records and ILDB.records.cur
        if elapsed>0 then ILDB.levelTimes[previous]=elapsed end
        if IL.Records and (elapsed>0 or cur and cur.lv==previous and (cur.kills or 0)>0) then
            IL.Records.OnLevelUp(level,previous,elapsed,nil,true)
        end
        ILDB.activeSecs,ILDB.levelStart,ILDB.lastLevel=0,time(),level
    end
    L.OnLogin()
end

function L.OnLevelUp(newLevel)
    EnsureDB()
    -- 升级的最后一击通常还没结算(事件顺序不一定),先结算当前这一段
    L.OnKill()
    local elapsed = ILDB.activeSecs or 0
    local prev = tonumber(newLevel) - 1

    -- 只记录 1->2 ... 59->60;刚完成的是 prev 级
    if prev >= 1 and prev <= 59 and elapsed > 0 then
        ILDB.levelTimes[prev] = elapsed
    end

    local tip = L.GetSkillTip(newLevel)
    -- 先把这一级写进荣耀记录(含截图),再弹通报,通报里就能显示击杀数
    if IL.Records and IL.Records.OnLevelUp then
        local ok, err = pcall(IL.Records.OnLevelUp, newLevel, prev, elapsed, tip)
        if not ok then IL.Records.LastError = tostring(err) end
    end

    -- 新的一级从 0 重新累计战斗时间
    ILDB.activeSecs = 0
    ILDB.levelStart = time()
    ILDB.lastLevel = newLevel
    fightStart, fightGUID, fightName = nil, nil, nil
    pendingElapsed, pendingUntil = nil, 0
    inCombat = (UnitAffectingCombat and UnitAffectingCombat("player")) and true or false
    if inCombat and IL.skipEvents and IL.skipEvents["COMBAT_LOG_EVENT_UNFILTERED"] then
        fightStart = Now()
    end

    L.Announce(newLevel, elapsed, tip, prev)

    if IL.UI and IL.UI.Refresh then IL.UI.Refresh() end
    if IL.HUD and IL.HUD.Refresh then IL.HUD.Refresh() end
end

----------------------------------------------------------------------
-- 命令输出
----------------------------------------------------------------------
function L.PrintTimes()
    EnsureDB()
    print("|cff8fbad1[纯打怪升级]|r ==== 1-60 打怪用时记录(只算打死怪的时长)====")
    local filled, total = 0, 0
    for lv = 1, 59 do
        local t = L.GetLevelTime(lv)
        if t then
            filled = filled + 1
            total = total + t
            local rec = IL.Records and IL.Records.GetLevel and IL.Records.GetLevel(lv) or nil
            local ktxt = ""
            if rec and (tonumber(rec.kills) or 0) > 0 then
                ktxt = string.format("  %d 只 / 平均 %.1f 秒", rec.kills, t / rec.kills)
            end
            print(string.format("  %2d -> %2d 级:%s%s", lv, lv + 1, L.FormatDuration(t), ktxt))
        end
    end
    if filled == 0 then
        print("  暂无记录.每次升级后会自动保存本级打怪(战斗)用时.")
    else
        print(string.format("|cffcca154  已完成 %d 级,累计 %s,平均 %s/级|r",
            filled, L.FormatDuration(total), L.FormatDuration(total / filled)))
    end
end

function L.PrintSkills(level)
    level = tonumber(level) or (IL.PlayerLevel and IL.PlayerLevel())
        or (IL.APINum and IL.APINum(UnitLevel, "player")) or 1
    local _, classLocal = GetPlayerClass()
    print(string.format("|cffcca154[纯打怪升级] %s %d 级技能提醒:|r", classLocal, level))
    print("  " .. (L.GetSkillTip(level):gsub("\n", "\n  ")))
    print("  " .. GENERIC_REMINDER)
end

function L.ToggleAnnounce()
    EnsureDB()
    ILDB.announce = not ILDB.announce
    print("[纯打怪升级] 升级自动通报:" .. (ILDB.announce and "开启" or "关闭"))
    return ILDB.announce
end
