-- 无限服专业 ID 与后备图标来自 DungeonsForeverProf/Data/Meta.lua。
local _, IL = ...
local G = {}
IL.Gather = G
local professions = {
    {key="mining", name="采矿", icon=136248, ids={186,2946}, aliases={"Mining"}},
    {key="herbalism", name="采药", icon=136246, ids={182,2944}, aliases={"草药学","草药","Herbalism"}},
    {key="skinning", name="剥皮", icon=134366, ids={393,2947}, aliases={"Skinning"}},
}
local byId, byName = {}, {}
for _, def in ipairs(professions) do
    byName[def.name] = def
    for _, id in ipairs(def.ids) do byId[id] = def end
    for _, name in ipairs(def.aliases) do byName[name] = def end
end

local function record(out, id, name, icon, rank, cap, bonus)
    local def = byId[IL.Num(id)]
    if not def and type(name) == "string" and not IL.IsSecret(name) then
        def = byName[name]
        if not def then
            for _, info in ipairs(professions) do
                if name:find(info.name, 1, true) then def = info; break end
            end
        end
    end
    rank, cap = IL.Num(rank), IL.Num(cap)
    if not def or not rank or rank < 1 then return end
    local old = out[def.key]
    if old and old.skill >= rank then return end
    if IL.IsSecret(icon) or (type(icon) ~= "string" and type(icon) ~= "number") or icon == "" or icon == 0 then
        icon = def.icon
    end
    bonus = IL.Num(bonus) or 0
    out[def.key] = {found=true, name=def.name, icon=icon, skill=rank,
        max=cap and cap > 0 and cap or 300, bonus=bonus, effective=rank + bonus}
end

local function readSkills()
    local out = {}
    if type(GetProfessions) == "function" and type(GetProfessionInfo) == "function" then
        -- 第一专业槽可以为空，不能用 # 或 ipairs 截断剩余槽位。
        local ok, a,b,c,d,e,f = pcall(GetProfessions)
        if ok then
            for _, slot in pairs(type(a) == "table" and a or {a,b,c,d,e,f}) do
                if IL.Num(slot) then
                    local valid, name, icon, rank, cap, _, _, id, bonus = pcall(GetProfessionInfo, slot)
                    if valid then record(out, id, name, icon, rank, cap, bonus) end
                end
            end
        end
    end
    if not next(out) and type(GetSkillLineInfo) == "function" then
        for i = 1, IL.APINum(GetNumSkillLines) or 0 do
            local ok, name, header, _, rank, temp, mod, cap = pcall(GetSkillLineInfo, i)
            if ok and not header then
                record(out, nil, name, nil, rank, cap, (IL.Num(temp) or 0) + (IL.Num(mod) or 0))
            end
        end
    end
    return out
end

local skills, readAt, rows, lastMap
function G.Invalidate()
    skills, rows = nil, nil
end

function G.Skills(force)
    local now = GetTime and GetTime() or time()
    if force or not skills or now - readAt >= 2 then
        local fresh = readSkills()
        readAt = now
        -- HUD 每半秒刷新。技能未变时复用已测量的材料行。
        for _, def in ipairs(professions) do
            local a, b = skills and skills[def.key], fresh[def.key]
            if not skills or (a and not b) or (b and not a)
                or (a and (a.skill ~= b.skill or a.max ~= b.max or a.bonus ~= b.bonus or a.icon ~= b.icon)) then
                skills, rows = fresh, nil
                break
            end
        end
    end
    return skills
end

function G.Difficulty(points, need, yellow, green, gray)
    if points < need then return "red" end
    if points >= gray then return "gray" end
    if points >= green then return "green" end
    if points >= yellow then return "yellow" end
    return "orange"
end

-- 皮料没有固定的技能门槛。用本图对应皮料最低可剥怪级估算难度。
function G.LeatherDifficulty(points, need)
    -- 皮料用采集难度分档作参考，升点概率还受怪物等级和服务器规则影响。
    return G.Difficulty(points, need, need+25, need+50, need+100)
end

local function leather(map, row)
    local out = {}
    local mobs = IL.ZoneData.ALL[map]
    if not mobs and map ~= 2482 then
        -- 主城等地图没有怪物记录。只展示技能参考，不标作当地掉落。
        row.reference = true
        return IL.Skin.Materials(row.maxMob)
    end
    for _, item in ipairs(IL.GatherLeather) do
        local level
        if item.mapID then
            if item.mapID == map then level = item.low end
        elseif mobs then
            for _, mob in ipairs(mobs) do
                if mob[1] <= item.high and mob[2] >= item.low and IL.MobType.CanSkin(mob[3]) then
                    level = math.min(level or item.high, math.max(mob[1], item.low))
                end
            end
        end
        if level then
            local need = IL.Skin.SkillForLevel(level)
            out[#out+1] = {name=item.name, item=item.item, icon=item.icon, skill=need}
        end
    end
    return out
end

local function materials(map, row)
    local key = row.key
    if key == "skinning" then return leather(map, row) end
    local zone = IL.GatherZones[map]
    local result, seen = {}, {}
    for _, id in ipairs(zone and zone[key] or {}) do
        local item = IL.GatherItems[id]
        if item and not seen[item.name] then
            result[#result+1] = item
            seen[item.name] = true
        end
    end
    table.sort(result, function(a,b)
        if a.skill == b.skill then return a.name < b.name end
        return a.skill < b.skill
    end)
    return result
end

function G.Rows()
    local current = G.Skills()
    -- 玩家所在地图与路线、地图预览相互独立，切图中途宁可暂时留空。
    local map = IL.APINum(C_Map and C_Map.GetBestMapForUnit, "player")
    if rows and lastMap == map then return rows end
    rows, lastMap = {}, map
    local zone = map and IL.ZoneData.GetName(map)
    if not zone and map and C_Map.GetMapInfo then
        local ok, info = pcall(C_Map.GetMapInfo, map)
        if ok and info and not IL.IsSecret(info.name) then zone = info.name end
    end
    for _, def in ipairs(professions) do
        local skill = current[def.key]
        if skill then
            local row = {key=def.key, skill=skill, mapID=map, zone=zone,
                items={}, available=0}
            if def.key == "skinning" then row.maxMob = IL.Skin.MaxLevelForSkill(skill.effective) end
            if map then
                for _, item in ipairs(materials(map, row)) do
                    local color = row.maxMob and G.LeatherDifficulty(skill.effective, item.skill)
                        or G.Difficulty(skill.effective, item.skill, item.yellow, item.green, item.gray)
                    row.items[#row.items+1] = {data=item, color=color}
                    if color ~= "red" then row.available = row.available + 1 end
                end
            end
            rows[#rows+1] = row
        end
    end
    return rows
end
