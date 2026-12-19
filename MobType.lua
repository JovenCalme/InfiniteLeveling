-- InfiniteLeveling / MobType.lua
-- 怪物类型表(离线整理:QuestieDB 物种阵营 + 名字规则,已人工核对)
--   用途:推荐"本段可打怪"时优先可剥皮、且不会半血逃跑的怪.
--   经典 60 级只有 野兽(b) 和 龙类(d) 能剥皮;人型(h) 血少会逃跑,排最后;
--   小动物(c) 没经验,直接不进推荐列表.
--   u=亡灵 m=恶魔 e=元素 k=机械 o=其他(不可剥皮,但也不会逃跑)
local addonName, IL = ...
IL.MobType = {}
local MT = IL.MobType

local KIND = IL.Data.Names("Kind")

local LABEL = {
    b = "野兽", d = "龙类", c = "小动物", h = "人型",
    u = "亡灵", m = "恶魔", e = "元素", k = "机械", o = "其他",
}

-- 类型标记:b/d/c/h/u/m/e/k/o;表里没有的返回 nil
function MT.Kind(name)
    if type(name) ~= "string" then return nil end
    return KIND[name]
end

-- 能否剥皮:只有野兽和龙类
function MT.CanSkin(name)
    local k = MT.Kind(name)
    return k == "b" or k == "d"
end

function MT.IsCritter(name)
    return MT.Kind(name) == "c"
end

-- 推荐权重:0=可剥皮(最优) 1=不可剥皮但不会逃跑 2=人型(血少会逃跑) 3=小动物(不推荐)
function MT.Rank(name)
    local k = MT.Kind(name)
    if k == "b" or k == "d" then return 0 end
    if k == "c" then return 3 end
    if k == "h" then return 2 end
    if k then return 1 end
    return 1                      -- 表里没有:按普通怪处理,不硬排除
end

function MT.Label(name)
    local k = MT.Kind(name)
    -- 没收录也不能留空白:空白看起来像"漏标",用"未收录"明确区分
    return (k and LABEL[k]) or "未收录"
end

-- 给 UI 用的一行标签:名字 + 等级 + 类型(+可剥皮标记)
function MT.Tag(name)
    local k = MT.Kind(name)
    if not k then return "未收录" end
    if k == "b" or k == "d" then return LABEL[k] .. "·可剥皮" end
    return LABEL[k]
end

-- 诊断:列出本段列表里"类型表没收录"的怪(正常情况下应该为空)
function MT.Missing(seg)
    local list = {}
    local ok, mobs = pcall(function()
        return IL.Core and IL.Core.GetSegMobs and IL.Core.GetSegMobs(seg, "map")
    end)
    if not ok or type(mobs) ~= "table" then return list end
    for i = 1, #mobs do
        local nm = mobs[i] and mobs[i].name
        if nm and not KIND[nm] then list[#list + 1] = nm end
    end
    return list
end

function MT.Count()
    return IL.Data.Load("Kind")
end

