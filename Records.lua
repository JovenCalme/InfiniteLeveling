-- InfiniteLeveling / Records.lua
-- 升级荣耀记录(1-60 每级):打死多少只怪 / 打怪用时 / 得到多少经验 / 完成时间 /
-- 该级技能提醒 / 升级瞬间的截图文件名.
--
-- 存档说明(v4.42.0 起改为角色级):
--   记录写在**角色级 SavedVariables** ILDB.records 里,由主插件 TOC 声明:
--     ## SavedVariablesPerCharacter: ILDB -> WTF\Account\<账号>\<服务器>\<角色>\SavedVariables\InfiniteLeveling.lua
--   客户端按角色文件夹天然隔离,每个角色登录只读写自己那份,不再自己拼 name-realm key.
--   旧版(v4.5.2~4.41)放在账号级 ILRDB.chars[name-realm]:私服 GetRealmName() 返回空串、
--   多个同名小号会撞进同一个 key,导致所有角色的记录混成一份(v4.42 之前的老问题).
--   升级时把老账号档里"当前角色"那一份一次性搬进 ILDB.records,以后各写各的.
--   存档文件在 WTF 目录里,不在插件目录,所以以后把 AddOns\InfiniteLeveling 整个删掉换新版,
--   记录依然不会丢(只有删 WTF 才会丢).
--
-- 计时口径(与 Leveling.lua 一致):
--   只有"你对怪造成伤害"才开始计时,并且只有**打死**才把这段时间结算进本级;
--   怪跑了 / 你逃了都不算.挂机时间永远不会被算进去.

local addonName, IL = ...

IL.Records = {}
local R = IL.Records

local MAX_LEVEL = 60
local SHOT_DIR = "World of Warcraft\\_forever_\\Screenshots"

-- 颜色:直接用全插件共用的暗黑主题,不再拷贝一份旧色值
local CL = IL.Theme

-- ============================================================
-- 存档
-- ============================================================
-- 老账号档是多个角色混在同一份里的(私服 name-realm 撞键),不能整份搬进当前角色.
-- Leveling.OnLevelUp 把同一个 elapsed 同时写进 ILDB.levelTimes[prev] 和 rec.secs,
-- 所以"耗时对得上"的那条就是本角色打出来的;对不上的留在原档里,不乱认领.
local function IsMyLevel(lv, secs)
    if type(secs) ~= "number" then return false end
    local t = nil
    if IL.Leveling and IL.Leveling.GetLevelTime then
        t = IL.Leveling.GetLevelTime(lv)
    elseif type(ILDB) == "table" and type(ILDB.levelTimes) == "table" then
        t = ILDB.levelTimes[tonumber(lv) or -1]
    end
    return type(t) == "number" and math.abs(t - secs) < 0.5
end

-- 本角色有没有可用的 levelTimes 凭据(老档认领靠它区分同名小号).
local function HasOwnTimes()
    if type(ILDB) ~= "table" or type(ILDB.levelTimes) ~= "table" then return false end
    for _, v in pairs(ILDB.levelTimes) do
        if type(v) == "number" and v > 0 then return true end
    end
    return false
end

-- 只有 R.Init 从 levelTimes 补出来的占位级(migrated=true 且没击杀数)才允许被老档回填,
-- 真正在本级打过怪的记录绝不覆盖.
local function IsPlaceholder(rec)
    return type(rec) == "table" and rec.migrated == true and (tonumber(rec.kills) or 0) == 0
end

-- checkOwner=true 用于账号级混合档:只认耗时对得上的级.角色自己文件里的老结构直接全收.
-- fullFallback 仅在 realm 非空(不可能撞 key)时启用,空 realm 私服绝不开,否则会把混合档写进角色文件.
local function MergeOneChar(c, oldChar, checkOwner, fullFallback)
    if type(oldChar) ~= "table" then return end
    if type(oldChar.levels) == "table" then
        if type(c.levels) ~= "table" then c.levels = {} end
        for lv, rec in pairs(oldChar.levels) do
            local slot = c.levels[lv]
            if (slot == nil or IsPlaceholder(slot)) and type(rec) == "table"
               and (not checkOwner or fullFallback or IsMyLevel(lv, rec.secs)) then
                c.levels[lv] = rec
            end
        end
    end
    -- oldChar.cur 属于"最后登录的那个角色",无法可靠归属;让 EnsureChar 按当前级数重建.
end

local function CharKey()
    local name = (UnitName and UnitName("player")) or "?"
    local realm = (GetRealmName and GetRealmName()) or "?"
    return name .. "-" .. realm
end

-- 当前角色的记录存档:角色级 ILDB.records(客户端按角色分文件,互不干扰).
-- 首次使用时把旧账号级 ILRDB.chars 里"属于当前角色"的那一份搬进来.
local function Store()
    if type(_G.ILDB) ~= "table" then _G.ILDB = {} end   -- TOC 声明的角色级 SavedVariables
    local c = ILDB.records
    if type(c) ~= "table" then c = {}; ILDB.records = c end
    if type(c.levels) ~= "table" then c.levels = {} end
    R.PerCharacter = true

    if c.__migrated ~= true then
        local key = CharKey()
        local realm = (GetRealmName and GetRealmName()) or ""
        local hasTimes = HasOwnTimes()
        -- 整份认领只在 realm 非空(同账号不可能同名撞 key)且无耗时凭据时才安全.
        -- 空 realm 的私服必须靠耗时严格认领:同名小号撞在一份混合档里,整份搬会重新串档.
        local fullFallback = (not hasTimes) and realm ~= ""
        -- 空 realm 又没有任何凭据时什么都不认领,也不置迁移标记,等以后本角色打出
        -- levelTimes 再严格重迁;老档原样留在账号文件里,不会被删.
        if hasTimes or fullFallback then
            -- 旧账号级存档(v4.5.2~4.41):多角色混在一份里,认领当前角色耗时对得上的级.
            if type(ILRDB) == "table" and type(ILRDB.chars) == "table" then
                MergeOneChar(c, ILRDB.chars[key], true, fullFallback)
                if c.shot == nil then c.shot = ILRDB.shot end
            end
            -- 部署脚本暂存(同样可能混了多角色):也按耗时认领.
            if type(_G.ILRDB_LEGACY) == "table" then
                if type(_G.ILRDB_LEGACY.chars) == "table" then
                    MergeOneChar(c, _G.ILRDB_LEGACY.chars[key], true, fullFallback)
                end
                if c.shot == nil then c.shot = _G.ILRDB_LEGACY.shot end
            end
            c.__migrated = true
        end
        -- 更早的角色自己文件里的 ILDB.records.chars:本角色专属,不受撞 key 影响,直接全收.
        if type(c.chars) == "table" then
            MergeOneChar(c, c.chars[key])
            c.chars = nil
        end
    end
    if c.shot == nil then c.shot = true end      -- 升级自动截图
    if c.version == nil then c.version = 1 end
    return c
end

-- keepCur=true 用于"刚升级"的瞬间:此时 UnitLevel 已经是新等级,
-- 但 cur 里装的是刚打完那一级的击杀数,绝不能按新等级重置掉.
local function EnsureChar(keepCur)
    -- 升级事件交错期间,界面刷新可能先看到新 UnitLevel;此时必须保留刚打完的一级.
    if IL._levelTransition then keepCur = true end
    local c = Store()   -- 角色级存档,当前角色这一份(不再按 name-realm 拼 key)
    local key = CharKey()

    local localizedClass, classFile = UnitClass("player")
    local raceName, raceFile = UnitRace("player")
    c.name = (UnitName and UnitName("player")) or key
    c.classFile = classFile or c.classFile
    c.class = localizedClass or c.class
    c.race = raceName or c.race
    c.raceFile = raceFile or c.raceFile
    c.faction = (IL.DB and IL.DB.faction) or c.faction
    c.lastSeen = time and time() or 0

    local lv = (IL.PlayerLevel and IL.PlayerLevel())
        or (IL.APINum and IL.APINum(UnitLevel, "player")) or nil
    if not lv then
        -- 保护数值不可读时保留已有当前级,绝不能用默认 1 级覆盖.
        if type(c.cur) ~= "table" then
            c.cur = { lv = 0, kills = 0, xp = 0, mobs = {}, startedAt = (time and time()) or 0 }
        end
        return c, key
    end
    if not keepCur and (type(c.cur) ~= "table" or c.cur.lv ~= lv) then
        -- 换角色 / 升级后第一次进来:按当前等级重开一份"这一级"的计数
        c.cur = {
            lv = lv, kills = 0, xp = 0, mobs = {},
            startedAt = (time and time()) or 0,
        }
    end
    if type(c.cur) ~= "table" then
        c.cur = { lv = lv, kills = 0, xp = 0, mobs = {}, startedAt = (time and time()) or 0 }
    end
    if type(c.cur.mobs) ~= "table" then c.cur.mobs = {} end
    return c, key
end

-- ============================================================
-- 初始化
-- ============================================================
function R.Init()
    local c = EnsureChar()
    -- 老数据迁移:把 Leveling 的 levelTimes 合进来(没有击杀数,只能补时长)
    if IL.Leveling and IL.Leveling.GetLevelTime then
        for lv = 1, 59 do
            local t = IL.Leveling.GetLevelTime(lv)
            if t and t > 0 then
                local rec = c.levels[lv]
                if type(rec) ~= "table" then
                    c.levels[lv] = { secs = t, kills = 0, at = 0, migrated = true }
                elseif (not rec.secs or rec.secs <= 0) then
                    rec.secs = t
                end
            end
        end
    end
    R.EnsureShotBinding()
    return c
end

function R.OnLogin()
    R.Init()
end

-- ============================================================
-- 记录(由主入口在击杀 / 升级时调用)
-- ============================================================
-- baseXP:本次基础经验  dXP:本次实际增加的经验  secs:本只怪耗时(可空)
function R.OnKill(baseXP, dXP, secs, mobName, forLevel)
    local nowLevel = (IL.PlayerLevel and IL.PlayerLevel())
        or (IL.APINum and IL.APINum(UnitLevel, "player")) or nil
    local keepCur = forLevel ~= nil and nowLevel ~= nil and nowLevel ~= forLevel
    local c = EnsureChar(keepCur)
    local cur = c.cur
    cur.kills = (cur.kills or 0) + 1
    cur.xp = (cur.xp or 0) + (tonumber(dXP) or 0)

    local mob = mobName
    if issecretvalue and issecretvalue(mob) then mob = nil end
    if type(mob) ~= "string" or mob == "" then
        if UnitName then mob = UnitName("target") end
        if issecretvalue and issecretvalue(mob) then mob = nil end
    end
    if type(mob) ~= "string" or mob == "" then mob = "未知怪" end
    if type(cur.mobs) ~= "table" then cur.mobs = {} end
    cur.mobs[mob] = (cur.mobs[mob] or 0) + 1

    -- 每只耗时累计,方便算真实平均
    if tonumber(secs) then
        cur.secsSum = (cur.secsSum or 0) + tonumber(secs)
        cur.secsN = (cur.secsN or 0) + 1
    end
end

-- prev:刚完成的那一级(1-59)  elapsed:该级打怪总用时(秒)
function R.OnLevelUp(newLevel, prev, elapsed, tip, silent)
    -- 注意:此刻 UnitLevel 已经是新等级,必须保留 cur(刚打完那一级的击杀数)
    local c = EnsureChar(true)
    prev = tonumber(prev) or ((tonumber(newLevel) or 1) - 1)
    newLevel = tonumber(newLevel) or (prev + 1)
    if prev < 1 then return end

    local cur = c.cur or {}
    R.lastArchive = { curLv = cur.lv, prev = prev, kills = cur.kills }
    local rec = c.levels[prev]
    if type(rec) ~= "table" then rec = {} end

    rec.lv = prev
    rec.toLv = prev + 1
    rec.kills = (cur.lv == prev and (cur.kills or 0)) or rec.kills or 0
    rec.xp = (cur.lv == prev and (cur.xp or 0)) or rec.xp or 0
    rec.mobs = (cur.lv == prev and cur.mobs) or rec.mobs or {}
    rec.secs = (tonumber(elapsed) and tonumber(elapsed) > 0) and tonumber(elapsed) or (rec.secs or 0)
    rec.avg = (rec.kills > 0 and rec.secs > 0) and (rec.secs / rec.kills) or nil
    rec.at = (time and time()) or 0
    rec.tip = tip or rec.tip

    -- 升级自动截图(PRINTSCREEN 会被绑成游戏截图键;文件名带时间戳可推算)
    if not silent and Store().shot ~= false then
        local shot = R.TakeShot()
        if shot then rec.shot = shot end
    end

    c.levels[prev] = rec
    c.lastLevel = newLevel
    c.cur = {
        lv = newLevel, kills = 0, xp = 0, mobs = {},
        startedAt = (time and time()) or 0,
    }
    return rec
end

-- ============================================================
-- 读取
-- ============================================================
function R.GetLevel(lv)
    local c = EnsureChar()
    return c.levels[tonumber(lv) or -1]
end

function R.GetKills(lv)
    local r = R.GetLevel(lv)
    return r and tonumber(r.kills) or nil
end

function R.GetCurrent()
    local c = EnsureChar()
    return c.cur
end

function R.GetChar()
    return EnsureChar()
end

function R.IsShotEnabled()
    return Store().shot ~= false
end

function R.SetShotEnabled(on)
    local db = Store()
    db.shot = on and true or false
    print("[纯打怪升级] 升级自动截图:" .. (db.shot and "开启" or "关闭"))
    return db.shot
end

-- 汇总:已记录级数 / 总击杀 / 总用时 / 总经验 / 平均 / 最快最慢
function R.Summary()
    local c = EnsureChar()
    local sum = { levels = 0, kills = 0, secs = 0, xp = 0, fastest = nil, slowest = nil }
    for lv = 1, 59 do
        local r = c.levels[lv]
        if type(r) == "table" then
            local has = (tonumber(r.kills) or 0) > 0 or (tonumber(r.secs) or 0) > 0
            if has then
                sum.levels = sum.levels + 1
                sum.kills = sum.kills + (tonumber(r.kills) or 0)
                sum.secs = sum.secs + (tonumber(r.secs) or 0)
                sum.xp = sum.xp + (tonumber(r.xp) or 0)
                if (tonumber(r.secs) or 0) > 0 then
                    if not sum.fastest or r.secs < sum.fastest.secs then
                        sum.fastest = { lv = lv, secs = r.secs, kills = r.kills }
                    end
                    if not sum.slowest or r.secs > sum.slowest.secs then
                        sum.slowest = { lv = lv, secs = r.secs, kills = r.kills }
                    end
                end
            end
        end
    end
    if sum.levels > 0 then
        sum.avgSecs = sum.secs / sum.levels
        sum.avgKills = sum.kills / sum.levels
    end
    -- 正在进行的这一级
    local cur = c.cur
    sum.curLv, sum.curKills, sum.curXp = cur.lv, cur.kills or 0, cur.xp or 0
    sum.totalKills = sum.kills + (cur.kills or 0)
    sum.totalXp = sum.xp + (cur.xp or 0)
    return sum
end

function R.FormatShort(sec)
    sec = math.floor(tonumber(sec) or 0)
    if sec <= 0 then return "--" end
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    if h > 0 then return string.format("%d时%d分", h, m) end
    if m > 0 then return string.format("%d分%d秒", m, s) end
    return string.format("%d秒", s)
end

-- 某级打了哪些怪(按数量排序,取前 n)
function R.TopMobs(rec, n)
    n = n or 3
    if type(rec) ~= "table" or type(rec.mobs) ~= "table" then return "" end
    local arr = {}
    for name, cnt in pairs(rec.mobs) do arr[#arr + 1] = { name = name, n = cnt } end
    table.sort(arr, function(a, b) return a.n > b.n end)
    local out = {}
    for i = 1, math.min(n, #arr) do
        out[#out + 1] = string.format("%s x%d", arr[i].name, arr[i].n)
    end
    return table.concat(out, ", ")
end

-- ============================================================
-- 截图
-- ============================================================
function R.EnsureShotBinding()
    if not (SetBinding and GetBindingAction and BINDING_NAME_SCREENSHOT) then return end
    -- SetBinding 是受保护操作:战斗中调用会弹"只对暴雪的UI开放".
    -- 战斗中先记一笔,脱战(PLAYER_REGEN_ENABLED)再补设,别永久不绑.
    if type(InCombatLockdown) == "function" then
        local okC, locked = pcall(InCombatLockdown)
        -- 读不到也按"战斗中"处理:SetBinding 在锁定期间调用就是一次弹窗
        if not okC or locked then
            R._shotBindPending = true
            return
        end
    end
    R._shotBindPending = false
    local act = GetBindingAction and GetBindingAction("PRINTSCREEN") or nil
    if act ~= "SCREENSHOT" then
        pcall(SetBinding, "PRINTSCREEN", "SCREENSHOT")
        if SaveBindings then pcall(SaveBindings, GetCurrentBindingSet and GetCurrentBindingSet() or 1) end
    end
end

function R.ShotBindPending()
    return R._shotBindPending == true
end

-- 立即截图,返回推算的文件名(不含扩展名);客户端存 jpg/tga 由设置决定
function R.TakeShot()
    if not Screenshot then return nil end
    local ok = pcall(Screenshot)
    if not ok then return nil end
    local t = (date and date("*t")) or nil
    if not t then return nil end
    local name = string.format("WoWScrnShot_%02d%02d%02d_%02d%02d%02d",
        t.month or 1, t.day or 1, (t.year or 2000) % 100, t.hour or 0, t.min or 0, t.sec or 0)
    R.lastShot = name
    return name
end

function R.PrintShotPath()
    print("|cff8fbad1[纯打怪升级]|r " .. SHOT_DIR)
end

-- 列出所有已记录截图(按级别)
function R.GetShots()
    local c = EnsureChar()
    local out = {}
    for lv = 1, 59 do
        local r = c.levels[lv]
        if type(r) == "table" and r.shot then
            out[#out + 1] = { lv = lv, shot = r.shot, at = r.at, kills = r.kills, secs = r.secs }
        end
    end
    table.sort(out, function(a, b) return (a.at or 0) < (b.at or 0) end)
    return out
end

-- ============================================================
-- 分享
-- ============================================================
local CLASS_SHORT = {
    WARRIOR = "战士", MAGE = "法师", PRIEST = "牧师", ROGUE = "盗贼",
    PALADIN = "圣骑士", SHAMAN = "萨满", WARLOCK = "术士", DRUID = "德鲁伊",
    HUNTER = "猎人",
}

function R.ShareText(compact)
    local c = EnsureChar()
    local sum = R.Summary()
    local cls = CLASS_SHORT[c.classFile or ""] or c.class or "玩家"
    local head = string.format("【无限服纯打怪升级】%s(%s) 升级记录", c.name or "?", cls)
    local line2 = string.format("已记录 %d 级 | 击杀 %d 只 | 打怪 %s | 经验 %d",
        sum.levels, sum.totalKills, R.FormatShort(sum.secs), sum.totalXp or sum.xp)
    local lines = { head, line2 }
    if sum.avgSecs then
        lines[#lines + 1] = string.format("平均每级 %s / %d 只怪",
            R.FormatShort(sum.avgSecs), math.floor((sum.avgKills or 0) + 0.5))
    end
    if sum.fastest then
        lines[#lines + 1] = string.format("最快 %d 级 %s(%d 只) | 最慢 %d 级 %s(%d 只)",
            sum.fastest.lv, R.FormatShort(sum.fastest.secs), sum.fastest.kills or 0,
            sum.slowest.lv, R.FormatShort(sum.slowest.secs), sum.slowest.kills or 0)
    end
    if not compact then
        local parts = {}
        for lv = 1, 59 do
            local r = c.levels[lv]
            if type(r) == "table" and ((r.kills or 0) > 0 or (r.secs or 0) > 0) then
                parts[#parts + 1] = string.format("%d级 %d只 %s", lv,
                    r.kills or 0, R.FormatShort(r.secs))
            end
        end
        for i = 1, #parts, 4 do
            local seg = {}
            for j = i, math.min(i + 3, #parts) do seg[#seg + 1] = parts[j] end
            lines[#lines + 1] = table.concat(seg, " | ")
        end
    end
    lines[#lines + 1] = string.format("当前 %d 级, 这一级已打 %d 只 (%s 经验)",
        sum.curLv or 1, sum.curKills or 0, tostring(sum.curXp or 0))
    return table.concat(lines, "\n")
end

-- 按 UTF-8 安全切分,单条不超过 limit 字节(聊天框上限 255)
local function SplitBytes(text, limit)
    local out, cur, n = {}, {}, 0
    for ch in string.gmatch(text, "[%z\1-\127\194-\244][\128-\191]*") do
        local len = #ch
        if n + len > limit then
            out[#out + 1] = table.concat(cur)
            cur, n = {}, 0
        end
        cur[#cur + 1] = ch
        n = n + len
    end
    if n > 0 then out[#out + 1] = table.concat(cur) end
    return out
end

function R.ShareTo(channel)
    channel = channel or "PARTY"
    local text = R.ShareText(false)
    local chunks = SplitBytes(text, 200)
    for i, chunk in ipairs(chunks) do
        if i == 1 then
            pcall(SendChatMessage, chunk, channel)
        else
            -- 隔 0.6 秒发,避免被服务器当刷屏
            C_Timer.After(0.6 * (i - 1), function()
                pcall(SendChatMessage, chunk, channel)
            end)
        end
    end
    local name = (channel == "GUILD" and "公会") or (channel == "PARTY" and "队伍") or channel
    print(string.format("[纯打怪升级] 记录已发送到%s(%d 条).", name, #chunks))
end

-- ============================================================
-- 分享窗口(可全选复制)
-- ============================================================
local shareFrame, shareBox

local function EnsureShareFrame()
    if shareFrame then return end
    shareFrame = CreateFrame("Frame", "IL_ShareFrame", UIParent)
    shareFrame:SetSize(520, 420)
    shareFrame:SetPoint("CENTER")
    shareFrame:SetFrameStrata("DIALOG")
    shareFrame:SetMovable(true)
    shareFrame:EnableMouse(true)
    IL.BindWindowPosition(shareFrame, "recordSharePos")

    local bg = shareFrame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(shareFrame)
    bg:SetColorTexture(CL.bg[1], CL.bg[2], CL.bg[3], CL.bg[4])
    local bd = shareFrame:CreateTexture(nil, "BORDER")
    bd:SetAllPoints(shareFrame)
    IL.ThemeSurface(bd, "header")
    local bar = shareFrame:CreateTexture(nil, "ARTWORK")
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", -1, -1)
    bar:SetHeight(3)
    IL.ThemeSurface(bar, "progress")

    local title = IL.Text(shareFrame, 15)
    title:SetPoint("TOPLEFT", 16, -14)
    IL.ThemeText(title)
    title:SetText("分享升级记录 · Ctrl+C 复制")

    local close = IL.CloseButton(shareFrame)
    close:SetPoint("TOPRIGHT", -4, -4)
    close:SetScript("OnClick", function() shareFrame:Hide() end)

    local sf = IL.ScrollFrame(shareFrame, "IL_ShareScroll")
    sf:SetPoint("TOPLEFT", 16, -44)
    sf:SetPoint("BOTTOMRIGHT", -40, 60)
    local eb = IL.EditBox(sf, true, 13)
    eb:SetWidth(440)
    eb:HookScript("OnEditFocusGained", function(self) self:HighlightText() end)
    sf:SetScrollChild(eb)
    shareBox = eb

    local copyBtn = IL.ActionButton(shareFrame, "")
    IL.SetButtonFont(copyBtn, 12, IL.Theme.title)
    copyBtn:SetSize(110, 24)
    copyBtn:SetPoint("BOTTOMLEFT", 16, 18)
    copyBtn:SetText("全选复制")
    copyBtn:SetScript("OnClick", function()
        shareBox:SetFocus()
        shareBox:HighlightText()
    end)

    local partyBtn = IL.ActionButton(shareFrame, "")
    IL.SetButtonFont(partyBtn, 12, IL.Theme.title)
    partyBtn:SetSize(96, 24)
    partyBtn:SetPoint("BOTTOMLEFT", 132, 18)
    partyBtn:SetText("发到队伍")
    partyBtn:SetScript("OnClick", function() R.ShareTo("PARTY") end)

    local guildBtn = IL.ActionButton(shareFrame, "")
    IL.SetButtonFont(guildBtn, 12, IL.Theme.title)
    guildBtn:SetSize(96, 24)
    guildBtn:SetPoint("BOTTOMLEFT", 234, 18)
    guildBtn:SetText("发到公会")
    guildBtn:SetScript("OnClick", function() R.ShareTo("GUILD") end)

    local printBtn = IL.ActionButton(shareFrame, "")
    IL.SetButtonFont(printBtn, 12, IL.Theme.title)
    printBtn:SetSize(96, 24)
    printBtn:SetPoint("BOTTOMLEFT", 336, 18)
    printBtn:SetText("打印到聊天")
    printBtn:SetScript("OnClick", function()
        for line in (R.ShareText(false) .. "\n"):gmatch("(.-)\n") do print(line) end
    end)

    shareFrame:Hide()
end

function R.ShowShare()
    EnsureShareFrame()
    shareBox:SetText(R.ShareText(false))
    shareFrame:Show()
    IL.FadeIn(shareFrame)
end

-- ============================================================
-- 截图列表窗口
-- ============================================================
local shotFrame, shotRows, shotScrollH

local function EnsureShotFrame()
    if shotFrame then return end
    shotFrame = CreateFrame("Frame", "IL_ShotFrame", UIParent)
    shotFrame:SetSize(500, 460)
    shotFrame:SetPoint("CENTER", 60, 0)
    shotFrame:SetFrameStrata("DIALOG")
    shotFrame:SetMovable(true)
    shotFrame:EnableMouse(true)
    IL.BindWindowPosition(shotFrame, "shotPos")

    local bg = shotFrame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(shotFrame)
    bg:SetColorTexture(CL.bg[1], CL.bg[2], CL.bg[3], CL.bg[4])
    local bd = shotFrame:CreateTexture(nil, "BORDER")
    bd:SetAllPoints(shotFrame)
    IL.ThemeSurface(bd, "header")
    local bar = shotFrame:CreateTexture(nil, "ARTWORK")
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", -1, -1)
    bar:SetHeight(3)
    IL.ThemeSurface(bar, "progress")

    local title = IL.Text(shotFrame, 15)
    title:SetPoint("TOPLEFT", 16, -14)
    IL.ThemeText(title)
    title:SetText("升级截图 · 点选后按 Ctrl+C 复制文件名")

    local tip = IL.Text(shotFrame, 11)
    tip:SetPoint("TOPLEFT", 16, -38)
    tip:SetPoint("TOPRIGHT", -16, -38)
    tip:SetJustifyH("LEFT")
    IL.ThemeText(tip)
    tip:SetText("在 Screenshots 文件夹中按文件名查找。")

    local close = IL.CloseButton(shotFrame)
    close:SetPoint("TOPRIGHT", -4, -4)
    close:SetScript("OnClick", function() shotFrame:Hide() end)

    local sf = IL.ScrollFrame(shotFrame, "IL_ShotScroll")
    sf:SetPoint("TOPLEFT", 16, -62)
    sf:SetPoint("BOTTOMRIGHT", -40, 56)
    local content = CreateFrame("Frame", nil, sf)
    content:SetSize(430, 400)
    sf:SetScrollChild(content)
    shotFrame.sf, shotFrame.content = sf, content

    local count = IL.Text(content, 12)
    count:SetPoint("TOPLEFT", 0, 0)
    IL.ThemeText(count)
    shotFrame.countText = count

    local pathBtn = IL.ActionButton(shotFrame, "")
    IL.SetButtonFont(pathBtn, 12, IL.Theme.title)
    pathBtn:SetSize(120, 24)
    pathBtn:SetPoint("BOTTOMLEFT", 16, 16)
    pathBtn:SetText("查看目录")
    pathBtn:SetScript("OnClick", function() R.PrintShotPath() end)

    -- 选中文件名,方便 Ctrl+C
    local copyBox = IL.EditBox(shotFrame)
    copyBox:SetSize(280, 22)
    copyBox:SetPoint("BOTTOMLEFT", 146, 18)
    copyBox:HookScript("OnEditFocusGained", function(self) self:HighlightText() end)
    shotFrame.copyBox = copyBox

    shotFrame:Hide()
end

function R.ShowShots()
    EnsureShotFrame()
    local list = R.GetShots()
    for _, r in ipairs(shotRows or {}) do r:Hide(); r:SetParent(nil) end
    shotRows = {}

    shotFrame.countText:SetText(string.format("共 %d 张", #list))

    local y = -22
    if #list == 0 then
        local t = IL.Text(shotFrame.content, 12)
        t:SetPoint("TOPLEFT", 0, y)
        IL.ThemeText(t)
        t:SetText("暂无升级截图")
        shotRows[#shotRows + 1] = t
    end
    local selected = nil
    local function Refresh()
        for _, b in ipairs(shotRows) do
            if b.__btn then
                b:SetSelected(selected == b.__shot)
            end
        end
    end
    for _, s in ipairs(list) do
        local b = IL.ActionButton(shotFrame.content, "")
        IL.SetButtonFont(b, 12, IL.Theme.title)
        b:SetSize(424, 22)
        b:SetPoint("TOPLEFT", 0, y)
        y = y - 24
        local txt = string.format("%d 级  %s  %s  %d 只", s.lv, R.FormatShort(s.secs),
            (s.shot or "?"), s.kills or 0)
        b.__shot = s.shot
        b:SetText(txt)
        b:SetScript("OnClick", function()
            if shotFrame.copyBox then
                shotFrame.copyBox:SetText(s.shot .. ".jpg")
                shotFrame.copyBox:SetFocus()
                shotFrame.copyBox:HighlightText()
            end

            selected = s.shot
            Refresh()
        end)
        b.__btn = true
        b:Show()
        shotRows[#shotRows + 1] = b
    end
    shotFrame.content:SetHeight(math.max(200, -y + 20))
    shotFrame:Show()
    IL.FadeIn(shotFrame)
end

-- 升级记录是留念数据,不提供清空/删除(用户要求).
-- 保留函数名只是为了别处误调用时不报错 —— 它不会清掉任何东西.
function R.Reset()
    print("[纯打怪升级] 升级记录是你的留念,不提供清空/删除功能.")
    if IL.UI and IL.UI.Refresh then pcall(IL.UI.Refresh) end
end
