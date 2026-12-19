-- InfiniteLeveling / Skinning.lua
-- 剥皮技能助手:
--   1) 自动读当前剥皮技能(涨点/学技能后自动更新,不用手输)
--   2) 按经典 60 级规则算出"现在能剥多少级的怪"
--   3) 和当前刷怪路线联动:这批怪能不能剥,还差多少点能剥到下一档
--
-- 剥皮规则(经典/怀旧服一致,本服 WoW Forever 沿用这一套):
--   怪物等级 <= 20:需求技能 =(怪级 - 10) x 10,最低 1 点
--   怪物等级 >  20:需求技能 = 怪级 x 5
-- 反推(本文件用的方向):
--   技能 <= 100:能剥的最高怪级 = 10 + 技能/10
--   技能 >  100:能剥的最高怪级 = 技能/5
--   于是 1 点能剥 1-10 级的怪,100 点能剥 20 级,300 点能剥 60 级,
--   与训练师四级上限(75 / 150 / 225 / 300)以及经典攻略表完全对得上.

local addonName, IL = ...

IL.Skin = {}
local S = IL.Skin

local NAME_CN = "剥皮"
local NAME_EN = "Skinning"

-- 训练层级(上限 / 学习前置).本服与经典一致.
S.RANKS = {
    { name = "学徒",   cap = 75,  skill = 0,   level = 1 },
    { name = "熟练工", cap = 150, skill = 50,  level = 10 },
    { name = "专家",   cap = 225, skill = 125, level = 20 },
    { name = "大师",   cap = 300, skill = 200, level = 35 },
}

-- 对照表用的技能档位(每 25 点一档,最后正好 300)
local TIERS = { 1, 25, 50, 75, 100, 125, 150, 175, 200, 225, 250, 275, 300 }

-- 每档大致能剥到的皮料(经典顺序,仅作参考提示)
local function LeatherHint(skill)
    if skill < 50 then return "轻皮" end
    if skill < 75 then return "轻皮/中皮" end
    if skill < 125 then return "中皮" end
    if skill < 150 then return "中皮/重皮" end
    if skill < 200 then return "重皮" end
    if skill < 225 then return "重皮/厚皮" end
    if skill < 275 then return "厚皮" end
    return "硬甲皮"
end

-- ============================================================
-- 规则换算
-- ============================================================
function S.MaxLevelForSkill(skill)
    skill = tonumber(skill) or 0
    if skill <= 0 then return 0 end
    if skill >= 100 then
        local lv = math.floor(skill / 5)
        if lv > 60 then lv = 60 end
        return lv
    end
    local lv = 10 + math.floor(skill / 10)
    if lv > 20 then lv = 20 end
    return lv
end

function S.SkillForLevel(level)
    level = math.floor(tonumber(level) or 0)
    if level <= 10 then return 1 end
    if level <= 20 then return (level - 10) * 10 end
    if level > 60 then level = 60 end
    return level * 5
end

-- 下一档(技能点上限 + 对应的怪级),已满级返回 nil
function S.NextTier(skill)
    skill = tonumber(skill) or 0
    for i = 1, #TIERS do
        if TIERS[i] > skill then
            return { skill = TIERS[i], level = S.MaxLevelForSkill(TIERS[i]) }
        end
    end
    return nil
end

-- 当前所属训练层级
function S.RankOf(skill)
    skill = tonumber(skill) or 0
    local cur = S.RANKS[1]
    for i = 1, #S.RANKS do
        if skill >= S.RANKS[i].skill then cur = S.RANKS[i] end
    end
    return cur
end

-- 对照表(13 档):{skill, level, leather}
function S.Tiers()
    local out = {}
    for i = 1, #TIERS do
        out[#out + 1] = {
            skill = TIERS[i],
            level = S.MaxLevelForSkill(TIERS[i]),
            leather = LeatherHint(TIERS[i]),
        }
    end
    return out
end

-- ============================================================
-- 读取当前剥皮技能
--   优先 GetProfessions + GetProfessionInfo(不受技能书折叠影响),
--   再退回遍历 GetNumSkillLines + GetSkillLineInfo.
--   全程 pcall:老客户端缺 API 时只是读不到,不会报错.
-- ============================================================
local cache, cacheAt = nil, 0
local TTL = 2

local function Now()
    if type(GetTime) == "function" then
        local ok, t = pcall(GetTime)
        if ok and type(t) == "number" then return t end
    end
    if type(time) == "function" then return time() end
    return 0
end

local function NameMatch(nm)
    if type(nm) ~= "string" then return false end
    if nm == NAME_CN or nm == NAME_EN then return true end
    if string.find(nm, NAME_CN, 1, true) then return true end
    return false
end

local function ReadFromProfessions()
    if type(GetProfessions) ~= "function" then return nil end
    local r = { pcall(GetProfessions) }
    if not r[1] then return nil end
    local list = {}
    if type(r[2]) == "table" then
        for _, v in pairs(r[2]) do
            if IL.Num and IL.Num(v) then list[#list + 1] = v end
        end
    else
        for i = 2, #r do
            if IL.Num and IL.Num(r[i]) then list[#list + 1] = r[i] end
        end
    end
    if #list == 0 or type(GetProfessionInfo) ~= "function" then return nil end
    for i = 1, #list do
        local pi = { pcall(GetProfessionInfo, list[i]) }
        if pi[1] and NameMatch(pi[2]) then
            -- 约定返回值:name, texture/icon, rank, maxRank
            local rank = IL.Num and IL.Num(pi[4]) or 0
            local max = IL.Num and IL.Num(pi[5]) or 0
            if rank > 0 then
                return { found = true, name = pi[2], skill = rank, max = (max > 0 and max or 300) }
            end
        end
    end
    return nil
end

local function ReadFromSkillLines()
    if type(GetNumSkillLines) ~= "function" or type(GetSkillLineInfo) ~= "function" then
        return nil
    end
    local okn, n = pcall(GetNumSkillLines)
    n = okn and IL.Num and IL.Num(n) or nil
    if not n or n <= 0 then return nil end
    for i = 1, n do
        local r = { pcall(GetSkillLineInfo, i) }
        if r[1] and not r[3] and NameMatch(r[2]) then
            -- 约定返回值:name, isHeader, isExpanded, rank, temp, modifier, maxRank
            local rank = IL.Num and IL.Num(r[5]) or 0
            local max = IL.Num and IL.Num(r[8]) or 0
            if rank > 0 then
                return { found = true, name = r[2], skill = rank, max = (max > 0 and max or 300) }
            end
        end
    end
    return nil
end

-- 返回 {found, name, skill, max, maxMob, range}
function S.Get(force)
    local now = Now()
    if not force and cache and (now - cacheAt) < TTL then return cache end
    local info = ReadFromProfessions() or ReadFromSkillLines()
    if type(info) ~= "table" then info = { found = false } end
    if info.found then
        info.maxMob = S.MaxLevelForSkill(info.skill)
        info.range = "Lv1-" .. tostring(info.maxMob)
        info.rankName = S.RankOf(info.skill).name
    else
        info.maxMob = 0
        info.range = "-"
        info.rankName = nil
    end
    cache, cacheAt = info, now
    return info
end

function S.Invalidate()
    cache, cacheAt = nil, 0
end

-- ============================================================
-- 提示文案(屏幕面板 / 后台面板共用)
--   mobLo/mobHi: 当前路线这批怪的真实怪级,可不传
-- 返回 {{text, kind}} 列表,kind: ok / warn / dim / danger
-- ============================================================
function S.Lines(mobLo, mobHi)
    local info = S.Get()
    if not info.found then
        return {
            { text = "未学剥皮 - 学了就能边打边剥,皮自用或卖店", kind = "warn" },
            { text = "找主城剥皮训练师学 + 买剥皮小刀放包里", kind = "dim" },
        }
    end

    local out = {}
    out[#out + 1] = {
        text = string.format("剥皮 %d/%d - 现在能剥 %d 级以下的怪",
            info.skill, info.max, info.maxMob),
        kind = "ok",
    }

    if mobLo and mobHi then
        if mobHi <= info.maxMob then
            out[#out + 1] = {
                text = string.format("当前怪 %d-%d 级 - 能剥,打完顺手剥", mobLo, mobHi),
                kind = "ok",
            }
        elseif mobLo <= info.maxMob then
            out[#out + 1] = {
                text = string.format("当前怪 %d-%d 级 - 只能剥 %d 级以下,高等级怪剥不了",
                    mobLo, mobHi, info.maxMob),
                kind = "warn",
            }
        else
            out[#out + 1] = {
                text = string.format("当前怪 %d-%d 级 - 只能剥 %d 级以下,剥皮偏低",
                    mobLo, mobHi, info.maxMob),
                kind = "warn",
            }
        end
    end

    local nt = S.NextTier(info.skill)
    if nt then
        out[#out + 1] = {
            text = string.format("再涨 %d 点到 %d - 就能剥 %d 级怪",
                nt.skill - info.skill, nt.skill, nt.level),
            kind = "dim",
        }
    else
        out[#out + 1] = { text = "已满 300 点 - 60 级以下的怪都能剥", kind = "dim" }
    end
    return out
end

-- 一行摘要(聊天框/分享用)
function S.SummaryText()
    local info = S.Get(true)
    if not info.found then return "未学剥皮" end
    local nt = S.NextTier(info.skill)
    if nt then
        return string.format("剥皮 %d/%d(%s),能剥 1-%d 级怪;再涨 %d 点到 %d 就能剥 %d 级.",
            info.skill, info.max, info.rankName or "?", info.maxMob,
            nt.skill - info.skill, nt.skill, nt.level)
    end
    return string.format("剥皮 %d/%d(%s),已满,60 级以下的怪都能剥.",
        info.skill, info.max, info.rankName or "?")
end

function S.Print()
    local info = S.Get(true)
    print("|cff8fbad1[纯打怪升级] 剥皮技能|r")
    print("  " .. S.SummaryText())
    if not info.found then
        print("  规则:怪物等级 20 以下需 (怪级-10)x10 点,21 级以上需 怪级x5 点.")
        print("  1 点能剥 1-10 级,100 点能剥 20 级,150 点能剥 30 级,300 点能剥 60 级.")
        return
    end
    local nt = S.NextTier(info.skill)
    print(string.format("  当前层级:%s(上限 %d).", info.rankName or "?", info.max))
    for i = 1, #S.RANKS do
        local k = S.RANKS[i]
        print(string.format("  %s:上限 %d,需技能 %d / 角色 %d 级.",
            k.name, k.cap, k.skill, k.level))
    end
    if nt then
        print(string.format("  再涨 %d 点到 %d:能剥 %d 级怪(%s).",
            nt.skill - info.skill, nt.skill, nt.level, LeatherHint(nt.skill)))
    end
    print("  提示:剥皮小刀放包里即可;只有野兽/龙类等尸体能剥,人形/亡灵/机械剥不了.")
end

-- 手动查某个技能点能剥到几级:/il skin 150
function S.CheckSkill(v)
    local sk = tonumber(v)
    if not sk then
        S.Print()
        return
    end
    if sk < 0 then sk = 0 end
    if sk > 300 then sk = 300 end
    local lv = S.MaxLevelForSkill(sk)
    local nt = S.NextTier(sk)
    print(string.format("|cff8fbad1[纯打怪升级]|r 剥皮 %d 点:能剥 1-%d 级怪(%s).",
        math.floor(sk), lv, LeatherHint(sk)))
    if nt then
        print(string.format("  再涨 %d 点到 %d:能剥 %d 级.",
            nt.skill - math.floor(sk), nt.skill, nt.level))
    end
    if sk <= 0 then
        print("  0 点 = 还没学剥皮.")
    end
end

function S.Init()
    S.Invalidate()
    -- 登录先读一次,把结果放进缓存,后面的 HUD/面板刷新直接用
    S.Get(true)
end
