-- 五天路线确定地图和等级段，动态目标只保存在本次会话，不写入手选存档。
local _, IL = ...
local E, C = {}, IL.Core
local S = IL.Strategy
IL.Efficiency = E
local active, lastSeg, lastLevel, pendingLevel, nextCheck, dirty
local pendingRefresh
local function now() return GetTime and GetTime() or 0 end

function E.Locked(seg)
    local key = C.GetSegKey(seg)
    local db = IL.DB
    return key and ((db.mobPick and db.mobPick[key]) or
        (db.customPoints and db.customPoints[key .. "-1"]))
end

function E.Get(seg)
    local db = IL.DB
    if active and db.routeMode == "optimal" and seg == lastSeg and db.dynamicMobs ~= false and not E.Locked(seg) then
        local gap = C.RequiredLevelGap(db)
        if gap == 0 or C.MobWithinGap(active, IL.PlayerLevel(), gap) then return active end
    end
end

-- 只保留当前等级的数据，减少换装备及等级惩罚变化带来的偏差。
local lastKill, lastID, lastSerial
function E.Record(id, level, xp, secs, serial)
    if not id or id <= 0 or not level or not xp or xp <= 0 or not secs or secs < .4 or secs > 120 then return end
    local db, t = IL.DB, now()
    local sample = db.mobEfficiency
    if not sample or sample.level ~= level then
        if sample and sample.level > level then return end
        sample = {level=level, mobs={}}
        db.mobEfficiency = sample
        lastKill, lastID = nil, nil
    end
    local row = sample.mobs[id] or {n=0, xp=0, fight=0, cycles=0, total=0}
    sample.mobs[id] = row
    row.n, row.xp, row.fight = row.n + 1, row.xp + xp, row.fight + secs
    local dt = lastKill and t - lastKill
    -- 两条可识别样本之间还打过其他怪时，整段时间不能归给同一种怪。
    local adjacent=not serial or lastSerial and serial==lastSerial+1
    if adjacent and lastID == id and dt and dt >= secs and dt <= 90 then
        if S then S.Cycle(id,level,dt) end
        row.cycles, row.total = row.cycles + 1, row.total + dt
    end
    lastID, lastKill, lastSerial = id, t, serial
    dirty = true
end

local function valid(x,y)
    return x and y and x > 0 and y > 0 and x < 100 and y < 100
end

-- 一种怪可能有多个营地。采集点只在相邻点形成小群时参与，防止导航追逐孤立的路过点。
local function camp(m, rec, distance)
    local x,y = m.x,m.y
    local travel = distance(x,y)
    local best = travel
    local pts = rec and rec.pts
    if pts and #pts >= 3 then
        for _,p in ipairs(pts) do
            if valid(p[1],p[2]) then
                local near = 0
                for _,q in ipairs(pts) do
                    if valid(q[1],q[2]) and (q[1]-p[1])^2 + (q[2]-p[2])^2 <= 16 then near = near + 1 end
                end
                if near >= 3 then
                    local sec = distance(p[1],p[2])
                    local cost = sec - math.min(near,8)*2
                    if cost < best then x,y,travel,best = p[1],p[2],sec,cost end
                end
            end
        end
    end
    return x,y,travel
end

-- 同一片营地往往混刷多种怪。按连续计时击杀学习找怪耗时，脱离营地或长时间停顿即清空。
local pace
local function recordGap(level,secs)
    if not IL.Nav or not IL.Nav.GetPlayerPos then return end
    local ok,map,x,y=pcall(IL.Nav.GetPlayerPos)
    if not ok or not map or not valid(x,y) then pace=nil;return end
    local t=now()
    if not pace or pace.map~=map or pace.level~=level or t-pace.last>90
        or (x-pace.x)^2+(y-pace.y)^2>64 then
        pace={map=map,level=level,x=x,y=y,last=t,gaps={}}
        return
    end
    local gap=t-pace.last-secs
    pace.last=t
    if gap<0 or gap>45 then return end
    local gaps=pace.gaps
    gaps[#gaps+1]=gap
    if #gaps>11 then table.remove(gaps,1) end
    if #gaps>=4 then
        local sorted={unpack(gaps)}
        table.sort(sorted)
        pace.median=sorted[math.ceil(#sorted/2)]
        dirty=true
    end
end

local function evaluate(m, level, records, samples, distance, dps, ctx)
    local id = m.npcID
    local lo,hi = m.lo,m.hi or m.lo
    if not id or (m.n and m.n < 2) or not lo or lo <= 0 or lo > level+2 or hi > level+3
        or m.noPos or not valid(m.x,m.y) or m.kind=="c" or C.IsMobSkipped(m.name) then return end
    -- 等级差已启用时，按所填差值筛选，保留经验值检查排除灰名怪。
    if ctx.levelGap > 0 then
        if not C.MeetsLevelGap(hi, level, ctx.levelGap) then return end
    elseif hi < level - 3 then
        return
    end
    local rec = records and records[id]
    if (rec and rec.cn or m.clsCode or 0) ~= 0 then return end
    local hp = rec and rec.hp or m.hp
    if not hp or hp <= 0 then hp = IL.ZoneData.health and IL.ZoneData.health[id] end
    local r = samples and samples[id]
    if not r and (not hp or hp < math.max(5,lo*3)) then return end
    local xp = (C.EstimateMobXP(level,lo) + C.EstimateMobXP(level,hi)) / 2
    if xp <= 0 then return end
    -- 首次估算用血量、等级差和刷点数。后者只作弱提示，不能等同于实际刷新速度。
    local fight = (hp or 0)/dps * (1 + .15*math.max(0,hi-level))
    local gap = 2 + 8/math.sqrt(math.max(1, m.n or 0))
    if r then
        local weight = math.min(1,r.n/6)
        xp = xp + weight*(r.xp/r.n-xp)
        fight = fight + (hp and weight or 1)*(r.fight/r.n-fight)
    end
    local x,y,travel = camp(m,rec,distance)
    local intel=IL.CampIntel
    if intel and intel.Point and x==m.x and y==m.y then
        local cx,cy,seconds=intel.Point(m.mapID or ctx.map,id,x,y,level,distance)
        if cx and (seconds<=travel or seconds<=travel+30 and (not r or r.n<3)) then
            x,y,travel=cx,cy,seconds
        end
    end
    if pace and pace.median and pace.level==level and pace.map==ctx.map
        and now()-pace.last<=90 and (x-pace.x)^2+(y-pace.y)^2<=64 then
        local weight=math.min(.85,#pace.gaps/10)
        gap=gap+weight*(pace.median-gap)
    end
    local cycle = fight + gap
    if r and r.cycles > 0 then
        cycle = cycle + math.min(1,r.cycles/5)*(r.total/r.cycles-cycle)
    end
    travel=travel+ctx.transfer
    local rate = xp * math.max(0,900-travel) / math.max(1,cycle) * 4
    if rate <= 0 then return end
    local candidate={name=m.name, clientName=m.clientName, npcID=id, mapID=m.mapID or ctx.map, x=x, y=y,
        lo=lo, hi=hi, rate=rate, samples=r and r.n or 0, travel=travel, canSkin=m.canSkin, score=rate,
        preferredKind=ctx.preferHumanoid and m.kind=="h" and 1 or 0}
    candidate.cycle=cycle
    return candidate
end

function E.Choose(seg, level, previous)
    local step = seg.steps and seg.steps[1]
    local map = seg.mapID or (step and step.mapID)
    if not map or not step or level >= 60 or level < 1 then return end
    -- 手选路段只固定地图。即使提前到达，也按角色实际等级筛选每种怪。
    local selected = IL.DB.forceMap == map and IL.DB.routeKey and IL.DB.routeKey == C.GetSegKey(seg)
    if not selected and (level < seg.minL or level > seg.maxL) then return end
    local ctx = S and S.Context(level) or {}
    ctx.map,ctx.transfer=map,0
    ctx.levelGap = C.RequiredLevelGap(IL.DB)
    ctx.preferHumanoid = IL.DB.preferHumanoid == true
    if IL.Travel then
        local from=IL.Travel.PlayerMap()
        if from and from~=map then
            ctx.transfer=IL.Travel.Estimate(from,map,level,IL.DB.faction) or 0
        end
    end
    local data = ILRDB and ILRDB.scan and ILRDB.scan.maps and ILRDB.scan.maps[map]
    local records = data and data.mobs
    local history = IL.DB.mobEfficiency
    local samples = history and history.level == level and history.mobs
    local distance = IL.Nav and IL.Nav.TravelTime and IL.Nav.TravelTime(map) or function() return 0 end
    local mobs = C.GetSegMobs(seg)
    local damage,seconds = 0,0
    if samples then
        for _,m in ipairs(mobs) do
            local r = samples[m.npcID]
            local rec = records and records[m.npcID]
            local hp = rec and rec.hp or (IL.ZoneData.health and IL.ZoneData.health[m.npcID])
            if r and hp and hp>0 then damage,seconds = damage + hp*r.n,seconds + r.fight end
        end
    end
    local dps = seconds>0 and damage/seconds or (level*2+5)
    local ranked,old={},nil
    -- 群刷只统计已通过等级、血量、跳过等筛选的同点怪种。
    local shared = ctx.style=="aoe" and {}
    for _,m in ipairs(mobs) do
        if not S or not S.Skipped(map,m.npcID) then
            local candidate=evaluate(m,level,records,samples,distance,dps,ctx)
            if candidate then
                ranked[#ranked+1]=candidate
                if shared then
                    local key=candidate.x..":"..candidate.y
                    local other=shared[key]
                    if other and other.npcID~=candidate.npcID then
                        other.sharedPoint,candidate.sharedPoint=true,true
                    else
                        shared[key]=candidate
                    end
                end
                if previous and previous.npcID==candidate.npcID then old=candidate end
            end
        end
    end
    if S then
        for _,v in ipairs(ranked) do S.Grade(v,ctx,v.cycle) end
    end
    table.sort(ranked,function(a,b)
        if a.preferredKind~=b.preferredKind then return a.preferredKind>b.preferredKind end
        if a.score~=b.score then return a.score>b.score end
        if (a.canSkin==true)~=(b.canSkin==true) then return a.canSkin==true end
        return a.npcID<b.npcID
    end)
    local best=ranked[1]
    if not best then return end
    if old and old.preferredKind == best.preferredKind then
        -- 同种怪换点也要超过 15%，否则沿用原坐标与对应的情报。
        if old.x~=previous.x or old.y~=previous.y then
            local travel=distance(previous.x,previous.y)+ctx.transfer
            local keep={}
            for k,v in pairs(old) do keep[k]=v end
            keep.x,keep.y,keep.travel=previous.x,previous.y,travel
            keep.rate=old.rate*math.max(0,900-travel)/(900-old.travel)
            keep.score,keep.sharedPoint=keep.rate,nil
            if S then S.Grade(keep,ctx,old.cycle) end
            if best.score<keep.score*1.15 then best=keep end
        elseif best.score<old.score*1.15 then best=old end
    end
    best.alternatives={}
    for _,v in ipairs(ranked) do
        if v.npcID~=best.npcID then
            best.alternatives[#best.alternatives+1]=v
            if #best.alternatives==2 then break end
        end
    end
    return best
end

-- 只在五天路线有重叠的等级内比较跨区收益，未知路程时沿用原路线。
local preferred
function E.RouteIndex(plan,index,level)
    if preferred and preferred.level==level and IL.DB.dynamicMobs~=false
        and plan[preferred.index]==preferred.seg and not E.Locked(plan[index]) then
        return preferred.index
    end
    return index
end
local function compareRoutes(level,db)
    preferred=nil
    if not IL.Travel or db.routeMode~="optimal" or db.forceMap or db.dynamicMobs==false or level>=60 then return end
    local base,index,plan=C.GetOptimalRoute(level,db.faction)
    if not base or base.mining or not plan or E.Locked(base) then return end
    local from=IL.Travel.PlayerMap()
    if not from then return end
    local dest=base.mapID or (base.steps[1] and base.steps[1].mapID)
    local customPreference = C.RequiredLevelGap(db) > 0 or db.preferHumanoid == true
    local main, evaluatedBase, best
    for i,alt in ipairs(plan) do
        local map=alt.mapID or (alt.steps[1] and alt.steps[1].mapID)
        if i~=index and map~=dest and (map==from or dest==from) and level>=alt.minL and level<=alt.maxL
            and not (db.startLine=="Shared" and level>=31 and alt.minL<31)
            and not E.Locked(alt) and IL.Travel.Estimate(from,map==from and dest or map,level,db.faction) then
            if not evaluatedBase then main, evaluatedBase = E.Choose(base, level), true end
            local other = E.Choose(alt,level)
            local wins
            if other then
                if not main then
                    wins = customPreference
                elseif other.preferredKind ~= main.preferredKind then
                    wins = other.preferredKind > main.preferredKind
                else
                    local threshold = map == from and 1/1.15 or 1.15
                    wins = other.score > main.score * threshold
                end
            end
            if wins and (not best or other.preferredKind > best.preferredKind
                or (other.preferredKind == best.preferredKind and other.score > best.score)) then
                preferred={seg=alt,index=i,level=level}
                if not customPreference then return end
                best=other
            end
        end
    end
end

function E.InCombat()
    return (IL.Leveling and IL.Leveling.InCombat and IL.Leveling.InCombat())
        or (IL.InCombat and IL.InCombat())
end

function E.Refresh(level,reason)
    if IL.instancePaused then return end
    -- 切换偏好不能冒充升级，否则脱战时会误清手选路段。
    if E.InCombat() then
        pendingRefresh = true
        return
    end
    local db = IL.DB
    level = level or IL.PlayerLevel()
    if not level or not db then return end
    local deferred = pendingLevel ~= nil or pendingRefresh
    local reselect = pendingRefresh or reason=="style" or reason=="scope"
    pendingLevel,pendingRefresh,dirty,nextCheck = nil,nil,false,now()+30
    compareRoutes(level,db)
    local seg = C.GetActiveRoute(level,db.faction,db)
    local target
    if seg and not seg.mining and db.dynamicMobs ~= false and db.routeMode=="optimal" and not E.Locked(seg) then
        target = E.Choose(seg,level,not reselect and seg==lastSeg and active or nil)
    end
    local reorder = false
    if active and target then
        for i=1,2 do
            local a,b=active.alternatives[i],target.alternatives[i]
            if (a and a.npcID)~=(b and b.npcID) then reorder=true end
        end
    end
    local changed = deferred or seg~=lastSeg or lastLevel~=level or (target and target.npcID)~=(active and active.npcID)
        or (target and (target.x~=active.x or target.y~=active.y))
    local nav = IL.Nav
    if lastSeg ~= seg and lastSeg and lastSeg.mining and nav and nav.LeaveMiningSegment then
        local preview = not db.navFollow and seg and nav.HasHold(lastSeg)
        nav.LeaveMiningSegment(lastSeg)
        if preview then nav.SetFocusStep(seg,1,db.faction) end
    end
    active,lastSeg,lastLevel = target,seg,level
    if changed or reorder then C.ClearMobCache() end
    if changed and S then S.ResetWatch() end
    if reason=="route" or not seg then return end
    if changed and db.navFollow and nav and nav.OnMobPick and nav.FollowActive and not (nav.HasHold and nav.HasHold(seg)) then
        if seg.mining then
            -- 同段升级沿用当前矿洞，只有换段时才从头导航。
            if not nav.FollowActive(seg,db.faction) and nav.SetFocusStep then
                nav.SetFocusStep(seg,1,db.faction)
            end
        else
            if not nav.OnMobPick(seg) then nav.FollowActive(seg,db.faction) end
            if nav.SetFocusStep then nav.SetFocusStep(seg,1,db.faction) end
        end
    end
    if changed or reorder then
        if changed and IL.WorldMap and IL.WorldMap.OnMobPick then IL.WorldMap.OnMobPick() end
        if IL.UI and IL.UI.IsShown and IL.UI.IsShown() then
            if changed then IL.UI.SetMobPage(1) end
            IL.UI.Refresh()
        end
        if IL.HUD and IL.HUD.Refresh then IL.HUD.Refresh() end
    end
end

function E.Pending()
    return pendingRefresh
end

function E.OnLevelUp(level)
    pendingLevel = level
    E.Tick()
end

function E.Tick()
    if IL.instancePaused or not IL.DB or IL._levelTransition or E.InCombat() or (IL.Travel and IL.Travel.FlightHint and IL.Travel.FlightHint()) then
        if S then S.ResetWatch() end
        return
    end
    local level = pendingLevel or IL.PlayerLevel()
    if not level then return end
    local db=IL.DB
    if pendingLevel and db.routeMode=="optimal" and db.forceMap and db.routeKey then
        local s=C.GetRouteByKey(db.routeKey)
        if s and level>s.maxL and not E.Locked(s) then
            db.routeKey, db.forceMap = nil, nil
            if IL.Nav and IL.Nav.ClearHold then IL.Nav.ClearHold() end
        end
    end
    local seg = C.GetActiveRoute(level,db.faction,db)
    local target=E.Get(seg)
    if S then
        if pendingRefresh or not target or not target.alternatives[1] or (IL.Nav and IL.Nav.HasHold and IL.Nav.HasHold(seg)) then
            S.ResetWatch()
        elseif S.Watch(target) then
            S.Toggle(target.mapID,target.npcID)
            dirty=true
        end
    end
    if pendingRefresh or pendingLevel or lastLevel~=level or lastSeg~=seg or dirty or now()>=(nextCheck or 0) then
        E.Refresh(level,"tick")
    end
end

do
    local window = 1.25
    local kills, messages, deaths, used = {}, {}, {}, {}
    local function safe(value, kind)
        return (not issecretvalue or not issecretvalue(value)) and type(value) == kind
    end

    local function pattern(key)
        local format = _G[key]
        if type(format) ~= "string" then return end
        local parts, order, offset = {"^"}, {}, 1
        local function literal(s) return (s:gsub("(%W)", "%%%1")) end
        while true do
            local a, b, position, spec = format:find("%%(%d*%$?)([sd%%])", offset)
            if not a then break end
            parts[#parts + 1] = literal(format:sub(offset, a - 1))
            if spec == "%" then
                parts[#parts + 1] = "%%"
            else
                order[#order + 1] = tonumber(position:match("%d+")) or (#order + 1)
                parts[#parts + 1] = spec == "d" and "([0-9]+)" or "(.+)"
            end
            offset = b + 1
        end
        parts[#parts + 1] = literal(format:sub(offset)) .. "$"
        return {p = table.concat(parts), order = order}
    end

    local formats = {}
    for _, key in ipairs({"COMBATLOG_XPGAIN_FIRSTPERSON", "COMBATLOG_XPGAIN_EXHAUSTION1", "COMBATLOG_XPGAIN_EXHAUSTION2"}) do
        local format = pattern(key)
        if format then formats[#formats + 1] = format end
    end
    local function prune(list, now)
        while list[1] and (now - list[1].at > window or #list > 12) do table.remove(list, 1) end
    end
    local function unique(list, predicate)
        local match
        for i, entry in ipairs(list) do
            if predicate(entry) then
                if match then return end
                match = i
            end
        end
        return match
    end
    local function learn(now)
        prune(kills, now); prune(messages, now); prune(deaths, now)
        for guid, at in pairs(used) do if now - at > 8 then used[guid] = nil end end
        for di = #deaths, 1, -1 do
            local d = deaths[di]
            local mi = unique(messages, function(m) return m.name == d.name end)
            local m = mi and messages[mi]
            local ki = m and unique(kills, function(k)
                return (not k.guid or k.guid == d.guid)
                    and (k.raw and k.raw == m.xp or not k.raw and (k.base == m.base or k.base == m.xp))
                    and unique(deaths, function(other) return other.name == m.name end) ~= nil
            end)
            if ki and not used[d.guid] then
                local k = table.remove(kills, ki)
                table.remove(messages, mi)
                table.remove(deaths, di)
                used[d.guid] = now
                -- 优先使用消息中列出的奖励。普通消息只给总数时按本次双倍额度扣减。
                local base = m.base < m.xp and m.base or k.base
                E.Record(d.id, k.level, base, k.secs, k.serial)
            end
        end
    end
    function E.ObserveDeath(guid, name)
        if not safe(guid, "string") or not safe(name, "string") or name == "" then return end
        local id = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-%x+$")
        if not id then return end
        local now = GetTime()
        if used[guid] and now - used[guid] <= 8 then return end
        prune(deaths, now)
        for _, d in ipairs(deaths) do if d.guid == guid then return end end
        deaths[#deaths + 1] = {guid = guid, id = tonumber(id), name = name, at = now}
        learn(now)
    end
    local aliveTarget
    function E.ObserveTarget()
        if not (UnitIsDead and UnitGUID and UnitName) then return end
        local dead = UnitIsDead("target")
        local guid = UnitGUID("target")
        if issecretvalue and issecretvalue(guid) then return end
        if not safe(dead, "boolean") or type(guid) ~= "string" then return end
        if not dead then aliveTarget = guid
        elseif aliveTarget == guid then
            aliveTarget = nil
            local name = UnitName("target")
            if issecretvalue and issecretvalue(name) then return end
            E.ObserveDeath(guid, name)
        end
    end
    function E.ObserveXPMessage(msg)
        if not safe(msg, "string") then return end
        for _, f in ipairs(formats) do
            local values, bytes = {}, {msg:match(f.p)}
            for i, index in ipairs(f.order) do values[index] = bytes[i] end
            local xp, rest = tonumber(values[2]), tonumber(values[3]) or 0
            if values[1] and xp and xp > rest then
                messages[#messages + 1] = {name = values[1], xp = xp, base = xp - rest, at = GetTime()}
                E.ObserveTarget()
                learn(GetTime())
                return
            end
        end
    end
    function E.PauseForInstance()
        kills,messages,deaths,used={},{},{},{}
        aliveTarget,lastKill,lastID,lastSerial,pace=nil,nil,nil,nil,nil
        active,lastSeg,lastLevel,pendingLevel,pendingRefresh,preferred=nil,nil,nil,nil,nil,nil
        dirty=true
        if S then S.ResetWatch() end
    end
    local serial=0
    function E.ObserveKill(guid, _, base, secs, level, raw)
        serial=serial+1
        if not safe(base, "number") or base <= 0 or not safe(secs, "number") or secs <= 0 then return end
        level = level or (IL.PlayerLevel and IL.PlayerLevel())
        if not safe(level, "number") or level <= 0 then return end
        recordGap(level,secs)
        kills[#kills + 1] = {guid = safe(guid, "string") and guid or nil,
            base = base, raw=raw, serial=serial, secs = secs, level = level, at = GetTime()}
        E.ObserveTarget()
        learn(GetTime())
    end
end


