import argparse
import base64
from collections import defaultdict
from pathlib import Path
import re
import struct

parser = argparse.ArgumentParser(description="Generate the Forever gathering map index from local addon packages.")
parser.add_argument("--questiedb", type=Path, default=Path("../QuestieDB"))
parser.add_argument("--prof", type=Path, default=Path("../DungeonsForeverProf"))
parser.add_argument("--output", type=Path, default=Path("GatherZones.lua"))
args = parser.parse_args()
Q = args.questiedb
D = args.prof
zones = Q / 'support/Forever/Zones'
def lua_map(name):
    source = (zones / (name + '.lua')).read_text('utf-8')
    return {int(area): int(map_id) for area, map_id in re.findall(r'^\s*\[(\d+)\]\s*=\s*(\d+)\b', source, re.M)}

area_to_map = lua_map('areaIdToUiMapId')
parent_area = lua_map('subZoneToParentZone')
def to_map(area):
    seen = set()
    while area not in seen:
        if area in area_to_map:
            return area_to_map[area]
        seen.add(area)
        if area not in parent_area:
            return None
        area = parent_area[area]
    return None

def decode_cbor(data):
    # QuestieDB Object field 4 is a CBOR map of AreaID to a list of points.
    pos = 0
    def take(n):
        nonlocal pos
        raw = data[pos:pos+n]
        if len(raw) != n:
            raise ValueError('Truncated CBOR field')
        pos += n
        return raw
    def read():
        head = take(1)[0]
        typ, n = head >> 5, head & 31
        if n > 27:
            raise ValueError(f'Unexpected CBOR head {head}')
        if typ == 7 and n in (25,26,27):
            return struct.unpack({25:'>e',26:'>f',27:'>d'}[n],take(1<<(n-24)))[0]
        if n in (24,25,26,27):
            n = int.from_bytes(take(1 << (n-24)),'big')
        if typ==7 and n in (20,21,22): return False if n==20 else True if n==21 else None
        if typ==0: return n
        if typ==1: return -1-n
        if typ in (2,3): return take(n).decode('utf-8')
        if typ==4: return [read() for i in range(n)]
        if typ==5: return {read(): read() for i in range(n)}
        raise ValueError(f'Unexpected CBOR type {typ}')
    result = read()
    if pos != len(data):
        raise ValueError('Trailing bytes after CBOR field')
    return result

toc = (Q/'QuestieDB_Forever.toc').read_text('utf-8')
if not re.search(r"^## X-Flavor: Forever\s*$", toc, re.M):
    raise ValueError("Expected the Forever build of QuestieDB")
def addon_version(manifest):
    return re.search(r"^## Version: (\S+)", manifest, re.M)[1]
questie_version = addon_version(toc)
prof_version = addon_version((D / 'DungeonsForeverProf.toc').read_text('utf-8'))

blobs = dict(re.findall(r'^## X-Object-(\d+-(?:4(?:-\d+)?|S)): (\S+)',toc,re.M))
def object_field(object_id, field):
    key = f'{object_id}-{field}'
    raw = blobs.get(key)
    if not raw:
        return None
    if raw.startswith('~'):
        raw = ''.join(blobs[f'{key}-{i}'] for i in range(1, int(raw.strip('~')) + 1))
    return decode_cbor(base64.b64decode(raw, validate=True))

objects = {}
entity = (D/'Data/Entities.lua').read_text('utf-8').split('    objects = {')[1].split('    quests = {')[0]
for match in re.finditer(r'^      \[(\d+)\] = \{(.*?)^      \},',entity,re.M|re.S):
    row = dict(re.findall(r'\b(objectID|objectType|reqSkill) = (-?\d+)',match[2]))
    if int(row.get('objectType', '0')) not in (-3, -4):
        continue
    areas = re.search(r'areaIDs = \{([^}]+)\}', match[2])
    area_ids = [int(x) for x in re.findall(r'\d+', areas[1])] if areas else []
    objects[int(match[1])] = (int(row['objectType']), int(row['reqSkill']), area_ids)
aliases = {
    2054:1732, 2055:1731, 3724:1618, 3725:1617, 3726:1619, 3727:1620,
    3729:1621, 3730:1622, 3763:1731, 3764:1732, 73940:1733, 73941:1734,
    103711:1732, 103713:1731, 105569:1733, 123309:2047, 123310:2040, 123848:324,
    150079:2040, 150080:1734, 150081:2047, 150082:324,
    176636:142142, 176637:142145, 176639:176584, 176640:176586, 176641:176587,
    176642:142141, 176643:324, 176645:2040, 177388:175404,
    180164:142142, 180165:142140, 180166:176586, 180167:176583, 180168:176584,
}
names = {}
for id in set(objects) - set(aliases):
    data = object_field(id,'S')
    nm = data.get(1) if isinstance(data, dict) else data[0]
    names[nm] = id
# Some Forever replacements use the regular resource name and expose just a spawn field.
for key in blobs:
    if key.endswith('-S') and key.startswith('657'):
        id = int(key[:-2])
        row = object_field(id, 'S')
        if isinstance(row, dict) and row.get('p') == 8 and row.get(1) in names:
            aliases[id] = names[row[1]]

raw_maps = defaultdict(lambda: defaultdict(set))
# Use the canonical Forever AreaIDs. Questie's pre-entrance aliases are not the actual dungeon floor maps.
zone_file = (zones / 'uiMapIdToAreaId.lua').read_text('utf-8')
native = zone_file.split("ZoneDB.private.uiMapIdToAreaId = [[return {", 1)[1].split("}]]", 1)[0]
zone_map_ids = {int(key) for key in re.findall(r'^\s*\[(\d+)\]', native, re.M)}
zone_map_ids.difference_update((1459, 1460, 1461))  # Battlegrounds
for id in sorted(set(objects)|set(aliases)):
    canon = aliases.get(id, id)
    prof, _, _ = objects[canon]
    spawns = object_field(id, '4') or {}
    for area, points in spawns.items():
        map_id = to_map(area)
        if map_id not in zone_map_ids:
            continue
        if not any(0 <= p[0] <= 100 and 0 <= p[1] <= 100 for p in points):
            continue
        raw_maps[map_id][prof].add(canon)
    if id in objects:
        for area in objects[id][2]:
            map_id=to_map(area)
            # Obsidian chunks are dungeon resources. The guide groups the Silithus entrance with both raids.
            if map_id not in zone_map_ids or id in (181068, 181069):
                continue
            raw_maps[map_id][prof].add(canon)

lines = [
    "-- Generated by tools/build_gather_zones.py.",
    f"-- QuestieDB {questie_version} (Forever) object spawns and map IDs.",
    f"-- DungeonsForeverProf {prof_version} object types, skill requirements and explicit extra areas.",
    "-- IDs point to resource objects. Spawn coordinates establish presence.",
    "local _, IL = ...",
    "",
    "IL.GatherZones = {",
]
for map_id, profession in sorted(raw_maps.items()):
    cells = []
    for key, label in ((-4, "mining"), (-3, "herbalism")):
        if profession[key]:
            ordered = sorted(profession[key], key=lambda object_id: (objects[object_id][1], object_id))
            ids = ", ".join(map(str, ordered))
            cells.append(f"{label} = {{{ids}}}")
    assert cells
    lines.append(f"    [{map_id}] = {{" + ", ".join(cells) + "},")
lines.extend(("}", ""))
args.output.write_bytes("\n".join(lines).encode("utf-8"))
print(f"{len(raw_maps)} maps, {sum(len(p[-4]) for p in raw_maps.values())} mining"
      f" and {sum(len(p[-3]) for p in raw_maps.values())} herbalism map entries")
