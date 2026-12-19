-- 营地情报只调整排序，不修改经验预测、血量或导航坐标。
local _, IL = ...
local S = {}
IL.Strategy = S
S.modes = {{"auto","智能"},{"solo","单刷"},{"aoe","群刷"},{"safe","稳妥"},{"skin","剥皮"}}
local affinity = {
    WARRIOR={"melee","safe"}, ROGUE={"melee","cloth"}, PALADIN={"melee","safe"},
    DRUID={"melee","caster","skinning"}, SHAMAN={"melee","caster"},
    MAGE={"caster","cloth"}, PRIEST={"caster","cloth"},
    WARLOCK={"caster","pet","cloth"}, HUNTER={"ranged","pet","skinning"},
}
local function clock() return GetTime and GetTime() or 0 end
local function check(fn,...)
    if not fn then return false end
    local ok,value = pcall(fn,...)
    return ok and not (issecretvalue and issecretvalue(value)) and value == true
end
function S.Context(level)
    local _,class
    if UnitClass then _,class = UnitClass("player") end
    local mode = IL.DB.grindStyle or "auto"
    if mode=="auto" then
        local blizzard = class=="MAGE" and level>=20 and
            C_SpellBook and check(C_SpellBook.IsSpellKnown,10)
        mode = blizzard and "aoe" or "solo"
    end
    return {style=mode, level=level, tags=affinity[class], group=check(_G.IsInGroup), time=clock()}
end

-- 仅本次会话，同一地图的同种怪临时跳过。没有备选时不接受跳过。
local skips = {}
function S.Skipped(map,id)
    local row=skips[map]
    return row and row[id] and row[id]>clock()
end
function S.Toggle(map,id)
    if not map or not id then return end
    skips[map]=skips[map] or {}
    if S.Skipped(map,id) then skips[map][id]=nil else skips[map][id]=clock()+600 end
end
function S.Clear(map) skips[map]=nil end
function S.HasSkip(map)
    for id in pairs(skips[map] or {}) do if S.Skipped(map,id) then return true end end
end

local function intel(m,level)
    if IL.CampIntel and m.mapID and m.x and m.y and not m.noPos then
        return IL.CampIntel.Get(m.mapID,m.x,m.y,level,m.npcID)
    end
end
function S.Intel(m) return intel(m,IL.PlayerLevel()) end

-- 连续击杀的近期周期只惩罚持续变慢的目标，不把挂机或换图算作刷新变慢。
local recent = {}
function S.Cycle(id,level,dt)
    local t=clock()
    if not recent[id] or recent[id].level~=level or t-recent[id].time>90 then
        recent[id]={level=level,avg=dt,n=0}
    end
    local r=recent[id]
    r.avg,r.n,r.time=r.avg*.55+dt*.45,r.n+1,t
end
function S.Grade(c,ctx,cycle)
    local data = intel(c,ctx.level)
    c.intel,c.slow=data,nil
    local mode=ctx.style
    local score,reason=0,nil
    if data then
        if data.affinity and data.affinity>0 then
            score=score+math.min(.09,.015*data.affinity)
            reason="适合本职业"
        elseif not data.affinity then
            for _,tag in ipairs(ctx.tags or {}) do
                if data[tag] then score=score+.045;reason="适合本职业";break end
            end
        end
        if data.fast then score=score+.04; reason="刷新较快" end
        if data.group and not ctx.group then score=score-.32 end
        if data.dangerous then score=score-.06 end
        if mode=="solo" and data.single then score=score+.10; reason="适合单刷" end
        if mode=="aoe" then
            if data.aoe then score=score+.24;reason="适合群刷"
            elseif data.dense then score=score+.08;reason="刷点密集" end
            if data.runner or data.healer then score=score-.06 end
        elseif mode=="safe" then
            if data.safe then score=score+.15;reason="风险较低" end
            if data.risk or data.dangerous then score=score-.24 end
        end
        if data.approx or data.confidence~="confirmed" then score=score*.5 end
    end
    -- 无营地标签时，同一坐标的多个怪种可作为群刷线索，不计入实测经验。
    if mode=="aoe" and c.sharedPoint and not data then
        score=score+.14
        reason="多种怪同点"
    end
    if mode=="safe" then
        score=score-.12*math.max(0,c.hi-ctx.level)
        if c.hi<ctx.level then score=score+.10;reason="等级较低" end
    elseif mode=="skin" and c.canSkin then score=score+.32;reason="可剥皮" end
    local r=recent[c.npcID]
    local slow=1
    if r and r.level==ctx.level and r.n>=4 and ctx.time-r.time<120 and r.avg>cycle*1.25 then
        slow=math.max(.65,cycle/r.avg)
        c.slow=true
    end
    -- 实测充分后，减少职业先验。保留玩家主动选择的偏好。
    local decay=IL.DB.grindStyle and IL.DB.grindStyle~="auto" and .4 or .8
    local bias=math.max(-.55,math.min(.4,score))*(1-decay*math.min(c.samples/8,1))
    c.score=c.rate*(1+bias)*slow
    c.cycle=cycle
    c.reason=reason or (c.samples>=5 and "实测推算" or "预计效率")
end

-- 在营地附近持续移动但没有击杀才降权。脱离营地、挂机和战斗都不累计。
local watch
function S.Watch(target)
    if not target or not IL.DB.navFollow or not IL.Nav or not IL.Nav.GetPlayerPos
        or not GetUnitSpeed or not IL.APINum or (IL.APINum(GetUnitSpeed,"player") or 0)<=0
        or check(UnitIsAFK,"player") or check(UnitIsDeadOrGhost,"player") then watch=nil; return end
    local ok,map,x,y=pcall(IL.Nav.GetPlayerPos)
    if not ok then watch=nil; return end
    if map~=target.mapID or not x or not y or (x-target.x)^2+(y-target.y)^2>9 then watch=nil;return end
    local t=clock()
    if not watch or watch.id~=target.npcID or watch.map~=map or t-watch.last>6 then
        watch={map=map,id=target.npcID,start=t}
    end
    watch.last=t
    if t-watch.start>=90 then watch=nil;return true end
end
function S.ResetWatch() watch=nil end
