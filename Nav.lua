-- InfiniteLeveling / Nav.lua
-- 完全自包含的导航模块:内嵌 HBD 坐标库 + HBD-Pins 地图标记 + 自绘 RXP 风格箭头.
-- 不依赖 PandaExp / WaypointUI 等任何第三方插件.
-- 地图名 -> uiMapID 运行时动态解析,不写死 ID.

local addonName, IL = ...

IL.Nav = {}
local Nav = IL.Nav

local HBD = LibStub("HereBeDragons-2.0")

-- 手动导航占位:GoToStep/GoToAlt 写它,FollowActive 读它.
-- 必须声明在文件前部:写在后面的话前面那几处赋值会落到全局变量上(踩过)
local manualHold = nil
local manualStep = nil

local ARROW_TEXTURE = "Interface\\AddOns\\InfiniteLeveling\\Media\\rxp_navigation_arrow-1.blp"

-- ============================================================
-- 地图名 -> uiMapID:使用客户端验证过的真实 ID(来自游戏内置数据库)
-- 关键:不要用 C_Map.GetMapInfo 从 1 扫到 2000 取"第一个同名",
-- 老客户端存在同名子区域,会拿到错误 ID,导致地图标记投影错位.
-- ============================================================
local MAP_ID = {
    -- 东部王国
    ["提瑞斯法林地"]=1420, ["银松森林"]=1421, ["西瘟疫之地"]=1422, ["东瘟疫之地"]=1423,
    ["希尔斯布莱德丘陵"]=1424, ["辛特兰"]=1425, ["丹莫罗"]=1426, ["灼热峡谷"]=1427,
    ["燃烧平原"]=1428, ["艾尔文森林"]=1429, ["暮色森林"]=1431, ["洛克莫丹"]=1432,
    ["赤脊山"]=1433, ["荆棘谷"]=1434, ["悲伤沼泽"]=1435, ["西部荒野"]=1436,
    ["湿地"]=1437, ["阿拉希高地"]=1417, ["荒芜之地"]=1418, ["诅咒之地"]=1419,
    ["奥特兰克山脉"]=1416,
    -- 卡利姆多
    ["杜隆塔尔"]=1411, ["莫高雷"]=1412, ["贫瘠之地"]=1413, ["黑海岸"]=1439,
    ["灰谷"]=1440, ["千针石林"]=1441, ["石爪山脉"]=1442, ["凄凉之地"]=1443,
    ["菲拉斯"]=1444, ["尘泥沼泽"]=1445, ["塔纳利斯"]=1446, ["艾萨拉"]=1447,
    ["费伍德森林"]=1448, ["安戈洛环形山"]=1449, ["月光林地"]=1450, ["冬泉谷"]=1452,
    ["希利苏斯"]=1451, ["泰达希尔"]=1438,
    ["海加尔山"]=2482,
    -- v4.9.8 补:MobLevels 里有、原来漏掉的三张图(数据来自 QuestieDB)
    ["逆风小径"]=1430, ["泽弗拉斯岛"]=2521, ["河谷"]=2548,
    ["闪光平原"]=1441,  -- 闪光平原是千针石林的子区域,用其母图
    -- 主城
    ["暴风城"]=1453, ["奥格瑞玛"]=1454, ["铁炉堡"]=1455, ["雷霆崖"]=1456,
    ["达纳苏斯"]=1457, ["幽暗城"]=1458,
}

-- 地名别名 -> 真实地图名(先规范化,再查表)
local ALIAS = {
    ["剃刀岭"] = "杜隆塔尔", ["森金村"] = "杜隆塔尔", ["奥格"] = "奥格瑞玛",
    ["陶拉祖"] = "贫瘠之地", ["十字路口"] = "贫瘠之地", ["荆齿城"] = "贫瘠之地",
    ["闪光平原"] = "千针石林", ["千针石林-左下"] = "千针石林",
    ["西部荒野沿海"] = "西部荒野", ["赤脊山 -> 闪光平原"] = "赤脊山",
}

local function Notify(msg)
    print("|cff8fbad1[纯打怪升级]|r " .. tostring(msg))
end

-- 地图名解析:别名规范化 -> 真实ID表;完全不猜,不模糊匹配
function Nav.ResolveMapID(name)
    if not name or name == "" then return nil end
    local key = ALIAS[name] or name
    if MAP_ID[key] then return MAP_ID[key] end
    -- 容错:去掉常见后缀再试(如 "黑海岸-野兽" 只保留地图名部分)
    local base = name:match("^([^-]+)")
    if base and base ~= name and MAP_ID[base] then return MAP_ID[base] end
    return nil
end

-- 反向查地图名(uiMapID -> 中文名),供目标窗口/导航文字显示具体位置
local MAP_NAME_BY_ID
local function BuildMapNameByID()
    if MAP_NAME_BY_ID then return end
    MAP_NAME_BY_ID = {}
    for name, id in pairs(MAP_ID) do
        if not MAP_NAME_BY_ID[id] or string.len(name) < string.len(MAP_NAME_BY_ID[id]) then
            MAP_NAME_BY_ID[id] = name
        end
    end
    -- 主图优先于子区域别名
    MAP_NAME_BY_ID[1441] = "千针石林"
end

function Nav.GetMapNameByID(id)
    if not id then return nil end
    BuildMapNameByID()
    local n = MAP_NAME_BY_ID[tonumber(id)]
    if n then return n end
    -- 静态表里没有的地图(本服新增区域,如 2521/2548):直接问客户端要本地化名字,
    -- 这样界面显示的是游戏里的真名,不用我们在代码里猜译名
    if type(C_Map) == "table" and type(C_Map.GetMapInfo) == "function" then
        local ok, info = pcall(C_Map.GetMapInfo, tonumber(id))
        if ok and type(info) == "table" and info.name then return info.name end
    end
    return nil
end

-- 取某一步的地图名(优先点位 mapID,其次段 mapName/seg.map)
function Nav.GetStepMapName(seg, stepIndex, faction)
    local p = Nav.GetPoint(seg, stepIndex, faction)
    if p then
        local n = Nav.GetMapNameByID(p.mapID)
        if n then return n end
        if p.mapName then return p.mapName end
    end
    return seg and (seg.map or seg.mapName) or nil
end

-- ============================================================
-- 世界坐标 -> 地图百分比(0-100)
-- 本服指南里的刷怪点是世界坐标(例如 -2556.2, -351.5),要换算成地图百分比才能画点/导航.
-- 优先用内嵌 HBD(RestedXP 用的同一套换算),失败再用客户端 API 兜底,都失败则返回 nil.
-- ============================================================
local worldToZoneCache = {}
local worldCacheN = 0

function Nav.WorldToZone(mapID, wx, wy)
    mapID, wx, wy = tonumber(mapID), tonumber(wx), tonumber(wy)
    if not (mapID and wx and wy) then return nil end
    local key = string.format("%d|%.1f|%.1f", mapID, wx, wy)
    local hit = worldToZoneCache[key]
    if hit then return hit[1], hit[2] end

    local zx, zy
    if HBD and HBD.GetZoneCoordinatesFromWorld then
        local ok, a, b = pcall(HBD.GetZoneCoordinatesFromWorld, HBD, wx, wy, mapID)
        if ok and type(a) == "number" and type(b) == "number" then zx, zy = a, b end
    end
    if not zx and C_Map and C_Map.GetMapPosFromWorldPos then
        local ok, a, b = pcall(C_Map.GetMapPosFromWorldPos, mapID, CreateVector2D(wx, wy), nil)
        if ok then
            if type(a) == "number" then
                zx, zy = a, b
            elseif a and a.GetXY then
                local px, py = a:GetXY()
                if type(px) == "number" then zx, zy = px, py end
            end
        end
    end
    if not zx then return nil end

    local px, py = zx * 100, zy * 100
    if worldCacheN < 800 then
        worldToZoneCache[key] = { px, py }
        worldCacheN = worldCacheN + 1
    end
    return px, py
end

-- 同地图直线距离按基础跑速估算秒数，跨图时不猜传送或飞行路线。
function Nav.TravelTime(map)
    if not HBD or not HBD.GetPlayerWorldPosition or not HBD.GetWorldCoordinatesFromZone then return end
    local ok, px, py, inst = pcall(HBD.GetPlayerWorldPosition, HBD)
    if not ok or not px or not py then return end
    local same, current = pcall(Nav.GetPlayerPos)
    if not same or current ~= map then return end
    return function(x,y)
        local valid, wx, wy, zone = pcall(HBD.GetWorldCoordinatesFromZone,HBD,x/100,y/100,map)
        if not valid or not wx or not wy or zone~=inst then return 0 end
        return math.sqrt((wx-px)^2+(wy-py)^2)/7
    end
end

function Nav.GetPlayerPos()
    if not C_Map then return nil end
    local uiMapID = C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
    if not uiMapID then return nil end
    local pos = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(uiMapID, "player") or nil
    if not pos then return nil end
    return uiMapID, pos.x * 100, pos.y * 100
end

-- ============================================================
-- 自绘导航箭头(复刻 RestedXP 算法,不依赖 RXPG_ARROW)
-- ============================================================
local arrow                       -- 箭头帧
local arrowTarget                 -- { wx, wy, title, mapID, x, y }
local ARROW_BASE_SIZE = 48

local function ArrowCfg()
    local s = tonumber(IL.DB and IL.DB.arrowScale) or 1
    local fs = tonumber(IL.DB and IL.DB.arrowFontScale) or 1
    if s < 0.5 then s = 0.5 end
    if s > 2.5 then s = 2.5 end
    if fs < 0.6 then fs = 0.6 end
    if fs > 2.5 then fs = 2.5 end
    return s, fs
end

-- 应用箭头大小/文字大小(供设置页与分辨率变化时调用)
function Nav.ApplyArrowScale()
    if not arrow then return end
    local s, fs = ArrowCfg()
    arrow:SetSize(ARROW_BASE_SIZE * s, ARROW_BASE_SIZE * s)
    IL.SetFont(arrow.text, 15 * fs, "OUTLINE")
    if arrow.grip then arrow.grip:SetSize(10 * s, 10 * s) end
end

function Nav.SetArrowScale(v, silent)
    v = tonumber(v)
    if not v then return end
    if v < 0.5 then v = 0.5 end
    if v > 2.5 then v = 2.5 end
    IL.DB = IL.DB or {}
    IL.DB.arrowScale = v
    Nav.ApplyArrowScale()
    if not silent then
        print(string.format("[纯打怪升级] 导航箭头大小已设为 %.2f", v))
    end
end

function Nav.SetArrowFontScale(v, silent)
    v = tonumber(v)
    if not v then return end
    if v < 0.6 then v = 0.6 end
    if v > 2.5 then v = 2.5 end
    IL.DB = IL.DB or {}
    IL.DB.arrowFontScale = v
    Nav.ApplyArrowScale()
    if not silent then
        print(string.format("[纯打怪升级] 导航箭头文字大小已设为 %.2f", v))
    end
end

local function BuildArrow()
    if arrow then return end
    arrow = CreateFrame("Frame", "IL_Arrow", UIParent)
    arrow:SetSize(48, 48)
    arrow:SetPoint("TOP", UIParent, "TOP", 0, -140)
    arrow:SetMovable(true)
    arrow:EnableMouse(true)
    IL.BindWindowPosition(arrow, "arrowPos")

    local tex = arrow:CreateTexture(nil, "OVERLAY")
    tex:SetAllPoints(arrow)
    tex:SetTexture(ARROW_TEXTURE)
    arrow.texture = tex

    local txt = arrow:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    IL.SetFont(txt, 15, "OUTLINE")
    txt:SetJustifyH("CENTER")
    txt:SetJustifyV("TOP")
    txt:SetPoint("TOP", arrow, "BOTTOM", 0, -2)
    txt:SetTextColor(IL.Theme.hilite[1], IL.Theme.hilite[2], IL.Theme.hilite[3], 1)
    txt:SetShadowColor(0, 0, 0, 1)
    txt:SetShadowOffset(1, -1)
    arrow.text = txt

    -- 右下角缩放手柄:拖动 = 箭头与文字同比例缩放(不用输入数字)
    local ArrowUpdate          -- 前置声明:正式定义在下面,缩放拖动结束后要恢复它
    local grip = CreateFrame("Button", "IL_ArrowGrip", arrow)
    grip:SetSize(12, 12)
    grip:SetPoint("BOTTOMRIGHT", 4, -4)
    grip:SetFrameLevel(arrow:GetFrameLevel() + 3)
    local gtex = grip:CreateTexture(nil, "OVERLAY")
    gtex:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    gtex:SetAllPoints(grip)
    local gc = IL.Theme.accent
    gtex:SetVertexColor(gc[1], gc[2], gc[3], 0.55)
    arrow.grip = grip
    grip:SetScript("OnEnter", function() gtex:SetVertexColor(1, 1, 1, 1) end)
    grip:SetScript("OnLeave", function() gtex:SetVertexColor(gc[1], gc[2], gc[3], 0.55) end)

    local drag = { active = false, x = 0, y = 0, z = 1 }
    local function StopDrag()
        drag.active = false
        if ArrowUpdate then arrow:SetScript("OnUpdate", ArrowUpdate) end
    end
    local function UpdateDrag()
        if not drag.active then return end
        local es = arrow:GetEffectiveScale()
        if not es or es <= 0 then return end
        local cx, cy = GetCursorPosition()
        cx, cy = cx / es, cy / es
        local dx = cx - drag.x
        local dy = drag.y - cy
        local zw = drag.z + dx / ARROW_BASE_SIZE
        local zh = drag.z + dy / ARROW_BASE_SIZE
        local z = (math.abs(zw - drag.z) >= math.abs(zh - drag.z)) and zw or zh
        if z < 0.5 then z = 0.5 end
        if z > 2.5 then z = 2.5 end
        IL.DB.arrowScale, IL.DB.arrowFontScale = z, z
        Nav.ApplyArrowScale()
    end
    grip:SetScript("OnMouseDown", function(self, button)
        if button ~= "LeftButton" then return end
        local es = arrow:GetEffectiveScale()
        if not es or es <= 0 then return end
        local cx, cy = GetCursorPosition()
        drag.active = true
        drag.x, drag.y = cx / es, cy / es
        drag.z = ArrowCfg()
        arrow:SetScript("OnUpdate", UpdateDrag)
    end)
    grip:SetScript("OnMouseUp", StopDrag)
    grip:SetScript("OnHide", StopDrag)

    arrow.orientation = 0
    arrow.lowerbound = math.pi / 64
    arrow.upperbound = 2 * math.pi - arrow.lowerbound
    Nav.ApplyArrowScale()

    ArrowUpdate = function(self)
        local t = arrowTarget
        if not t then self:SetAlpha(0); return end
        if t.textOnly then return end
        local px, py, instance = HBD:GetPlayerWorldPosition()
        if not px or not py then self:SetAlpha(0); return end
        local angle, dist = HBD:GetWorldVector(instance, px, py, t.wx, t.wy)
        local facing = GetPlayerFacing() or 0
        if type(angle) ~= "number" or type(dist) ~= "number" or dist ~= dist then
            self:SetAlpha(0); return
        end
        self:SetAlpha(1)
        local orientation = angle - facing
        local diff = math.abs(orientation - self.orientation)
        if diff > self.lowerbound and diff < self.upperbound or self.forceUpdate then
            self.orientation = orientation
            self.texture:SetRotation(orientation)
            self.forceUpdate = false
        end
        if t.title then
            self.text:SetText(string.format("%s\n(%d码)", t.title, math.floor(dist)))
        else
            self.text:SetText(string.format("(%d码)", math.floor(dist)))
        end
    end

    arrow:SetScript("OnUpdate", ArrowUpdate)
    arrow:Hide()
end

-- 让自绘箭头指向指定世界坐标
local function PointArrow(wx, wy, title, meta)
    BuildArrow()
    arrowTarget = { wx = wx, wy = wy, title = title }
    if meta then
        arrowTarget.mapID = meta.mapID
        arrowTarget.x = meta.x
        arrowTarget.y = meta.y
    end
    arrow.forceUpdate = true
    arrow.texture:Show()
    arrow:SetAlpha(1)
    arrow:Show()
end

local function ShowTransferLabel(label)
    BuildArrow()
    arrowTarget = {textOnly=true}
    arrow.texture:Hide()
    arrow.text:SetText(label)
    arrow:SetAlpha(1)
    arrow:Show()
end

local function ShowTravelStep(step)
    local label = IL.Travel.StepLabel(step)
    local point = step.waypoint
    if point then
        local ok, wx, wy = pcall(HBD.GetWorldCoordinatesFromZone, HBD,
            point[1] / 100, point[2] / 100, step.map)
        if ok and wx and wy then
            PointArrow(wx, wy, point[3] .. " · " .. label)
            return
        end
    end
    ShowTransferLabel(label)
end

function Nav.HideArrow()
    arrowTarget = nil
    if arrow then arrow:Hide() end
end

-- 原生路点兜底(仅在 HBD 无法解析坐标时使用)
local wakeTicker, nativeWaypoint, activePoint, suspended

-- 比较时读回当前用户路点，避免清除玩家自己换上的标记。
local function CurrentWaypoint()
    if not C_Map or not C_Map.GetUserWaypoint then return end
    local ok, point = pcall(C_Map.GetUserWaypoint)
    if ok and not (issecretvalue and issecretvalue(point)) then return point end
end

local function IsAddonWaypoint(point)
    local saved = nativeWaypoint
    if not saved or not point then return false end
    local pos = point.position
    if (issecretvalue and issecretvalue(pos)) or not pos then return false end
    local map, x, y = point.uiMapID, pos.x, pos.y
    if issecretvalue and (issecretvalue(map) or issecretvalue(x) or issecretvalue(y)) then return false end
    return type(x) == "number" and type(y) == "number" and map == saved.mapID
        and math.abs(x - saved.x) < 0.00001 and math.abs(y - saved.y) < 0.00001
end

local function WakeWaypoint()
    local st = C_SuperTrack
    if type(st) ~= "table" or type(st.SetSuperTrackedUserWaypoint) ~= "function" then return end
    local fn = st.SetSuperTrackedUserWaypoint
    pcall(fn, false)
    pcall(fn, true)
    if wakeTicker then wakeTicker:Cancel() end
    local n = 0
    wakeTicker = C_Timer.NewTicker(0.25, function(ticker)
        if not IsAddonWaypoint(CurrentWaypoint()) then
            ticker:Cancel()
            wakeTicker = nil
            return
        end
        n = n + 1
        pcall(fn, true)
        if n >= 4 then ticker:Cancel(); wakeTicker = nil end
    end)
end

local function ClearAddonWaypoint()
    if wakeTicker then wakeTicker:Cancel(); wakeTicker = nil end
    if IsAddonWaypoint(CurrentWaypoint()) and C_Map.ClearUserWaypoint then
        pcall(C_Map.ClearUserWaypoint)
    end
    nativeWaypoint = nil
end

local function NativeGo(point, keepWaypoint)
    if keepWaypoint then
        local current = CurrentWaypoint()
        if current and not IsAddonWaypoint(current) then return false, "playerWaypoint" end
    end
    local uiMapID, x, y = point.mapID, point.x / 100, point.y / 100
    if not C_Map or type(C_Map.SetUserWaypoint) ~= "function" then return false end
    local ok, can = pcall(C_Map.CanSetUserWaypointOnMap, uiMapID)
    if ok and can == false then return false end
    if not UiMapPoint or not UiMapPoint.CreateFromCoordinates then return false end
    local created, target = pcall(UiMapPoint.CreateFromCoordinates, uiMapID, x, y)
    if not created or not target then return false end
    local placed, result = pcall(C_Map.SetUserWaypoint, target)
    if not placed or result == false then return false end
    nativeWaypoint = { mapID = uiMapID, x = x, y = y, point = point }
    WakeWaypoint()
    return true
end

local function HardcoreRoute(seg)
    return (seg and seg.hardcore) or (IL.Core.IsHardcore and IL.Core.IsHardcore())
end

local function LevelRestricted(seg)
    return HardcoreRoute(seg) or IL.Core.RequiredLevelGap() > 0
end

function Nav.CanGuideMob(hi, seg, mapID, npcID)
    if not LevelRestricted(seg) then return true end
    local level = IL.PlayerLevel and IL.PlayerLevel()
    if seg and seg.hardcore and not IL.Core.HardcoreSegSafe(seg, level, IL.DB) then return false end
    local gap = IL.Core.RequiredLevelGap()
    if HardcoreRoute(seg) then
        if not level or level < 6 then return false end
        gap = math.max(4, gap)
    elseif seg and seg.mining and mapID == 2482 and not npcID and not hi then
        -- 末段仅是任务区路标，没有关联的怪物。
        return true
    end
    if mapID and npcID then
        return IL.Core.MobWithinGap({ hi = hi, mapID = mapID, npcID = npcID }, level, gap)
    end
    return IL.Core.MeetsLevelGap(hi, level, gap)
end

-- 导航到指定坐标:优先自绘箭头,同时设原生路点作为地图/小地图指示
function Nav.GoTo(opts)
    if IL.instancePaused then return false end
    if type(opts) ~= "table" then return false end
    if (opts.seg or opts.mobRoute) and not Nav.CanGuideMob(opts.mobHi, opts.seg, opts.mapID, opts.npcID) then
        return false
    end
    local uiMapID = opts.mapID or Nav.ResolveMapID(opts.mapName)
    if not uiMapID then
        Notify("找不到地图:" .. tostring(opts.mapName or "?") ..
               ",请用 /il go <地图ID> <x> <y> 手动指定.")
        return false
    end
    if type(opts.x) ~= "number" or type(opts.y) ~= "number" then
        Notify("坐标无效."); return false
    end

    local okHBD, wx, wy = pcall(HBD.GetWorldCoordinatesFromZone, HBD,
        opts.x / 100, opts.y / 100, uiMapID)
    if not okHBD or not wy then wx, wy = nil, nil end
    local point = { mapID = uiMapID, x = opts.x, y = opts.y, name = opts.name, seg = opts.seg,
        mobRoute = opts.mobRoute, mobHi = opts.mobHi, npcID = opts.npcID, silent = true }
    if not wx then
        local placed, reason = NativeGo(point, opts.keepWaypoint)
        if placed then
            Nav.HideArrow()
            activePoint = point
            Nav.SetFocus(uiMapID, opts.x, opts.y, opts.name or "打怪点", opts.seg, opts.mobHi, opts.mobRoute, opts.npcID)
            if not opts.silent then
                Notify("地图路点：" .. tostring(opts.name or "打怪点"))
            end
            return true
        end
        if not opts.silent and not reason then Notify("无法解析该坐标的导航数据.") end
        return false, reason
    end

    PointArrow(wx, wy, opts.name or "打怪点",
        { mapID = uiMapID, x = opts.x, y = opts.y })
    activePoint = point
    local _, reason = NativeGo(point, opts.keepWaypoint)
    Nav.SetFocus(uiMapID, opts.x, opts.y, opts.name or "打怪点", opts.seg, opts.mobHi, opts.mobRoute, opts.npcID)
    if not opts.silent then
        Notify("导航：" .. (opts.name or "打怪点"))
    end
    return true, reason
end

-- ============================================================
-- 地图标记:世界地图上的图钉由 WorldMap.lua 直接画在 OpenMap 画布上
-- (本服地图是拼接地图,HBD-Pins 会偏,所以这里只负责设置"焦点")
-- ============================================================
function Nav.ClearMarks()
    activePoint = nil
    Nav.marksHidden = true
    Nav.ClearFocus()
    Nav.HideArrow()
    ClearAddonWaypoint()
    if IL.WorldMap and IL.WorldMap.RefreshPinsNow then IL.WorldMap.RefreshPinsNow() end
    print("[纯打怪升级] 已清除插件地图标记、箭头与路点")
end

function Nav.IsMarksHidden()
    return Nav.marksHidden == true
end

-- 标记当前路线段的点位:把焦点放到当前步,按 M 会直接定位到该图并画 1/2/3 图钉
function Nav.MarkSteps(seg)
    Nav.marksHidden = false
    if not seg or type(seg.steps) ~= "table" then
        Notify("当前路线没有可标记的点位.")
        return 0
    end
    local step = (Nav.GetAutoStep and Nav.GetAutoStep()) or 1
    Nav.SetFocusStep(seg, step, IL.DB and IL.DB.faction)
    if IL.WorldMap and IL.WorldMap.RefreshPinsNow then IL.WorldMap.RefreshPinsNow() end
    Notify(string.format("已标记 %d 个怪点 · M 查看",
        #seg.steps))
    return #seg.steps
end

-- 单独标记一个点(导航目标高亮)
function Nav.MarkTarget(opts)
    if not opts or not opts.mapID or not opts.x or not opts.y then return end
    -- 必须把 seg 一起带上:以前这里不带,把 GoTo 刚设好的 focus.seg 覆盖成 nil,
    -- 大地图就判断不出"焦点还在不在当前路线",换路线后按 M 还跳旧图
    Nav.SetFocus(opts.mapID, opts.x, opts.y, opts.name or "导航目标",
        opts.seg, opts.mobHi, opts.mobRoute, opts.npcID)
end

-- 导航到当前路线段的某一步
-- noHold=true:这是"换路线/换段"的跳转,不要占住跟随路线(否则自动导航整个会话不再接管)
function Nav.GoToStep(seg, stepIndex, noHold)
    if IL.instancePaused then return false end
    if not seg or type(seg.steps) ~= "table" then return false end
    local s = seg.steps[stepIndex]
    if not s then
        Notify("该路线没有第 " .. tostring(stepIndex) .. " 步.")
        return false
    end
    local p = Nav.GetPoint(seg, stepIndex, IL.DB and IL.DB.faction)
    if not p then return false end
    Nav.StopAuto()
    if noHold then
        manualHold, manualStep = nil, nil        -- 换段:交回跟随路线
    else
        manualHold, manualStep = seg, stepIndex  -- 手动选步:箭头/HUD/大地图都指这一步
    end
    local mapName = Nav.GetStepMapName(seg, stepIndex, IL.DB and IL.DB.faction)
    local label = string.format("[%s] %d. %s", mapName or "地图",
        stepIndex, p.name or s.name or ("怪点" .. stepIndex))
    local mapID = (p and p.mapID) or s.mapID or Nav.ResolveMapID(s.mapName or seg.mapName)
    local x, y = (p and p.x) or s.x, (p and p.y) or s.y
    local ok = Nav.GoTo({ name = label, mapID = mapID, x = x, y = y, seg = seg,
        mobHi = p.lvHi, npcID = p.npcID })
    if not ok then
        -- 坐标/地图解析失败:别留下"手动第 N 步"的占位(否则 GetAutoStep 报 N 但箭头没动)
        manualHold, manualStep = nil, nil
    end
    return ok
end

-- 导航到某段的备选营地(路线里的 alts,换场用)
function Nav.GoToAlt(seg, altIndex)
    if IL.instancePaused then return false end
    local a = type(seg) == "table" and type(seg.alts) == "table" and seg.alts[altIndex] or nil
    if not a then
        Notify("该段没有第 " .. tostring(altIndex) .. " 个备选点.")
        return false
    end
    local hi = a.hi or a.lvHi
    if not Nav.CanGuideMob(hi, seg) then return false end
    Nav.StopAuto()
    manualHold, manualStep = seg, nil
    local label = string.format("[%s] %s(%d级)", a.map, a.mob, a.lv or 0)
    local ok = Nav.GoTo({ name = label, mapID = a.mapID, x = a.x, y = a.y, seg = seg, mobHi = hi })
    if ok then Nav.MarkTarget({ name = label, mapID = a.mapID, x = a.x, y = a.y, seg = seg, mobHi = hi }) end
    return ok
end

-- 把玩家当前位置保存为当前段某步的精确点(自校准)
-- 存点太远时的二次确认缓存:key -> 到期时间
local saveConfirm = {}

function Nav.SaveHere(seg, stepIndex, faction)
    if HardcoreRoute(seg) then
        Notify("一命安全线使用已知等级的怪点，无法保存自定义坐标")
        return false
    end
    local uiMapID, x, y = Nav.GetPlayerPos()
    if not uiMapID then
        Notify("读取当前位置失败,请确认不在副本/加载中.")
        return false
    end
    IL.DB.customPoints = IL.DB.customPoints or {}
    local segKey = (IL.Core.GetSegKey and IL.Core.GetSegKey(seg)) or "?"
    local key = string.format("%s-%d", segKey, stepIndex)
    local s = seg and type(seg.steps) == "table" and seg.steps[stepIndex] or nil

    -- 防"站在主城点一下就覆盖":
    --   a) 预设点在别的图,而你当前不在这张图上(主城点一下就属于这种)
    --   b) 同图但离预设怪点超过 30% 地图宽
    -- 这两种都要"8 秒内再点一次"才真存;否则预设怪点被盖掉就找不回来了.
    if s then
        local pMap = s.mapID or Nav.ResolveMapID(s.mapName or (seg and seg.mapName))
        local needConfirm, why = false, ""
        if pMap and pMap ~= uiMapID then
            needConfirm = true
            why = string.format("第 %d 步的预设怪点在别的地图上,你现在不在那张图.", stepIndex)
        elseif pMap == uiMapID and type(s.x) == "number" and type(s.y) == "number" then
            local dx, dy = x - s.x, y - s.y
            local dist = math.sqrt(dx * dx + dy * dy)
            if dist > 30 then
                needConfirm = true
                why = string.format("当前位置离第 %d 步的预设怪点有 %.0f%% 远.", stepIndex, dist)
            end
        end
        if needConfirm then
            local now = (GetTime and GetTime()) or 0
            if not (saveConfirm[key] and saveConfirm[key] > now) then
                saveConfirm[key] = now + 8
                Notify(why .. "8 秒内再次点击「存这里」确认")
                return false
            end
        end
    end
    saveConfirm[key] = nil

    -- 锁怪优先于自定义坐标，只取消当前主线首步或备选矿区的锁定。
    local pickKey = (stepIndex == 1 or (s and s.alternate)) and IL.Core.MobPickKey(seg, stepIndex)
    if pickKey and IL.DB.mobPick and IL.DB.mobPick[pickKey] then
        IL.DB.mobPick[pickKey] = nil
        if IL.DB.mobPickMap then IL.DB.mobPickMap[pickKey] = nil end
        if IL.DB.mobPickID then IL.DB.mobPickID[pickKey] = nil end
        Notify(string.format("自定义第 %d 步已取消选怪", stepIndex))
    end

    IL.DB.customPoints[key] = {
        mapID = uiMapID, x = x, y = y,
        name = s and s.name or nil, mapName = s and s.mapName or nil,
        lvLo = s and s.lvLo or nil, lvHi = s and s.lvHi or nil,
    }
    if IL.WorldMap and IL.WorldMap.RefreshPinsNow then IL.WorldMap.RefreshPinsNow() end
    if IL.UI and IL.UI.Refresh then IL.UI.Refresh() end
    if IL.HUD and IL.HUD.Refresh then IL.HUD.Refresh() end
    Notify(string.format("第 %d 步已保存 · 地图 %d (%.1f, %.1f) · /il resetpoint %d 恢复",
        stepIndex, uiMapID, x, y, stepIndex))
    return true
end

-- 撤销"存这里":删掉第 stepIndex 步的自定义点,恢复插件预设坐标
function Nav.ResetPoint(seg, stepIndex)
    if not (IL.DB and IL.DB.customPoints) then
        Notify("当前步骤已是默认坐标")
        return false
    end
    local segKey = (IL.Core.GetSegKey and IL.Core.GetSegKey(seg)) or "?"
    local key = string.format("%s-%d", segKey, stepIndex)
    if IL.DB.customPoints[key] == nil then
        Notify(string.format("第 %d 步已是默认坐标", stepIndex))
        return false
    end
    IL.DB.customPoints[key] = nil
    if IL.WorldMap and IL.WorldMap.RefreshPinsNow then IL.WorldMap.RefreshPinsNow() end
    if IL.UI and IL.UI.Refresh then IL.UI.Refresh() end
    if IL.HUD and IL.HUD.Refresh then IL.HUD.Refresh() end
    Notify(string.format("第 %d 步已恢复默认坐标", stepIndex))
    return true
end

-- 一次性撤销本段/全部"存这里"
function Nav.ResetAllPoints(onlyThisSeg, seg)
    if not (IL.DB and IL.DB.customPoints) then
        Notify("所有怪点已是默认坐标")
        return false
    end
    local n = 0
    if onlyThisSeg then
        local segKey = (IL.Core.GetSegKey and IL.Core.GetSegKey(seg)) or "?"
        local prefix = segKey .. "-"
        for k in pairs(IL.DB.customPoints) do
            if string.sub(k, 1, #prefix) == prefix then
                IL.DB.customPoints[k] = nil
                n = n + 1
            end
        end
    else
        for k in pairs(IL.DB.customPoints) do
            IL.DB.customPoints[k] = nil
            n = n + 1
        end
    end
    if IL.WorldMap and IL.WorldMap.RefreshPinsNow then IL.WorldMap.RefreshPinsNow() end
    if IL.UI and IL.UI.Refresh then IL.UI.Refresh() end
    if IL.HUD and IL.HUD.Refresh then IL.HUD.Refresh() end
    Notify(string.format("已恢复 %d 个怪点", n))
    return n > 0
end

-- ============================================================
-- 当前刷怪焦点点:用户点击某条路线/某步导航时记录,供大地图自动定位并醒目标记
-- 焦点点只存于内存,不写存档(跟随本次游戏会话的当前选择)
-- ============================================================
Nav.focusPoint = nil   -- { mapID, x, y, name, seg }

-- 由具体点位设置焦点(x/y 为 0-100 地图百分比)
function Nav.SetFocus(mapID, x, y, name, seg, mobHi, mobRoute, npcID)
    if (seg or mobRoute) and not Nav.CanGuideMob(mobHi, seg, mapID, npcID) then return end
    Nav.marksHidden = false
    mapID = tonumber(mapID)
    x = tonumber(x); y = tonumber(y)
    if not mapID or not x or not y then return end
    Nav.focusPoint = { mapID = mapID, x = x, y = y, name = name or "刷怪点",
        seg = seg, mobHi = mobHi, mobRoute = mobRoute, npcID = npcID }
    -- 若大地图此刻正开着,立即切图并刷新醒目标记
    if IL.WorldMap and IL.WorldMap.OnFocusChanged then
        IL.WorldMap.OnFocusChanged()
    end
end

-- 由路线段的某一步设置焦点(点击步骤行/选路线时调用)
function Nav.SetFocusStep(seg, stepIndex, faction)
    if not seg then return end
    local i = stepIndex or 1
    local p = Nav.GetPoint(seg, i, faction)
    if not p then return end
    local mapID = p.mapID or Nav.ResolveMapID(p.mapName or seg.mapName)
    if not mapID then return end
    local mapName = Nav.GetMapNameByID(mapID) or seg.map or "刷怪点"
    Nav.SetFocus(mapID, p.x, p.y,
        string.format("%s - %s", mapName, p.name or ("怪点" .. i)), seg, p.lvHi, nil, p.npcID)
end

function Nav.GetFocus()
    return Nav.focusPoint
end

function Nav.ClearFocus()
    Nav.focusPoint = nil
    Nav.HideArrow()
    if IL.WorldMap and IL.WorldMap.OnFocusChanged then
        IL.WorldMap.OnFocusChanged()
    end
end

-- 取某步的有效点位:优先自定义点,其次段内配置
function Nav.GetPoint(seg, stepIndex, faction)
    if not seg then return end
    local s = type(seg.steps) == "table" and seg.steps[stepIndex] or nil
    local target = stepIndex == 1 and IL.Efficiency and IL.Efficiency.Get(seg)
    if target and Nav.CanGuideMob(target.hi, seg, target.mapID, target.npcID) then
        return {mapID=target.mapID,x=target.x,y=target.y,lvLo=target.lo,lvHi=target.hi,
            name=IL.MobDisplayName(target.name,target.clientName) .. " " .. IL.MobLevelText(target.lo,target.hi),
            npcID=target.npcID, dynamic=true}
    end

    -- 玩家在路线页点了"本段可打怪"里的某种:第 1 步直接换成它的营地坐标
    if (stepIndex == 1 or (s and s.alternate)) and IL.DB and IL.DB.mobPick then
        local segKey = IL.Core.MobPickKey(seg, stepIndex)
        local pick = segKey and IL.DB.mobPick[segKey]
        if pick and pick ~= "" then
            local mp = IL.Core.GetMobPoint and IL.Core.GetMobPoint(seg, pick, stepIndex)
            if mp and mp.x and mp.y and not mp.noPos and Nav.CanGuideMob(mp.hi, seg, mp.mapID, mp.npcID) then
                return {
                    mapID = mp.mapID,
                    x = mp.x, y = mp.y,
                    mapName = (s and s.mapName) or (seg and (seg.mapName or seg.map)),
                    name = IL.MobDisplayName(mp.name, mp.clientName) .. " " .. IL.MobLevelText(mp.lo, mp.hi),
                    lvLo = mp.lo, lvHi = mp.hi,
                    npcID = mp.npcID,
                    isMobPick = true,
                }
            end
        end
    end
    if not HardcoreRoute(seg) and IL.DB and IL.DB.customPoints then
        local segKey = IL.Core.GetSegKey and IL.Core.GetSegKey(seg) or "?"
        local key = string.format("%s-%d", segKey, stepIndex)
        local cp = IL.DB.customPoints[key]
        if cp and Nav.CanGuideMob(cp.lvHi or (s and s.lvHi), seg, cp.mapID, s and s.npcID) then
            return {
                mapID = cp.mapID, x = cp.x, y = cp.y,
                mapName = cp.mapName or (s and s.mapName) or (seg and seg.mapName),
                name = cp.name or (s and s.name),
                lvLo = cp.lvLo or (s and s.lvLo), lvHi = cp.lvHi or (s and s.lvHi),
            }
        end
    end
    if not s or not Nav.CanGuideMob(s.lvHi, seg, s.mapID, s.npcID) then return nil end
    local mapID = s.mapID or Nav.ResolveMapID(s.mapName or (seg and seg.mapName))
    local x, y = s.x, s.y
    -- 路线表里的 1-31 级刷怪点存的是世界坐标(来自本服指南),进游戏后换算成地图百分比.
    -- 换算一次就写回 s.x/s.y,之后直接读,不重复算.
    if (type(x) ~= "number" or type(y) ~= "number") and s.wx and s.wy and mapID then
        local zx, zy = Nav.WorldToZone(mapID, s.wx, s.wy)
        if zx then
            s.x, s.y = zx, zy
            x, y = zx, zy
        end
    end
    return { mapID = mapID, mapName = s.mapName or (seg and seg.mapName),
             x = x, y = y, name = s.name, lvLo = s.lvLo, lvHi = s.lvHi, npcID = s.npcID }
end

-- ============================================================
-- 沿路线自动推进导航(到点自动切下一步)
-- 客户端没有代替玩家走路的公开 API,玩家跟着箭头跑即可.
-- ============================================================
local auto = nil
-- 手动点了"第几步/备选点"就临时占住这一段(manualHold,见文件头声明):
-- 跟随路线只在"换段"时才重新接管,否则 2 秒的心跳会把玩家刚点的步骤抢回第 1 步

local function InInstance()
    if type(IsInInstance) ~= "function" then return false end
    local ok, inside = pcall(IsInInstance)
    return ok and not (issecretvalue and issecretvalue(inside)) and inside == true
end

local function AutoBlocked()
    return IL.instancePaused or InInstance() or (InCombatLockdown and InCombatLockdown())
        or (IL.Efficiency and IL.Efficiency.InCombat())
end

-- 备选矿区仅供手动导航，抵达、恢复和按等级差跳点都只在主线内循环。
local function AutoStepCount(seg)
    return seg.autoSteps or #seg.steps
end

local function FindAutoPoint(seg, index, faction)
    local n = AutoStepCount(seg)
    for offset = 0, n - 1 do
        local i = (index + offset - 1) % n + 1
        local p = Nav.GetPoint(seg, i, faction)
        if p and p.x and p.y then return p, i end
        if not LevelRestricted(seg) then return end
    end
end

local function ClearUnsafeTarget()
    if not LevelRestricted() then return end
    local function unsafe(point)
        return point and (point.seg or point.mobRoute)
            and not Nav.CanGuideMob(point.mobHi, point.seg, point.mapID, point.npcID)
    end
    local unsafeFocus = unsafe(Nav.GetFocus())
    if unsafe(activePoint) or (not activePoint and unsafeFocus) then
        Nav.StopAuto()
        Nav.ClearHold()
    end
    if nativeWaypoint and unsafe(nativeWaypoint.point) then ClearAddonWaypoint() end
    if unsafeFocus then Nav.ClearFocus() end
end

local function FailAutoStep()
    Nav.StopAuto()
    ClearAddonWaypoint()
    return false
end

local function ApplyAutoStep(announce)
    if not auto then return false end
    if AutoBlocked() then auto.refreshPending = true; return true end
    auto.refreshPending = nil
    auto.waitForWaypoint = nil
    local n = AutoStepCount(auto.seg)
    if n == 0 then return FailAutoStep() end
    if auto.index > n then auto.index = 1 end
    local p, index = FindAutoPoint(auto.seg, auto.index, auto.faction)
    if not p then ClearUnsafeTarget(); return FailAutoStep() end
    auto.index = index
    local mapID = p.mapID or Nav.ResolveMapID(p.mapName or auto.seg.mapName)
    local mapName = Nav.GetStepMapName(auto.seg, auto.index, auto.faction)
    local label = string.format("[%s] %d/%d. %s", mapName or "地图",
        auto.index, n, p.name or ("怪点" .. auto.index))
    local travel = IL.Travel
    local origin = travel and travel.PlayerMap()
    local level = IL.PlayerLevel and IL.PlayerLevel()
    local flight = travel and travel.FlightHint()
    local transfer = not flight and travel and travel.Plan(origin, mapID, level, auto.faction)
    auto.fromMap, auto.transfer, auto.flight = origin, transfer, flight
    if flight or transfer then
        -- 转场期间只显示赶路指引，旧矿区的插件路点不能留在地图上。
        activePoint = nil
        ClearAddonWaypoint()
        if flight then ShowTransferLabel(flight) else ShowTravelStep(transfer) end
    else
        local ok, reason = Nav.GoTo({ name = label, mapID = mapID, x = p.x, y = p.y,
            silent = not announce, seg = auto.seg, mobHi = p.lvHi, npcID = p.npcID,
            keepWaypoint = true })
        if reason == "playerWaypoint" then
            -- 自绘箭头可继续使用，玩家清掉自己的路点后再补上原生标记。
            auto.waitForWaypoint = true
            if not ok then activePoint = nil; Nav.HideArrow() end
        elseif not ok then
            return FailAutoStep()
        end
    end
    Nav.MarkTarget({ name = label, mapID = mapID, x = p.x, y = p.y, seg = auto.seg,
        mobHi = p.lvHi, npcID = p.npcID })
    auto.tx, auto.ty, auto.tmap = p.x, p.y, mapID
    return true
end

-- 路线页/屏幕面板点了"本段可打怪"的某一种:导航要立刻指向它的营地.
--   第 1 步的坐标由 Nav.GetPoint 换成该怪的刷点(见上面的 isMobPick 分支),
--   这里只负责把"当前步"拨回第 1 步 —— 否则玩家已经在第 3 步时箭头还指着老的.
function Nav.OnMobPick(seg)
    if not seg or (IL.Efficiency and IL.Efficiency.InCombat()) then return false end
    local _, alternate = IL.Core.ActiveMine(seg)
    if alternate then return Nav.GoToStep(seg, alternate) end
    local p = Nav.GetPoint(seg, 1, IL.DB and IL.DB.faction)
    if not p or not p.x or not p.y then return false end

    if auto and auto.seg == seg then
        -- 自动导航正在跑:回到第 1 步,箭头/文字一起换(静默,别每次点选都刷聊天)
        auto.index = 1
        return ApplyAutoStep(false)
    end
    return false
end

function Nav.StartAuto(seg, faction, silent, resumeIndex)
    if IL.instancePaused or InInstance() then
        if not silent then Notify("副本内已暂停导航") end
        return false
    end
    ClearUnsafeTarget()
    Nav.StopAuto()
    if not seg or type(seg.steps) ~= "table" or #seg.steps == 0 then
        if not silent then Notify("路线暂无怪点") end
        return false
    end
    if LevelRestricted(seg) and not FindAutoPoint(seg, resumeIndex or 1, faction) then
        if not silent then Notify("当前路段没有符合等级差的怪点") end
        return false
    end
    if not (C_Timer and C_Timer.NewTicker) then return false end
    manualHold, manualStep = nil, nil
    auto = { seg = seg, faction = faction or "Horde", index = resumeIndex or 1, ticker = nil }
    auto.ticker = C_Timer.NewTicker(0.5, function()
        ClearUnsafeTarget()
        if not auto or AutoBlocked() then return end
        local flight = IL.Travel and IL.Travel.FlightHint()
        if flight then
            if not auto.flight then ApplyAutoStep(false) end
            return
        end
        local currentMap = IL.Travel and IL.Travel.PlayerMap()
        if auto.flight or auto.refreshPending or (currentMap and currentMap ~= auto.fromMap)
            or (auto.waitForWaypoint and not CurrentWaypoint()) then
            ApplyAutoStep(false)
            return
        end
        if auto.transfer or (IL.Efficiency and IL.Efficiency.Get(auto.seg)) then return end
        if not auto.tmap or not auto.tx or not auto.ty then return end
        local okT, wx, wy, targetInst = pcall(HBD.GetWorldCoordinatesFromZone, HBD,
            auto.tx / 100, auto.ty / 100, auto.tmap)
        if not okT or not wx then return end
        local okP, px, py, inst = pcall(HBD.GetPlayerWorldPosition, HBD)
        if not okP or not px then return end
        if targetInst and inst and targetInst ~= inst then return end
        local okV, _, dist = pcall(HBD.GetWorldVector, HBD, inst, px, py, wx, wy)
        if not okV then return end
        if type(dist) == "number" and dist < 18 then
            local n = AutoStepCount(auto.seg)
            -- 单点段(现在很多段只有作者标的 1 个圈):到了就该停,
            -- 以前回绕到 1 再 ApplyAutoStep,站在点上会每 0.5 秒刷一条自动导航提示
            if n <= 1 then return end
            -- 下一个点如果比玩家高 3 级以上(新手村 1-8 段会合并出 6-7 级的点),
            -- 就再往后跳一个:别把 1 级角色自动带去红名怪区
            local plv = (IL.PlayerLevel and IL.PlayerLevel()) or 0
            local nxt = auto.index
            for _ = 1, n do
                nxt = nxt + 1
                if nxt > n then nxt = 1 end
                local sp = auto.seg.steps[nxt]
                local need = tonumber(sp and sp.lvLo) or 0
                if plv <= 0 or need <= 0 or need <= plv + 2 then break end
            end
            auto.index = nxt
            ApplyAutoStep(true)
        end
    end)
    -- 先建 ticker 再画箭头:ApplyAutoStep 里 HBD/贴图任何一步抛错,
    -- 以前会留下"auto 非空但没有 ticker"的假运行状态(界面显示导航中,箭头不动)
    local okStart, started = pcall(ApplyAutoStep, not silent)
    if not okStart then
        Nav.StopAuto()
        if not silent then Notify("自动导航未启动，请手动选择怪点") end
        return false
    end
    return started
end

function Nav.AdvanceAuto()
    if not auto or AutoBlocked() then return false end
    local n = AutoStepCount(auto.seg)
    if n == 0 then return false end
    auto.index = (auto.index or 1) + 1
    if auto.index > n then auto.index = 1 end
    return ApplyAutoStep(true)
end

local function CancelAutoTicker()
    if auto and auto.ticker and auto.ticker.Cancel then
        pcall(auto.ticker.Cancel, auto.ticker)
    end
    auto = nil
    manualStep = nil
end

-- 手选营地只接管当前路段。先确认导航成功，再停掉旧路线的轮询。
function Nav.GoToCamp(seg, point)
    if IL.instancePaused or InInstance() or not Nav.GoTo(point) then return false end
    local mine, step = IL.Core.ActiveMine(seg)
    CancelAutoTicker()
    manualHold = seg
    if mine and point.mapID == mine.mapID then manualStep = step end
    return true
end

function Nav.StopAuto()
    CancelAutoTicker()
    activePoint = nil
    Nav.HideArrow()
end

-- v4.23.0 跟随路线(默认开):屏幕端/后台只要把"当前段"喂进来,
--   导航就自动挂上,玩家不用再点[自动导航];升级换段时自动从新段第 1 步重来.
--   手动点[停止导航]会把 navFollow 关掉,之后不再自动挂(再开:按钮或 /il run).
function Nav.HasHold(seg)
    return manualHold ~= nil and (manualHold == seg or
        (seg and seg.synthetic and manualHold.synthetic and manualHold.key == seg.key))
end

function Nav.FollowActive(seg, faction)
    if IL.instancePaused or suspended then return false end
    ClearUnsafeTarget()
    if IL.Efficiency and (IL.Efficiency.InCombat() or IL._levelTransition) then return false end
    if not (IL.DB and IL.DB.navFollow) then return false end
    if not seg then return false end
    if auto and auto.seg == seg then return true end      -- 已经是这一段,别重启
    if Nav.HasHold(seg) then return false end            -- 玩家手动点了步骤/备选点
    if not (C_Timer and C_Timer.NewTicker) then return false end
    return Nav.StartAuto(seg, faction, true)
end

-- 后台心跳(2 秒):常驻框隐藏/面板没开也照样跟随当前段.
--   段没变 -> FollowActive 直接返回;换段/升级才重启,开销可忽略.
local followTicker
local followErr = false
function Nav.Init()
    if followTicker then return end
    if not (C_Timer and C_Timer.NewTicker) then return end
    followTicker = C_Timer.NewTicker(2, function()
        if IL.instancePaused then return end
        local ok, err = pcall(function()
            if IL.Efficiency then IL.Efficiency.Tick() end
            ClearUnsafeTarget()
            if not (IL.DB and IL.DB.navFollow) then return end
            local Core = IL.Core
            if not (Core and Core.GetActiveRoute and Core.GetPlayerState) then return end
            local st = Core.GetPlayerState()
            if not st then return end
            Nav.FollowActive(Core.GetActiveRoute(st.level, IL.DB.faction, IL.DB), IL.DB.faction)
        end)
        if not ok and not followErr then
            followErr = true
            Notify("自动导航跟随出错(已跳过): " .. tostring(err))
        end
    end)
end

-- 下一段可能被等级差过滤，不能依赖新目标覆盖旧矿区的箭头和路点。
function Nav.LeaveMiningSegment(seg)
    if not seg or not seg.mining then return end
    local held = manualHold == seg
    if held then manualHold, manualStep = nil, nil end
    if held or (auto and auto.seg == seg) or (activePoint and activePoint.seg == seg) then Nav.StopAuto() end
    if nativeWaypoint and nativeWaypoint.point.seg == seg then ClearAddonWaypoint() end
    if Nav.focusPoint and Nav.focusPoint.seg == seg then Nav.ClearFocus() end
end

-- 换路线/换段时清掉"手动选步"的占位(不改 navFollow 开关)
function Nav.ClearHold()
    Nav.LeaveMiningSegment(manualHold)
    manualHold, manualStep = nil, nil
end

function Nav.SetFollow(on)
    if IL.instancePaused then return IL.DB and IL.DB.navFollow end
    IL.DB = IL.DB or {}
    if on and IL.Efficiency then IL.Efficiency.Refresh(IL.PlayerLevel(), "route") end
    IL.DB.navFollow = on and true or false
    if IL.DB.navFollow then
        Nav.ClearHold()
    else
        Nav.StopAuto()
        ClearAddonWaypoint()
    end
    return IL.DB.navFollow
end

function Nav.PauseForInstance()
    if suspended then return end
    local ownsWaypoint = IsAddonWaypoint(CurrentWaypoint())
    local hasPoint = ownsWaypoint or (arrow and arrow:IsShown() and arrowTarget)
    suspended = { auto = auto, point = hasPoint and activePoint, hold = manualHold, step = manualStep }
    Nav.StopAuto()
    ClearAddonWaypoint()
end

function Nav.ResumeAfterInstance(seg, faction)
    local state = suspended
    suspended = nil
    if state and state.point and not state.auto and (Nav.HasHold(seg) or not state.hold) then
        manualHold, manualStep = state.hold, state.step
        state.point.keepWaypoint = true
        if Nav.GoTo(state.point) then return true end
        Nav.ClearHold()
    end
    if IL.DB and IL.DB.navFollow and seg and not Nav.HasHold(seg) then
        local index = state and state.auto and state.auto.seg == seg and state.auto.index or 1
        return Nav.StartAuto(seg, faction, true, index)
    end
    return false
end

-- 浏览地图可以临时改变焦点，导航状态只读取实际引导的坐标。
function Nav.GetGuidance()
    if auto then
        if auto.flight then return nil, auto.flight end
        if auto.transfer then return nil, IL.Travel.StepLabel(auto.transfer) end
        if auto.waitForWaypoint and not activePoint then return nil, nil, "保留了你的地图标记，清除后将自动继续。" end
        if auto.refreshPending then return nil, nil, "暂缓更新，脱战或升级完成后继续。" end
    end
    return activePoint
end

function Nav.IsAutoRunning()
    return auto ~= nil
end

function Nav.GetAutoStep()
    -- 手动点了第几步(manualHold)时,HUD 的 ">"、大地图当前图钉、"M 地图定位"
    -- 都要跟箭头同一步;以前这里恒返回 1,屏幕高亮和箭头对不上
    if manualHold and manualStep then return manualStep end
    -- HUD 把 nil 显示为 1;手动导航尚未启动时直接返回 1,避免显示"?".
    return auto and auto.index or 1
end
