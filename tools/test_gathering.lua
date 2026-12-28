-- Lua 5.1. Uses the packaged map data, no external addons or saved variables.
local fields={}
for l in io.lines('InfiniteLeveling.toc') do
    local key, v = l:match("^## X%-IL%-([^:]+): (.+)$")
    if key then fields[key] = v end
end
local IL = {}
function GetAddOnMetadata(_,k) return fields[k:sub(6)] end
for _,n in ipairs({'Data','Config','ZoneData','MobType'}) do assert(loadfile(n..'.lua'))('InfiniteLeveling',IL) end

local now, map, professions = 100, 1436, {}
function GetTime() return now end
C_Map = {GetBestMapForUnit = function(unit) assert(unit == "player"); return map end}
function GetProfessions() return nil, 2, nil, 4, nil, 6 end
function GetProfessionInfo(i)
    if professions[i] then return unpack(professions[i],1,8) end
end
function IL.IsSecret(v) return v == "secret" end
function IL.Num(v) if type(v) == "number" then return v end end
function IL.APINum(f, ...) if f then return IL.Num(f(...)) end end
local order = {}
for file in io.lines("InfiniteLeveling.toc") do
    if file:match("^Gather%w+%.lua$") or file == "Skinning.lua" then
        assert(loadfile(file))("InfiniteLeveling", IL)
        order[#order+1] = file
    end
end
local G, S = assert(IL.Gather), assert(IL.Skin)
assert(G.CreateView and IL.GatherLeather and IL.GatherZones and IL.GatherItems)
local zones, links, visited = 0,0,{}
for id, z in pairs(IL.GatherZones) do
    assert(id > 0 and (z.mining or z.herbalism))
    zones = zones + 1
    for kind, ids in pairs(z) do
        local seen = {}
        assert(kind == "mining" or kind == "herbalism")
        for _, object in ipairs(ids) do
            local item = assert(IL.GatherItems[object], object)
            assert(not seen[item.name], item.name)
            assert(not visited[object] or visited[object] == kind)
            visited[object], seen[item.name] = kind, true
            links = links+1
        end
    end
end
assert(zones >= 43 and links >= 435)
for _, entry in pairs(IL.GatherItems) do
    assert(entry.item > 0 and entry.icon > 0 and entry.name ~= "")
    local a,b,c,d = entry.skill, entry.yellow, entry.green, entry.gray
    assert(a > 0 and a < b and b < c and c < d)
    for _, pair in ipairs({{a-1,"red"}, {a,"orange"}, {b,"yellow"},{c,"green"},{d,"gray"}}) do
        assert(G.Difficulty(pair[1],a,b,c,d) == pair[2], entry.name)
    end
end
for _, item in ipairs(IL.GatherLeather) do
    assert(item.icon > 0 and item.item > 0 and item.low <= item.high and item.name ~= "")
end
assert(#G.Rows() == 0 and not S.Get().found)
-- Sparse slots, old and new skill line IDs, localized names, permanent bonuses.
professions[2] = {"Other",123,47,75,0,0,2946,0}
professions[4] = {"草药学",nil,85,150,0,0,182,0}
professions[6] = {"Skinning",nil,47,75,0,0,393,0}
S.Invalidate()
local rows = G.Rows()
assert(#rows == 3 and rows[1].key == "mining" and rows[1].skill.icon == 123)
assert(#rows[1].items == 3 and rows[1].available == 1)
assert(rows[1].items[1].data.name == "铜矿" and rows[1].items[1].color == "yellow")
assert(rows[1].items[2].color == "red" and rows[1].items[2].data.skill == 65)
assert(rows[2].key == "herbalism" and rows[2].available == 6 and #rows[2].items == 7)
assert(rows[3].key == "skinning" and rows[3].maxMob == 14 and S.Get().maxMob == 14)
assert(rows[3].items[2].data.name == "轻皮" and rows[3].items[2].color == "yellow")
now = now+3
assert(G.Rows() == rows)
professions[2][3] = 60
professions[2][8] = 5
S.Invalidate()
assert(G.Rows()[1].available == 2 and G.Rows()[1].skill.skill == 60)
map = 2482
assert(G.Rows()[1].available == 0 and #G.Rows()[1].items == 2)
assert(#G.Rows()[2].items == 5 and #G.Rows()[3].items == 2)
map = 1453
assert(#G.Rows()[1].items == 0 and G.Rows()[3].reference)
assert(G.Rows()[3].items[1].data.name == "轻皮")
map = nil
assert(#G.Rows()[2].items == 0 and G.Rows()[2].mapID == nil)
map = 1429
professions[2] = nil
professions[4] = nil
now = now+3
assert(#G.Rows() == 1 and G.Rows()[1].key == "skinning")
-- Missing or unavailable profession book, skill headers, legacy rank and bonuses.
GetProfessions = function() error("not available") end
GetNumSkillLines = function() return 3 end
function GetSkillLineInfo(i)
    if i == 1 then return "采药",true,true,1,0,0,75 end
    if i == 2 then return "Mining",false,false,64,1,0,75 end
    return "剥皮",false,false,47,0,3,75
end
S.Invalidate()
assert(#G.Rows() == 2 and G.Rows()[1].skill.effective == 65)
assert(S.Get().skill == 47 and S.Get().maxMob == 15 and S.Get().max == 75)
GetSkillLineInfo = nil
assert(not S.Get(true).found and #G.Rows() == 0)
print(("OK: %d gathering maps, %d links, skill slots, bonus, colors, map changes and unlearning"):format(zones,links))
