local _, IL = ...

local Intel = {}
IL.CampIntel = Intel

-- 每张地图的营地按需加载，职业顺序对应原始推荐表。
local maps = IL.Data.Tables("Intel", 4)
-- 老营地表中 -1 代表海加尔山，地图预览必须使用无限服的真实 UiMap ID。
local function rowsForMap(map)
    return maps[map == 2482 and -1 or map] or {}
end
local flagNames = {
    "aoe", "dense", "safe", "dangerous", "single", "group", "fast", "caster",
    "ranged", "runner", "healer", "melee", "skinning", "pet", "cloth",
}

local function includes(ids, npcID)
    for _, id in ipairs(ids) do
        if id == npcID then return true end
    end
    return false
end

-- 在地图上浏览所有营地。只有地点、怪种、等级、职业和阵营都符合时才影响自动推荐。
local zones = IL.Data.Load("Intel-Zones") or {}
for i, id in ipairs(zones) do
    if id == -1 then zones[i] = 2482 end
end
Intel.zones = zones
local classes = {DRUID=1,HUNTER=2,MAGE=3,PALADIN=4,PRIEST=5,ROGUE=6,SHAMAN=7,WARLOCK=8,WARRIOR=9}
local function classIndex()
    if not UnitClass then return end
    local _,token = UnitClass("player")
    return classes[token]
end

local function fit(row, class)
    if not class or not row[14] then return 0 end
    local v=row[14]:sub(class,class)
    if v=="x" then return -1 end
    return v:byte()-65
end

local function eligible(row, level, class)
    local faction=IL.DB and IL.DB.faction
    return (row[11]==0 or row[11]==1 and faction=="Alliance" or row[11]==2 and faction=="Horde")
        and row[6]~=3 and fit(row,class)>=0
        and (not level or level>=row[4]-1 and level<=row[5]+1)
end

local function describe(row, class)
    local out={confidence=({"confirmed","likely","unverified"})[row[6]], approx=row[7]==1,
        lo=row[4],hi=row[5],name=row[10]~="无" and row[10] or nil,
        risk=row[9]~="无" and row[9] or nil, mobs=row[13], affinity=fit(row,class)}
    for i,key in ipairs(flagNames) do out[key]=row[8]:sub(i,i)=="1" end
    return out
end

function Intel.Get(mapID,x,y,level,npcID)
    if type(mapID)~="number" or type(x)~="number" or type(y)~="number"
        or not (x>0 and x<100 and y>0 and y<100) then return end
    local best,second,nearest,class=nil,math.huge,math.huge,classIndex()
    for _,row in ipairs(rowsForMap(mapID)) do
        if row[1]>0 and eligible(row,level,class) and (not npcID or includes(row[12],npcID)) then
            local d=(x-row[1])^2+(y-row[2])^2
            if d<=row[3]^2 then
                if d<nearest then best,nearest,second=row,d,nearest
                elseif d<second then second=d end
            end
        end
    end
    if best and math.sqrt(second)-math.sqrt(nearest)>=.5 then return describe(best,class) end
end

-- 只在同种怪的代表点不在营地时补用已核对刷点，不能用攻略中心点替代刷点。
function Intel.Point(map,id,x,y,level,distance)
    local best,sec,class=nil,math.huge,classIndex()
    for _,row in ipairs(rowsForMap(map)) do
        if row[15] and #row[15]>0 and eligible(row,level,class) then
            for _,pt in ipairs(row[15]) do
                if pt[1]==id then
                    if (x-row[1])^2+(y-row[2])^2<=row[3]^2 then return end
                    local t=distance(pt[2],pt[3])
                    if t<sec then best,sec=pt,t end
                end
            end
        end
    end
    if best then return best[2],best[3],sec end
end

-- 同区的同名怪只作查阅线索，不能把异地风险或加分带入评分。
function Intel.Reference(map,id)
    if not map or not id then return end
    for _,row in ipairs(maps[map] or {}) do
        if eligible(row,nil,nil) and includes(row[12],id) then return row[10] end
    end
end

local labels={[-1]="海加尔山",[-2]="辛德拉斯",[1430]="逆风小径",[1438]="泰达希尔",
    [1441]="千针石林",[1451]="希利苏斯",[2521]="泽弗拉斯岛"}
function Intel.ZoneName(id)
    return labels[id] or IL.ZoneData.GetName(id) or "本区"
end

function Intel.Guide(map,level,style,group)
    local list,class={},classIndex()
    for index,row in ipairs(rowsForMap(map)) do
        local info=describe(row,class)
        info.index,info.map=index,map
        if row[1]>0 then info.x,info.y=row[1],row[2] end
        info.faction=({[1]="联盟",[2]="部落"})[row[11]]
        info.fits=eligible(row,level,class)
        local lo,hi=info.lo,info.hi
        local gap=math.max(0,lo-level,level-hi)
        local score=gap>0 and -gap*6 or 4-math.abs(level-(lo+hi)/2)/math.max(1,hi-lo)*4
        if level==hi then score=score-2 end
        if style=="safe" then
            score=score+(info.safe and 4 or 0)-(info.dangerous and 3 or 0)
        elseif info.fast or info.dense then score=score+4 end
        if style=="aoe" and info.aoe then score=score+4
        elseif style=="skin" and info.skinning then score=score+4
        elseif style~="aoe" and info.single then score=score+2 end
        if info.group then score=score+(group and 5 or -9) end
        info.score=score+info.affinity+(row[6]==1 and 2 or row[6]==3 and -3 or 0)
        list[#list+1]=info
    end
    table.sort(list,function(a,b)
        if a.fits~=b.fits then return a.fits end
        if a.score~=b.score then return a.score>b.score end
        return a.index<b.index
    end)
    return list
end
