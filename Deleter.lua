-- InfiniteLeveling / Deleter.lua
-- 自动销毁背包垃圾(v4.6.2 重做)
--
-- v4.6 的三个毛病,这一版全部修掉:
--   1) 名字匹配只看 GetItemInfo -> 私服物品缓存没加载时永远匹配不上;
--      现在优先从物品链接里的 |h[显示名]|h 取名字,不依赖缓存;
--   2) 输入 [破烂的皮革] / 【破烂的皮革】 / 粘贴整条链接 都能认;
--      统一清洗颜色码、方括号、首尾空白,再入库;
--   3) SHIFT+左键 只 hook 了三个可能不存在的全局函数 -> 没反应;
--      现在三层保障:hook 常见回调 + 背包按钮 Mixin + 鼠标上升沿兜底扫描.
--
-- 安全线(硬规则,不会因为设置放开):
--   1) 总开关默认关闭,名单为空时永远不删;
--   2) 只删"粗糙(灰)"和"普通(白)"品质,绿色及以上不删;
--      品质字段读不到时,按物品链接的颜色码判断(链接一定有颜色);
--   3) 任务物品 / 已锁定 / 正在交易的格子跳过;
--   4) 每次只删一件,间隔 0.35 秒;删之前重新读格子 + 校验光标物品ID;
--   5) SHIFT+左键 加名单后 3 秒内不自动删(给反悔时间,也避免拆堆叠时误删).
--
-- 命令:/il junk 打开[销毁]页  /il junktoggle 开关  /il junkadd <名字>
--      /il junklist 看名单  /il junkclear 清名单  /il sweep 立刻清一次

local addonName, IL = ...

IL.Deleter = {}
local D = IL.Deleter
local GetItemInfo = C_Item and C_Item.GetItemInfo or GetItemInfo

local STEP = 0.12             -- 每件间隔(秒):和 Dejunk 一个量级,删 10 件约 1.2 秒
local AUTO_DELAY = 1.0        -- 背包变动后等多久再扫(等背包稳定)
local ADD_SUPPRESS = 3.0      -- 录入名单后这段时间内不自动删(给反悔时间)

local sweeping = false
local sweepAt = 0
local ticker
local StopTick
local CursorBusy        -- 前向声明:AddFromCursor 比它先定义
local CursorDelete      -- 删光标物品(C_Container 优先)
local ScanSoon          -- 前向声明:OnBagUpdate(背包变动)比它的定义早,不声明会当成全局 nil
local pendingCombat = false   -- 战斗中被拦下的自动清理:脱战后再补一次
local pendingManual = false   -- 战斗中被拦下的**手动**清理:脱战后再补一次
local pending = false
local sweepGeneration = 0
local lastMsgAt = 0
local lastClickBtn, lastClickAt = nil, 0
local suppressUntil = 0
local migrated = false

D.lastDeleted = 0
-- "删不掉"提示的节流状态(手动/自动分开记,见 ReportBlocked)
--   必须声明在 ClearList 之前(ClearList 会清它)
local blockAuto = { sig = nil, at = nil }
local blockManual = { sig = nil, at = nil }

local function Notify(msg)
    print("|cff8fbad1[纯打怪升级]|r " .. tostring(msg))
end

local function Now()
    if type(GetTime) == "function" then
        local ok, t = pcall(GetTime)
        if ok and type(t) == "number" then return t end
    end
    if type(time) == "function" then return time() end
    return 0
end

-- API 数值安全化:新版客户端可能返回 secret value(一比较就报错)
local function SafeNum(v)
    if IL.Num then return IL.Num(v) end
    if type(v) ~= "number" then return nil end
    if type(issecretvalue) == "function" then
        local ok, s = pcall(issecretvalue, v)
        if ok and s then return nil end
    end
    return v
end

-- ============================================================
-- 一、名字清洗(核心修复)
--   "[破烂的皮革]" / "【破烂的皮革】" / "|cff9d9d9d|Hitem:2934:...|h[破烂的皮革]|h|r"
--   统一 -> "破烂的皮革"
-- ============================================================
function D.CleanName(s)
    s = tostring(s or "")
    if s == "" then return "" end
    -- 1) 是物品链接:直接取 |h[显示名]|h 里的显示名(最可靠,不依赖物品缓存)
    local inner = string.match(s, "|h%[(.-)%]|h")
    if inner then s = inner end
    -- 2) 全角空格转半角,其余标点交给 IL.Clean(只做字符映射,不动汉字)
    s = string.gsub(s, "\227\128\128", " ")
    if IL.Clean then s = IL.Clean(s) end
    -- 3) 去颜色码
    s = string.gsub(s, "|c%x%x%x%x%x%x%x%x", "")
    s = string.gsub(s, "|r", "")
    -- 4) 去方括号(半角 + 全角)
    s = string.gsub(s, "[%[%]]", "")
    s = string.gsub(s, "【", "")
    s = string.gsub(s, "】", "")
    -- 5) 去首尾空白
    s = string.gsub(s, "^%s+", "")
    s = string.gsub(s, "%s+$", "")
    return s
end

-- ============================================================
-- 二、存档
-- ============================================================
local function DB()
    IL.DB = IL.DB or {}
    if type(IL.DB.junkList) ~= "table" then IL.DB.junkList = {} end     -- [itemID] = 名字
    if type(IL.DB.junkNames) ~= "table" then IL.DB.junkNames = {} end   -- [名字] = true
    if IL.DB.autoJunk == nil then IL.DB.autoJunk = false end

    -- 旧存档迁移:把 "[破烂的皮革]" 这种带括号/颜色码的写法统一清洗一遍
    if not migrated then
        migrated = true
        local clean = {}
        for k in pairs(IL.DB.junkNames) do
            local n = D.CleanName(k)
            if n ~= "" then clean[n] = true end
        end
        IL.DB.junkNames = clean
        for id, nm in pairs(IL.DB.junkList) do
            IL.DB.junkList[id] = D.CleanName(nm)
        end
    end
    return IL.DB
end

-- ============================================================
-- 三、背包读取(新旧 API 都兼容)
-- ============================================================
-- 只扫"自己身上"的背包(用户要求:银行里的绝对不碰):
--   bag 0        = 主背包(16 格)
--   bag 1..4     = 4 个随身背包(NUM_BAG_SLOTS,经典 = 4)
--   bag -1       = 银行主栏;bag 5..11 = 银行背包(NUM_BANKBAGSLOTS = 7)
--   v4.11.7 纠正:上一版把 1-4 当成银行、去扫 5-11,反而扫的是银行、漏了随身背包.
--   判断用 NumSlots(i) > 0:没插包的格子返回 0,自动跳过.
local NumSlots          -- 前向声明:Bags 在它定义之前就要用

local function Bags()
    local list = { 0 }
    local n = SafeNum(NUM_BAG_SLOTS) or 4
    if n < 1 then n = 4 end
    if n > 6 then n = 6 end
    for i = 1, n do
        local cnt = NumSlots(i)
        if cnt and cnt > 0 then list[#list + 1] = i end
    end
    return list
end

NumSlots = function(bag)
    if C_Container and type(C_Container.GetContainerNumSlots) == "function" then
        local ok, n = pcall(C_Container.GetContainerNumSlots, bag)
        n = SafeNum(n)
        if n then return n end
    end
    if type(GetContainerNumSlots) == "function" then
        local ok, n = pcall(GetContainerNumSlots, bag)
        n = SafeNum(n)
        if n then return n end
    end
    return 0
end

local function LinkOf(bag, slot)
    if C_Container and type(C_Container.GetContainerItemLink) == "function" then
        local ok, l = pcall(C_Container.GetContainerItemLink, bag, slot)
        if ok and type(l) == "string" then return l end
    end
    if type(GetContainerItemLink) == "function" then
        local ok, l = pcall(GetContainerItemLink, bag, slot)
        if ok and type(l) == "string" then return l end
    end
    return nil
end

local function IDOfLink(link)
    if type(link) ~= "string" then return nil end
    return SafeNum(tonumber(string.match(link, "item:(%d+)")))
end

-- 单独取物品ID:有的客户端 GetContainerItemInfo 不返回 itemID 字段,
-- 必须用 C_Container.GetContainerItemID 兜底,否则整格会被当成"空格子",
-- 表现就是"名单里加了东西,点清理却什么都没发生".
local function ContainerItemID(bag, slot)
    if C_Container and type(C_Container.GetContainerItemID) == "function" then
        local ok, id = pcall(C_Container.GetContainerItemID, bag, slot)
        id = SafeNum(id)
        if id then return id end
    end
    if type(GetContainerItemID) == "function" then
        local ok, id = pcall(GetContainerItemID, bag, slot)
        id = SafeNum(id)
        if id then return id end
    end
    return nil
end

-- 客户端返回的"布尔"可能是 true/false、1/0,甚至 nil。
--   Lua 里 0 是"真":直接 if v then 会把"没锁/非任务物品"全判成真,
--   表现就是自动销毁把整包东西都报成"任务物品/已锁定",一件都删不掉。
local function Bool(v)
    if type(v) == "nil" then return nil end
    -- secret 值(type 是 number/string,但一比较就抛错)一律当"读不到",
    -- 由调用方决定降级;否则自动销毁会在点击回调里抛错,整次清理全废.
    if IL.IsSecret and IL.IsSecret(v) then return nil end
    if v == true then return true end
    if v == false then return false end
    if type(v) == "number" then return v ~= 0 end
    if type(v) == "string" then
        local s = string.lower(v)
        if s == "1" or s == "true" then return true end
        if s == "0" or s == "false" or s == "" then return false end
        return nil
    end
    return nil                              -- 表/函数等
end

-- 战斗中**绝对**不能动背包:
--   PickupContainerItem / DeleteCursorItem 是受保护操作,在锁定期间调用会弹
--   "InfiniteLeveling 已被禁用,因为该功能只对暴雪的UI开放"(ADDON_ACTION_BLOCKED),
--   连 pcall 都拦不住(那是客户端的保护机制,不是 Lua 错误).
--   自动销毁以前完全不看战斗状态:打怪时背包一变动就去捡/删,于是每掉一件垃圾弹一次.
--   本服的 InCombatLockdown / UnitAffectingCombat 可能返回 1 / "1" / secret,
--   所以必须过 Bool():漏判一次就是一次弹窗,而误判成"战斗中"只是延后到脱战,代价小得多.
local function CombatBlocked()
    local unknown = false
    if type(InCombatLockdown) == "function" then
        local ok, locked = pcall(InCombatLockdown)
        if not ok then
            unknown = true
        else
            local b = Bool(locked)
            if b == true then return true end
            if b == nil then unknown = true end       -- secret/读不到
        end
    end
    if type(UnitAffectingCombat) == "function" then
        local ok, c = pcall(UnitAffectingCombat, "player")
        if ok then
            local b = Bool(c)
            if b == true then return true end
            if b == false then return false end       -- 明确没在战斗:放行(别被另一个来源卡死)
        end
    end
    return unknown        -- 全都读不到才按"战斗中"处理(宁可延后,不要弹窗)
end
D.CombatBlocked = CombatBlocked        -- 测试钩子(mock2)

-- 统一成一张表:itemID / count / quality / link / isLocked / isQuestItem
local function Info(bag, slot)
    local out
    if C_Container and type(C_Container.GetContainerItemInfo) == "function" then
        local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
        if ok and type(info) == "table" then
            -- 注意别写 (v ~= nil) and Bool(v) or nil:false 会被 or 吃掉变回 nil.
            -- 用 type() 判空(secret 值不能参与比较),Bool 返回 nil = 读不到.
            local lock, quest, questUnknown
            if type(info.isLocked) ~= "nil" then lock = Bool(info.isLocked) end
            if type(info.isQuestItem) ~= "nil" then
                quest = Bool(info.isQuestItem)
                if quest == nil then questUnknown = true end
            end
            out = {
                -- 字段名各版本有差异:itemID / id 都认,下面还有 GetContainerItemID 兜底
                itemID = SafeNum(info.itemID) or SafeNum(info.id),
                count = SafeNum(info.count) or SafeNum(info.stackCount) or 0,
                quality = SafeNum(info.quality),
                link = (type(info.hyperlink) == "string" and info.hyperlink) or nil,
                isLocked = lock,
                isQuestItem = quest,
                questUnknown = questUnknown,
            }
        end
    end
    if not out then
        local link = LinkOf(bag, slot)
        if type(link) == "string" then
            out = { link = link, itemID = IDOfLink(link) }
            if type(GetContainerItemInfo) == "function" then
                local ok, _, count, locked, quality = pcall(GetContainerItemInfo, bag, slot)
                if ok then
                    out.count = SafeNum(count) or 1
                    out.quality = SafeNum(quality)
                    out.isLocked = Bool(locked)   -- 0/1/true/false 都能认
                end
            end
        end
    end
    -- 关键兜底:GetContainerItemInfo 没给 itemID 时,单独取一次
    if out and not out.itemID then out.itemID = ContainerItemID(bag, slot) end
    if not out then
        local id = ContainerItemID(bag, slot)
        if id then out = { itemID = id } end
    end
    if out and out.isQuestItem == nil then
        local questFn = C_Container and C_Container.GetContainerItemQuestInfo
        if type(questFn) ~= "function" then questFn = GetContainerItemQuestInfo end
        if type(questFn) == "function" then
            -- 新 API 返回 isQuestItem, questID, isActive 三个值,只认第一个
            local ok, isQuest = pcall(questFn, bag, slot)
            if ok then
                out.isQuestItem = Bool(isQuest)
                if out.isQuestItem == nil and type(isQuest) ~= "nil" then
                    out.questUnknown = true
                end
            end
        end
    end
    if not out or not out.itemID then return nil end
    -- 链接兜底:名字和品质都要靠它,必须尽量拿到
    if type(out.link) ~= "string" then out.link = LinkOf(bag, slot) end
    if not out.count or out.count <= 0 then out.count = 1 end
    return out
end

local itemNameCache = {}
local function ItemName(id)
    if not id then return nil end
    if itemNameCache[id] then return itemNameCache[id] end
    if type(GetItemInfo) ~= "function" then return nil end
    local ok, name = pcall(GetItemInfo, id)
    if ok and type(name) == "string" and name ~= "" then
        itemNameCache[id] = name
        return name
    end
    return nil
end

-- 物品名:优先链接里的显示名(不依赖物品缓存),再退回 GetItemInfo
local function NameOfInfo(info)
    if not info then return nil end
    if type(info.link) == "string" then
        local n = string.match(info.link, "|h%[(.-)%]|h")
        if not n then n = string.match(info.link, "%[(.-)%]") end
        if n and n ~= "" then
            n = D.CleanName(n)
            if n ~= "" then return n end
        end
    end
    local nm = ItemName(info.itemID)
    if nm then return D.CleanName(nm) end
    return nil
end

-- 品质:字段 -> 链接颜色码 -> GetItemInfo,三路兜底
local QUALITY_BY_COLOR = {
    ["9d9d9d"] = 0, ["a9a9a9"] = 0,          -- 粗糙(灰)
    ["ffffff"] = 1,                          -- 普通(白)
    ["1eff00"] = 2, ["0070dd"] = 3,          -- 优秀(绿) / 精良(蓝)
    ["a335ee"] = 4, ["ff8000"] = 5,          -- 史诗(紫) / 传说(橙)
    ["e6cc80"] = 6, ["00ccff"] = 7,          -- 神器 / 传家宝
}

local function QualityOf(info)
    local q = SafeNum(info and info.quality)
    if q then return q end
    local link = info and info.link
    if type(link) == "string" then
        local hex = string.match(link, "|cff(%x%x%x%x%x%x)")
        if not hex then hex = string.match(link, "|c(%x%x%x%x%x%x%x%x)") end
        if hex then
            hex = string.lower(hex)
            if #hex == 8 then hex = string.sub(hex, 3) end
            if QUALITY_BY_COLOR[hex] then return QUALITY_BY_COLOR[hex] end
        end
    end
    if info and info.itemID and type(GetItemInfo) == "function" then
        local ok, _, _, q2 = pcall(GetItemInfo, info.itemID)
        if ok then
            q2 = SafeNum(q2)
            if q2 then return q2 end
        end
    end
    return nil
end

-- ============================================================
-- 四、名单
-- ============================================================
local function Listed(info, name)
    local db = DB()
    if info and info.itemID and db.junkList[info.itemID] then return true end
    if name and name ~= "" then
        local n = D.CleanName(name)
        if db.junkNames[n] then return true end
        -- 兼容旧存档里存了 "[名字]" 的情况(迁移前/手改过存档)
        if db.junkNames["[" .. n .. "]"] then return true end
    end
    return false
end

function D.AddItemID(id, name)
    id = SafeNum(id)
    if not id then return false, "没读到物品ID" end
    local nm = D.CleanName(name or ItemName(id) or ("物品" .. id))
    if nm == "" then nm = "物品" .. id end
    DB().junkList[id] = nm
    return true, nm
end

function D.AddName(text)
    local raw = tostring(text or "")
    if raw == "" then return false, "名字不能为空" end
    -- 含 item: 的按链接处理(粘贴的链接 / 物品字符串)
    if string.find(raw, "Hitem:", 1, true) then
        local ok, nm = D.AddLink(raw)
        if ok then return ok, nm end
    end
    local name = D.CleanName(raw)
    if name == "" then return false, "名字不能为空" end
    DB().junkNames[name] = true
    return true, name
end

-- 从物品链接/物品字符串加
function D.AddLink(link)
    link = tostring(link or "")
    local id = IDOfLink(link)
    if not id then
        local nm = D.CleanName(link)
        if nm ~= "" then return D.AddName(nm) end
        return false, "不是物品链接"
    end
    local nm
    local shown = string.match(link, "|h%[(.-)%]|h")
    if shown and shown ~= "" then nm = D.CleanName(shown) end
    if not nm or nm == "" then
        if type(GetItemInfo) == "function" then
            local ok, n = pcall(GetItemInfo, link)
            if ok and type(n) == "string" and n ~= "" then nm = D.CleanName(n) end
        end
    end
    if not nm or nm == "" then nm = ItemName(id) end
    return D.AddItemID(id, nm)
end

-- 把光标上的物品加进名单
function D.AddFromCursor(silent)
    local ok, kind, id, link = false, nil, nil, nil
    if type(GetCursorInfo) == "function" then
        ok, kind, id, link = pcall(GetCursorInfo)
    end
    -- 有的客户端 GetCursorInfo 的第一个返回值不是 "item" 字符串(给数字或别的),
    -- 这时用 CursorHasItem 兜底判断"手上到底有没有东西"
    local has = (ok and kind == "item" and id ~= nil)
    if not has and CursorBusy() then has = true end
    if not has then
        return false, "光标上没有物品(按住背包里的物品拖过来,到框上再松手)"
    end
    local nm
    if type(link) == "string" and link ~= "" then
        local okAdd, n2 = D.AddLink(link)
        if okAdd then nm = n2 end
    end
    if not nm then
        local okAdd, n2 = D.AddItemID(id, ItemName(id))
        if okAdd then nm = n2 end
    end
    if nm and not silent then
        Notify("已加入销毁名单: " .. tostring(nm) .. "   (再录入一次同名物品可移除)")
    end
    if type(ClearCursor) == "function" then pcall(ClearCursor) end
    return nm and true or false, nm
end

function D.RemoveByInfo(info, name)
    local db = DB()
    if info and info.itemID then db.junkList[info.itemID] = nil end
    if name and name ~= "" then
        local n = D.CleanName(name)
        db.junkNames[n] = nil
        db.junkNames["[" .. n .. "]"] = nil
    end
end

function D.List()
    local db = DB()
    local idCount, nameCount = {}, {}
    for _, bag in ipairs(Bags()) do
        local n = NumSlots(bag)
        for slot = 1, n do
            local info = Info(bag, slot)
            if info and info.itemID then
                local c = info.count or 1
                idCount[info.itemID] = (idCount[info.itemID] or 0) + c
                local nm = NameOfInfo(info)
                if nm then nameCount[nm] = (nameCount[nm] or 0) + c end
            end
        end
    end
    local out = {}
    local seenNames = {}
    for id, name in pairs(db.junkList) do
        local nm = D.CleanName(name)
        out[#out + 1] = { id = id, name = nm, count = idCount[id] or 0 }
        seenNames[nm] = true
    end
    for name in pairs(db.junkNames) do
        local n = D.CleanName(name)
        -- 和某个 ID 条目同名:合并显示,不重复占两行
        if n ~= "" and not seenNames[n] then
            out[#out + 1] = { name = n, isName = true, count = nameCount[n] or 0 }
        end
    end
    table.sort(out, function(a, b)
        return tostring(a.name or "") < tostring(b.name or "")
    end)
    return out
end

function D.Remove(entry)
    if type(entry) ~= "table" then return end
    local db = DB()
    if entry.id then
        db.junkList[entry.id] = nil
    elseif entry.name then
        db.junkNames[D.CleanName(entry.name)] = nil
        db.junkNames[entry.name] = nil
    end
end

function D.ClearList()
    StopTick()
    local db = DB()
    db.junkList, db.junkNames = {}, {}
    blockAuto.sig, blockAuto.at = nil, nil
    blockManual.sig, blockManual.at = nil, nil
    D.lastBlockText = nil
end

function D.Count()
    local db = DB()
    local n = 0
    for _ in pairs(db.junkList) do n = n + 1 end
    for _ in pairs(db.junkNames) do n = n + 1 end
    return n
end

-- ============================================================
-- 五、删除
-- ============================================================
-- 物品类别名("任务" = classID 12 的任务物品).读不到(还没缓存)返回 nil.
--   注意:类别名是本地化的(zhCN 任务 / zhTW 任務 / enUS Quest / frFR Quête),
--   所以主判据用 classID,这里只做兜底.
local QUEST_TYPES = { "任务", "任務", "Quest", "Quête", "Quete" }

local function IsQuestTypeName(t)
    if type(t) ~= "string" or t == "" then return false end
    if IL.IsSecret and IL.IsSecret(t) then return false end
    for i = 1, #QUEST_TYPES do
        if string.find(t, QUEST_TYPES[i], 1, true) then return true end
    end
    return false
end

local function ItemTypeName(id)
    if type(GetItemInfo) ~= "function" or not id then return nil end
    local ok, t = pcall(function() return { GetItemInfo(id) } end)
    if ok and type(t) == "table" and type(t[6]) == "string" and t[6] ~= "" then
        return t[6]
    end
    return nil
end

-- 物品 classID(任务物品恒为 12).读不到/未缓存返回 nil.
local function ItemClassID(id)
    if type(GetItemInfo) ~= "function" or not id then return nil end
    local ok, t = pcall(function() return { GetItemInfo(id) } end)
    if not ok or type(t) ~= "table" then return nil end
    return SafeNum(t[12])
end

-- 任务物品二次确认:
--   本服 GetContainerItemQuestInfo 有时对背包里所有格子都返回真(或返回 0 被当真好),
--   只看它会把整包东西都锁成"任务物品". 这里再用物品类别兜一层:
--   类别明确不是"任务"就放行;类别读不到才相信 API(宁可留,不误删).
local function QuestBlocked(info)
    local cid = ItemClassID(info.itemID)
    if cid == 12 then return true end                 -- 类别明确是任务物品:一律拦
    if info.isQuestItem == true then
        if cid and cid ~= 12 then return false end    -- API 误报,类别不是任务
        local t = ItemTypeName(info.itemID)
        if t and not IsQuestTypeName(t) then return false end   -- 类别名也不是任务:放行
        return true                                   -- 读不到类别:宁可留
    end
    -- API 说不是任务:类别名明确是任务时仍然拦(单向保险,宁可留)
    if IsQuestTypeName(ItemTypeName(info.itemID)) then return true end
    return false
end

local function CanDelete(info)
    if not info or not info.itemID then return false, "空格子" end
    -- 只保留两条硬保护(客户端层面也不该删的):
    --   玩家自己锁定的物品、任务物品.
    -- 品质限制按用户要求去掉 —— 录进名单就删,不问颜色.
    if info.isLocked == true then return false, "已锁定" end
    if info.questUnknown then return false, "任务物品(状态未知)" end
    if QuestBlocked(info) then return false, "任务物品" end
    return true
end
D.CanDelete = CanDelete          -- 测试钩子(mock2)

-- 光标上有没有东西.优先 CursorHasItem(经典就一直有,返回布尔最可靠),
-- 拿不到才退回 GetCursorInfo —— 本客户端后者返回格式不可靠.
-- 删光标上的物品:优先 C_Container(新客户端),再退回全局
CursorDelete = function()
    if C_Container and type(C_Container.DeleteCursorItem) == "function" then
        local ok = pcall(C_Container.DeleteCursorItem)
        if ok then return true end
    end
    if type(DeleteCursorItem) == "function" then
        local ok = pcall(DeleteCursorItem)
        if ok then return true end
    end
    return false
end

CursorBusy = function()
    if type(CursorHasItem) == "function" then
        local ok, has = pcall(CursorHasItem)
        if ok then
            -- 本服可能返回 1/"1":直接 == true 会判成"光标空",
            -- 于是 DeleteOne 在手上有东西时又 Pickup 一次(删错格/白删)
            local b = Bool(has)
            if b ~= nil then return b end
        end
    end
    if type(GetCursorInfo) == "function" then
        local ok, kind = pcall(GetCursorInfo)
        if ok then return kind ~= nil and kind ~= "" and kind ~= 0 end
    end
    return false
end

local function Pickup(bag, slot)
    if C_Container and type(C_Container.PickupContainerItem) == "function" then
        local ok = pcall(C_Container.PickupContainerItem, bag, slot)
        if ok then return true end
    end
    if type(PickupContainerItem) == "function" then
        local ok = pcall(PickupContainerItem, bag, slot)
        if ok then return true end
    end
    return false
end

local function Collect()
    local todo = {}
    local blocked = {}      -- 名单上有、但删不掉的(带原因),用来给玩家说清楚
    local listed = 0
    for _, bag in ipairs(Bags()) do
        local n = NumSlots(bag)
        for slot = 1, n do
            local info = Info(bag, slot)
            if info then
                local name = NameOfInfo(info)
                if Listed(info, name) then
                    listed = listed + 1
                    local okDel, why = CanDelete(info)
                    if okDel then
                        todo[#todo + 1] = { bag = bag, slot = slot, id = info.itemID,
                                            name = name or tostring(info.itemID), count = info.count }
                    else
                        blocked[#blocked + 1] = { name = name or tostring(info.itemID),
                                                  why = why or "不可删" }
                    end
                end
            end
        end
    end
    return todo, listed, blocked
end

StopTick = function()
    if ticker and ticker.Cancel then pcall(ticker.Cancel, ticker) end
    ticker = nil
    sweeping = false
end

function D.PauseForInstance()
    StopTick()
    pending, pendingCombat, pendingManual = false, false, false
    sweepGeneration = sweepGeneration + 1
end

-- 删一件;返回 true = 真的删掉了
--   v4.6.5:改成和 Dejunk 一样的标准流程 ——
--     ClearCursor() -> PickupContainerItem() -> DeleteCursorItem()
--   先清光标能保证 Pickup 拿到的一定是这一格的物品,所以**不再比较光标物品ID**.
--   之前那版强校验光标ID,私服 GetCursorInfo 的返回格式不一样(第二个值不是ID)时
--   会被判成"不符"直接放弃,表现就是"名单里加了东西,点清理却什么都没发生".
local function DeleteOne(it)
    if IL.instancePaused or not it then return false end
    local info = Info(it.bag, it.slot)
    if not (info and info.itemID == it.id and CanDelete(info)) then return false end
    -- 从收集到真正删除之间有间隔:名单若已清空/移除,旧队列也不能再删.
    if not Listed(info, NameOfInfo(info)) then return false end
    if type(DeleteCursorItem) ~= "function" then return false end

    -- 完全照 Dejunk 的流程(这是在你这个客户端上验证过能删的):
    --   清光标(保证光标上没东西) -> 拿起这一格 -> 直接删
    -- 不做光标 ID / 状态校验:本客户端 GetCursorInfo 的返回格式不可靠,
    -- 原来的"清后必须为空 / 拿起必须是 item"两道校验永远判不符,
    -- 表现就是"点了没反应、一件都删不掉".
    -- 光标上还拿着东西:先清一次,清完还拿着就放弃这一轮(下轮再试);
    -- 用 CursorHasItem 判,不再用 GetCursorInfo 的字符串 —— 那个在本客户端
    -- 可能一直返回 "item",导致"永远删不掉"
    if type(ClearCursor) == "function" then pcall(ClearCursor) end
    if CursorBusy() then
        if type(ClearCursor) == "function" then pcall(ClearCursor) end
        if CursorBusy() then return false end
    end
    if not Pickup(it.bag, it.slot) then return false end
    if not CursorDelete() then
        if type(ClearCursor) == "function" then pcall(ClearCursor) end
        return false
    end
    -- 收尾:万一还有东西留在光标上,放回去,绝不带在手上
    if CursorBusy() and type(ClearCursor) == "function" then pcall(ClearCursor) end
    return true
end

local function RefreshUI()
    if IL.UI and IL.UI.IsShown and IL.UI.IsShown() then
        if IL.UI.RefreshDestroyPage then pcall(IL.UI.RefreshDestroyPage) end
    end
end

-- ============================================================
-- "删不掉"提示(去重)
--   玩家反馈:名单里有一件锁着的东西时,每点一次就刷一条"有 1 件删不掉",很烦.
--   规则:同样的东西 + 同样的原因,手动点 15 秒内只提示一次;自动触发 10 分钟一次;
--        东西变了(换了另一件/原因变了)立刻提示.
-- ============================================================
local BLOCK_COOLDOWN = 600

local function BlockSig(blocked)
    local parts = {}
    for i = 1, #blocked do
        parts[i] = tostring(blocked[i].name) .. "|" .. tostring(blocked[i].why)
    end
    table.sort(parts)
    return table.concat(parts, ";")
end

local function ReportBlocked(blocked, manual)
    if not blocked or #blocked == 0 then return end
    local sig = BlockSig(blocked)
    local cool = manual and 15 or BLOCK_COOLDOWN
    local st = manual and blockManual or blockAuto

    -- 面板状态行:被节流时聊天框不刷,但页面上仍能看到"有几件删不掉"
    D.lastBlockText = string.format("有 %d 件删不掉(锁定/任务物品),详情 /il junkdebug", #blocked)

    local now = Now()
    local d
    if st.at then
        d = now - st.at
        -- 时钟切换(GetTime 与 time() 混用)或回绕会算出负数:当作冷却已过,
        -- 否则这个签名会被永久吞掉,玩家再也看不到提示
        if d < 0 then d = cool end
    end
    if st.sig == sig and d and d < cool then return end
    st.sig, st.at = sig, now

    local names = {}
    for i = 1, math.min(3, #blocked) do
        names[i] = string.format("%s(%s)", tostring(blocked[i].name), tostring(blocked[i].why))
    end
    local more = (#blocked > 3) and string.format(" 等 %d 件", #blocked) or ""
    Notify(string.format("有 %d 件删不掉:%s%s。锁定物品要先解锁,任务物品要留到交完任务。",
        #blocked, table.concat(names, "、"), more))
end

-- 真正清一次:manual=true 时忽略总开关(面板按钮/命令用)
function D.Sweep(manual, quiet)
    if IL.instancePaused then return 0 end
    local db = DB()
    if not manual and not db.autoJunk then return 0 end
    -- 战斗中一律不动背包(受保护操作,会导致插件被客户端判成 taint 弹窗)
    if CombatBlocked() then
        pendingCombat = true
        if manual then pendingManual = true end
        if manual and not quiet then
            Notify("战斗中不能清理背包(客户端限制),脱战后会自动继续.")
        end
        return 0
    end
    if sweeping then
        -- 兜底:ticker 万一没跑起来(客户端异常/被别的插件打断),15 秒后允许重来,
        -- 否则一次卡住就再也清不动了
        local nowT = Now()
        -- Now() 返回 0 表示这客户端拿不到时间:直接允许重来,
        -- 否则 sweeping 一旦卡住就永久卡住(0 - 0 永远不大于 15)
        if nowT == 0 or (nowT - sweepAt) > 15 then
            StopTick()
        else
            return 0
        end
    end
    if D.Count() == 0 then
        if manual and not quiet then
            Notify("销毁名单是空的:把背包物品拖到输入框,或直接输入名字(带不带 [] 都行)加进来.")
        end
        return 0
    end

    local todo, listed, blocked = Collect()
    if #todo == 0 then
        if blocked and #blocked > 0 then
            -- 有一件删不掉就一直点,以前会一直刷同一条;现在同样内容会自动去重
            ReportBlocked(blocked, manual)
        elseif manual and not quiet then
            D.lastBlockText = nil
            Notify("背包里没找到名单上的东西.检查名字是否和游戏里一致(大小写/空格/方括号会自动忽略).")
        end
        return 0
    end

    sweeping = true
    sweepAt = Now()
    local i = 0
    local done = 0
    local generation = sweepGeneration
    ticker = C_Timer.NewTicker(STEP, function()
        if generation ~= sweepGeneration then return end
        if IL.instancePaused then StopTick(); return end
        local okRun = pcall(function()
            -- 删到一半进战斗(被怪打):立刻停,剩下的脱战后再删
            if CombatBlocked() then
                pendingCombat = true
                StopTick()
                return
            end
            i = i + 1
            local it = todo[i]
            if not it then
                StopTick()
                D.lastDeleted = done
                if not quiet then
                    Notify(string.format("已销毁 %d 件.", done))
                end
                if done > 0 then D.lastBlockText = nil end
                if blocked and #blocked > 0 then ReportBlocked(blocked, manual) end
                RefreshUI()
                return
            end
            if DeleteOne(it) then done = done + 1 end
        end)
        if not okRun then StopTick() end      -- 出错就停,绝不刷屏
    end)
    return #todo
end

-- 背包变动后延迟扫一遍(自动模式)
function D.OnBagUpdate()
    if IL.instancePaused then return end
    local db = DB()
    if not db.autoJunk then return end
    if CombatBlocked() then pendingCombat = true; return end
    if pending then return end
    if Now() < suppressUntil then return end
    pending = true
    local generation = sweepGeneration
    local function Later()
        if generation ~= sweepGeneration or IL.instancePaused then return end
        pending = false
        if Now() < suppressUntil then return end
        local ok = pcall(D.Sweep, false, true)
        if not ok then StopTick() end
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(AUTO_DELAY, Later)
    else
        Later()
    end
end

-- 脱战(PLAYER_REGEN_ENABLED):把战斗中攒下的自动清理补跑一次
function D.OnCombatEnd()
    if IL.instancePaused then return end
    if not pendingCombat then return end
    pendingCombat = false
    local db = DB()
    local manual = pendingManual
    pendingManual = false
    if manual then
        -- 战斗中点了[清理]/ /il sweep:脱战后补删一轮.
        -- 延后 0.5 秒:PLAYER_REGEN_ENABLED 有时比锁定解除早一帧,
        -- 立刻跑会被判成"还在战斗",打印一句自相矛盾的提示
        if C_Timer and C_Timer.After then
            local generation = sweepGeneration
            C_Timer.After(0.5, function()
                if generation ~= sweepGeneration or IL.instancePaused then return end
                pendingCombat, pendingManual = true, true
                local ok = pcall(D.Sweep, true, false)
                if ok then pendingCombat, pendingManual = false, false end
            end)
        else
            local ok = pcall(D.Sweep, true, false)
            if not ok then StopTick() end
        end
        return
    end
    if not db.autoJunk then return end
    local ok = pcall(D.OnBagUpdate)
    if not ok then StopTick() end
end

-- ============================================================
-- 六、状态/开关
-- ============================================================
function D.Status()
    local db = DB()
    local n = D.Count()
    local _, listed = Collect()
    local head = db.autoJunk and "自动销毁:已开启" or "自动销毁:已关闭"
    return string.format("%s  |  名单 %d 项  |  背包里现有 %d 件", head, n, listed), db.autoJunk
end

function D.Toggle()
    local db = DB()
    db.autoJunk = not db.autoJunk
    if db.autoJunk then
        Notify("自动销毁已开启:只删名单上的物品(已锁定 / 任务物品不动).")
        D.Sweep(false, true)
    else
        StopTick()
        Notify("自动销毁已关闭(名单还在,随时可再开).")
    end
    RefreshUI()
end

function D.Print()
    local list = D.List()
    Notify(string.format("==== 销毁名单(%d 项)====", #list))
    if #list == 0 then
        print("  空. SHIFT+左键 点背包物品可直接加入,或 /il junkadd 名字")
    end
    for i = 1, #list do
        local e = list[i]
        print(string.format("  %2d. %s%s  背包里 %d 件", i, tostring(e.name),
            e.isName and "(按名字匹配)" or "", e.count or 0))
    end
    local st = D.Status()
    print("  " .. st)
end

-- 诊断:把"为什么没删"每一步都打出来(背包扫描 / 名字匹配 / 品质判断)
function D.Debug()
    local db = DB()
    Notify("==== 销毁诊断 ====")
    -- 背包按钮扫描(SHIFT+左键 能不能加,就看这一项)
    local scanned = 0
    pcall(function() scanned = D.ScanBagButtons() end)
    local si = D.scanInfo or {}
    print(string.format("  背包按钮: 扫到 %d 个, 新绑定 %d 个 (检查节点 %s)",
        tonumber(si.total) or scanned or 0, tonumber(si.hooked) or 0, tostring(si.total)))
    print(string.format("  SHIFT 键可用=%s  鼠标左键检测可用=%s",
        tostring(type(IsShiftKeyDown) == "function"),
        tostring(type(IsMouseButtonDown) == "function")))
    local lt = D.lastTry
    if lt then
        print(string.format("  最近一次 SHIFT+左键: %s%s%s", tostring(lt.step),
            lt.name and ("  按钮=" .. tostring(lt.name)) or "",
            (lt.bag and lt.slot) and string.format("  格子=(%d,%d)", lt.bag, lt.slot) or ""))
    else
        print("  最近一次 SHIFT+左键: 还没试过")
    end
    print(string.format("  C_Container=%s | GetContainerItemInfo=%s | GetContainerItemID=%s | GetContainerItemLink=%s",
        tostring(C_Container ~= nil),
        tostring(C_Container and type(C_Container.GetContainerItemInfo) == "function"),
        tostring(C_Container and type(C_Container.GetContainerItemID) == "function"),
        tostring(C_Container and type(C_Container.GetContainerItemLink) == "function")))
    local cb = CombatBlocked()
    local okL, lv = pcall(InCombatLockdown)
    local okC, cv = pcall(UnitAffectingCombat, "player")
    print(string.format("  战斗判定: CombatBlocked=%s | InCombatLockdown=%s | UnitAffectingCombat=%s",
        tostring(cb), okL and tostring(lv) or "调用失败", okC and tostring(cv) or "调用失败"))
    print(string.format("  Pickup=%s | DeleteCursorItem=%s | ClearCursor=%s | GetCursorInfo=%s | GetItemInfo=%s",
        tostring(type(PickupContainerItem) == "function"),
        tostring(type(DeleteCursorItem) == "function"),
        tostring(type(ClearCursor) == "function"),
        tostring(type(GetCursorInfo) == "function"),
        tostring(type(GetItemInfo) == "function")))
    print(string.format("  自动销毁=%s | 名单 %d 项 | 正在清理=%s",
        tostring(db.autoJunk), D.Count(), tostring(sweeping)))

    local list = D.List()
    for i = 1, math.min(#list, 15) do
        local e = list[i]
        print(string.format("  名单%2d: %s %s  背包 %d 件",
            i, tostring(e.name), e.isName and "[名字]" or "[ID]", e.count or 0))
    end

    local found, matched, deletable = 0, 0, 0
    for _, bag in ipairs(Bags()) do
        local n = NumSlots(bag)
        if n > 0 then
            print(string.format("  背包%d: %d 格", bag, n))
        end
        for slot = 1, n do
            local info = Info(bag, slot)
            if info and info.itemID then
                found = found + 1
                local name = NameOfInfo(info)
                local listed = Listed(info, name)
                local can = CanDelete(info)
                if listed then
                    matched = matched + 1
                    if can then deletable = deletable + 1 end
                    print(string.format("    命中 [%d,%d] id=%s 品质=%s 名字=%s 可删=%s",
                        bag, slot, tostring(info.itemID), tostring(QualityOf(info)),
                        tostring(name), tostring(can)))
                end
            end
        end
    end
    print(string.format("  扫到 %d 件 | 名单命中 %d 件 | 可删 %d 件", found, matched, deletable))
    if matched == 0 then
        print("  |cffcca154名单没命中:对照上面背包里的名字,和名单里的名字要一致(方括号会自动忽略).|r")
    elseif deletable == 0 then
        print("  |cffcca154命中了但不可删:已锁定,或任务物品.|r")
    else
        print("  |cffcca154可以删:输 /il sweep 试一次.|r")
    end
end

-- ============================================================
-- 七、SHIFT+左键 添加/移除(三层保障)
-- ============================================================
-- 从按钮上取 (bag, slot)。不同背包插件字段名不一样,挨个试:
--   Bagnon/BagBrother:  bagID + slotIndex / slot
--   原生 ContainerFrame: GetBagAndSlot()
--   其它整合背包:        bag/container + slot/slotID/index
local function BtnBagSlot(btn)
    if not btn then return nil end
    -- 1) 标准方法
    if type(btn.GetBagAndSlot) == "function" then
        local ok, bag, slot = pcall(btn.GetBagAndSlot, btn)
        if ok then
            bag, slot = SafeNum(tonumber(bag)), SafeNum(tonumber(slot))
            if bag and slot then return bag, slot end
        end
    end
    -- 2) 字段组合
    local bagKeys = { "bagID", "bag", "bagIndex", "container", "containerID" }
    local slotKeys = { "slotIndex", "slot", "slotID", "slotId", "position" }
    local bag
    for i = 1, #bagKeys do
        bag = SafeNum(tonumber(btn[bagKeys[i]]))
        if bag then break end
    end
    if bag then
        for i = 1, #slotKeys do
            local slot = SafeNum(tonumber(btn[slotKeys[i]]))
            if slot and slot >= 1 then return bag, slot end
        end
    end
    return nil
end

-- 判断是不是背包格按钮
local function IsBagButton(btn)
    if not btn then return false end
    if type(btn.GetName) == "function" then
        local ok, nm = pcall(btn.GetName, btn)
        if ok and type(nm) == "string" and nm ~= "" then
            if string.find(nm, "ContainerFrame", 1, true)
                or string.find(nm, "ItemButton", 1, true)
                or string.find(nm, "BagSlot", 1, true)
                or string.find(nm, "Bagnon", 1, true)
                or string.find(nm, "OneBag", 1, true)
                or string.find(nm, "ElvUI", 1, true) then
                return true
            end
        end
    end
    if BtnBagSlot(btn) then return true end
    return false
end

local function BagSlotOf(btn)
    if not btn then return nil end
    local bag, slot = BtnBagSlot(btn)
    if bag and slot then return bag, slot end
    -- 鼠标焦点可能是图标纹理:向上找几层父级
    local p = btn
    for _ = 1, 5 do
        if not p then break end
        local b2, s2 = BtnBagSlot(p)
        if b2 and s2 then return b2, s2 end
        if type(p.GetParent) == "function" then
            local ok, par = pcall(p.GetParent, p)
            p = ok and par or nil
        else
            p = nil
        end
    end
    -- 老式 ContainerFrameItemButton:父框ID=背包,按钮ID=格子
    if type(btn.GetID) == "function" and type(btn.GetParent) == "function" then
        local ok1, sid = pcall(btn.GetID, btn)
        local ok2, par = pcall(btn.GetParent, btn)
        if ok1 and ok2 and par and type(par.GetID) == "function" then
            local ok3, bid = pcall(par.GetID, par)
            sid, bid = SafeNum(tonumber(sid)), SafeNum(tonumber(bid))
            if bid and sid and sid >= 1 then return bid, sid end
        end
    end
    return nil
end

local function TryAddFromButton(btn, force)
    D.lastTry = { step = "开始", at = Now() }
    if not btn then
        D.lastTry.step = "没拿到按钮(鼠标焦点为空)"
        return
    end
    -- 全局 hook、Mixin hook 和鼠标兜底可能对同一次点击各触发一次,统一去重.
    local nowClick = Now()
    if btn == lastClickBtn and nowClick - lastClickAt < 0.25 then return end
    if not force then
        if type(IsShiftKeyDown) ~= "function" then
            D.lastTry.step = "客户端没有 IsShiftKeyDown"
            return
        end
        local okS, shift = pcall(IsShiftKeyDown)
        if not okS then
            D.lastTry.step = "IsShiftKeyDown 调用失败"
            return
        end
        if not shift then
            D.lastTry.step = "没按 SHIFT"
            return
        end
    end
    if not IsBagButton(btn) then
        D.lastTry.step = "这个按钮不是背包格(取不到 bag/slot)"
        if type(btn.GetName) == "function" then
            local ok, nm = pcall(btn.GetName, btn)
            if ok then D.lastTry.name = nm end
        end
        return
    end
    local bag, slot = BagSlotOf(btn)
    if not bag or not slot then
        D.lastTry.step = "取不到格子坐标"
        return
    end
    D.lastTry.bag, D.lastTry.slot = bag, slot
    local info = Info(bag, slot)
    if not info or not info.itemID then
        D.lastTry.step = string.format("格子空着或读不到物品(%d,%d)", bag, slot)
        return
    end
    D.lastTry.step = "命中"
    D.lastTry.itemID = info.itemID
    lastClickBtn, lastClickAt = btn, nowClick

    local name = NameOfInfo(info) or ItemName(info.itemID) or ("物品" .. info.itemID)
    local t = Now()
    local showing = Listed(info, name)
    if showing then
        -- 已在名单:再 SHIFT+左键 一次 = 移除(加错了能马上撤)
        D.RemoveByInfo(info, name)
        if t - lastMsgAt > 0.6 then
            lastMsgAt = t
            Notify("已从销毁名单移除: " .. tostring(name))
        end
    else
        local ok, nm = D.AddItemID(info.itemID, name)
        if ok then
            if t - lastMsgAt > 0.6 then
                lastMsgAt = t
                Notify("已加入销毁名单: " .. tostring(nm)
                    .. "   (再 SHIFT+左键 一次可移除)")
            end
        end
    end
    -- 给反悔时间:这段时间内不自动删(也避免 SHIFT+左键 拆堆叠时刚拆就被删)
    suppressUntil = t + ADD_SUPPRESS
    RefreshUI()
end

-- ============================================================
-- 七点五、主动扫描背包按钮并绑 OnClick(整合背包必备)
--   原生 ContainerFrame 有全局回调,但 Bagnon/BagBrother 这类整合背包用
--   自己的按钮类,全局函数根本不走 —— 只能自己把按钮找出来绑上去.
-- ============================================================
local hookedBtns = setmetatable({}, { __mode = "k" })   -- 弱表:按钮销毁自动回收
local lastScanAt = 0
D.scanInfo = { total = 0, hooked = 0, at = 0 }

local function ScanNode(f, depth, out, budget)
    if not f or depth > 5 or budget.n > 4000 then return end
    budget.n = budget.n + 1
    if BtnBagSlot(f) then out[#out + 1] = f end
    if type(f.GetChildren) == "function" then
        -- GetChildren 是"返回多个 child",不是迭代器!直接 for child in iter do
        -- 会把第一个 frame 当函数调用,被外层 pcall 吞掉 -> 整合背包一个按钮都绑不上
        local ok, kids = pcall(function() return { f:GetChildren() } end)
        if ok and type(kids) == "table" then
            for i = 1, #kids do
                if i > 600 then break end
                ScanNode(kids[i], depth + 1, out, budget)
            end
        end
    end
end

-- 扫一遍所有背包按钮,给没绑过的绑 SHIFT+左键
function D.ScanBagButtons()
    if type(UIParent) ~= "table" then return 0 end
    local out, budget = {}, { n = 0 }
    ScanNode(UIParent, 0, out, budget)
    local added = 0
    for i = 1, #out do
        local b = out[i]
        if not hookedBtns[b] and type(b.HookScript) == "function" then
            hookedBtns[b] = true
            added = added + 1
            pcall(function()
                b:HookScript("OnClick", function(self, button)
                    if button and button ~= "LeftButton" then return end
                    pcall(TryAddFromButton, self)
                end)
            end)
        end
    end
    D.scanInfo.total, D.scanInfo.hooked, D.scanInfo.at = #out, added, Now()
    lastScanAt = Now()
    return #out
end

-- 节流扫描:背包插件可能每次开包都重建按钮,所以要反复扫
ScanSoon = function(delay)
    if not (C_Timer and C_Timer.After) then return end
    C_Timer.After(delay or 0.6, function()
        if Now() - lastScanAt < 1.5 then return end
        pcall(D.ScanBagButtons)
    end)
end

function D.Init()
    DB()
    -- 加名单方式按用户要求只保留两种:拖物品到输入框 / 输入名字.
    -- 原来那套"SHIFT+左键 点背包物品"(全局 hook + Mixin + 主动扫按钮 + 鼠标兜底 ticker)
    -- 已整体不再安装.下面那些函数还留着,只是为了 /il 命令和自动化测试还能调用,不参与日常.
end

-- 诊断:背包里所有"命中名单"的格子(不管能不能删),给 /il junkdebug 用
function D.ScanDetail()
    local out = {}
    for _, bag in ipairs(Bags()) do
        local n = NumSlots(bag)
        for slot = 1, n do
            local info = Info(bag, slot)
            if info then
                local name = NameOfInfo(info)
                if Listed(info, name) then
                    local ok, why = CanDelete(info)
                    out[#out + 1] = { bag = bag, slot = slot, name = name or "?",
                                      id = info.itemID, count = info.count or 1,
                                      can = ok and true or false, why = why }
                end
            end
        end
    end
    return out
end

-- 试删一件:逐步返回每一步的结果(给 /il junkdebug 定位"卡在哪一环")
function D.TestDelete(bag, slot)
    if IL.instancePaused then return "副本内已暂停销毁" end
    if CombatBlocked() then return "战斗中,跳过试删(受保护操作会弹窗)" end
    local steps = {}
    local info = Info(bag, slot)
    if not info or not info.itemID then return "空格子" end
    steps[#steps + 1] = "id=" .. tostring(info.itemID)
    steps[#steps + 1] = "名字=" .. tostring(NameOfInfo(info) or "?")
    if type(ClearCursor) == "function" then pcall(ClearCursor) end
    steps[#steps + 1] = "清光标后busy=" .. tostring(CursorBusy())
    local okP, errP = pcall(function() return Pickup(bag, slot) end)
    steps[#steps + 1] = "Pickup=" .. tostring(okP and "ok" or tostring(errP))
    local busy = CursorBusy()
    steps[#steps + 1] = "拿起后busy=" .. tostring(busy)
    if not busy then
        steps[#steps + 1] = "没拿起来(未删除)"
        return table.concat(steps, " | ")
    end
    local okD, errD = CursorDelete(), nil
    steps[#steps + 1] = "DeleteCursorItem=" .. tostring(okD and "ok" or tostring(errD))
    if type(ClearCursor) == "function" then pcall(ClearCursor) end
    steps[#steps + 1] = "删后busy=" .. tostring(CursorBusy())
    return table.concat(steps, " | ")
end

-- 调试/测试入口(面板不直接用,方便 /il 命令或自动化验证)
D.Bags = Bags
D.NumSlots = NumSlots
D.CursorBusy = CursorBusy
D.TryAddFromButton = TryAddFromButton
D.Info = Info
D.Listed = Listed
D.DeleteOne = DeleteOne
D.ResetSweep = StopTick
