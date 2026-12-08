-- Shmoney: the farm's loop on your maps. Numbered spots and the loop line on the world map, the same spots on
-- the minimap, and one "next spot" pin (TomTom arrow or the game's map pin) that moves on by itself when you get
-- there. Spots you've checked dim until their respawn is up, so you can see which ones are worth going back to.
-- Points: your recorded route for the farm (Route.lua) if you have one, else the farm's pool/camp spots.
local _, ns = ...
local Map = {}
ns.Map = Map

Map.ARRIVE_YARDS = 40
Map.visited = {}      -- [i] = GetTime() when you were last there
Map.nextIndex = 1
Map.dir = 1           -- open paths (a coastline) go out and back: +1 out, -1 back
local OUTDOOR = { [0] = 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 3, 200, 133 + 1 / 3 } -- minimap diameter in yards per zoom
local INDOOR = { [0] = 300, 240, 180, 120, 80, 50 }
local GOLD_LINE = { 1, 0.82, 0, 0.75 }

local function enabled() return ns.db and ns.db.settings.mapOverlay ~= false end
local tomtomUIDs = {}
local function clearTomTom()
    if TomTom and TomTom.RemoveWaypoint then for _, uid in pairs(tomtomUIDs) do pcall(TomTom.RemoveWaypoint, TomTom, uid) end end
    tomtomUIDs = {}
end

-- ------------------------------------------------------------------ which farm, which points
function Map.Farm()
    local id = ns.charDB and ns.charDB.mapFarm
    return id and ns.FindFarm(id) or nil
end

function Map.SetFarm(f)
    if ns.charDB then ns.charDB.mapFarm = f and f.id or nil end
    if not f then clearTomTom() end
    Map.visited, Map.nextIndex, Map.dir = {}, 1, 1
    -- start at the spot nearest to you
    local pts, map = Map.Points(f)
    local px, py
    if pts then px, py = Map.PlayerPos(map) end
    if px then
        local best
        for i, p in ipairs(pts) do
            local d = Map.Yards(map, px, py, p[1], p[2])
            if not best or d < best then best, Map.nextIndex = d, i end
        end
    end
    Map.SetNextPin()
    Map.Redraw()
end

-- { {x, y}, ... } in map percent, the map id, and whether it's your recorded route
function Map.Points(f)
    f = f or Map.Farm()
    if not f then return nil end
    local r = ns.Route and ns.Route.For(f.id)
    if r and r.pts and #r.pts > 1 then return r.pts, r.map or f.map, true end
    if f.spots and f.map then return f.spots, f.map, false end
    if f.x and f.map then return { { f.x, f.y } }, f.map, false end
    return nil
end

-- How long a checked spot stays dim: the farm's respawn, else 5 minutes.
function Map.RespawnSecs(f) return ((f and f.respawnMin) or 5) * 60 end

-- Zone size in yards (width east-west, height north-south), from the game's world coordinates.
local sizes = {}
function Map.ZoneSize(map)
    if sizes[map] == nil then
        local ok, w, h = pcall(function()
            local _, a = C_Map.GetWorldPosFromMapPos(map, CreateVector2D(0, 0))
            local _, b = C_Map.GetWorldPosFromMapPos(map, CreateVector2D(1, 1))
            return math.abs(a.y - b.y), math.abs(a.x - b.x)
        end)
        sizes[map] = (ok and w and w > 0) and { w, h } or false
    end
    return sizes[map] or { 3000, 2000 } -- a typical zone, if the game won't say
end

-- Yards from (x1, y1) to (x2, y2), both in map percent.
function Map.Yards(map, x1, y1, x2, y2)
    local s = Map.ZoneSize(map)
    return math.sqrt(((x2 - x1) / 100 * s[1]) ^ 2 + ((y2 - y1) / 100 * s[2]) ^ 2)
end

-- Your position on a map in percent, or nil (another zone, or inside an instance).
function Map.PlayerPos(map)
    if not (C_Map and C_Map.GetPlayerMapPosition and map) then return nil end
    local pos = C_Map.GetPlayerMapPosition(map, "player")
    if not (pos and pos.GetXY) then return nil end
    local x, y = pos:GetXY()
    if not x or (x == 0 and y == 0) or x < 0 or x > 1 or y < 0 or y > 1 then return nil end
    return x * 100, y * 100
end

-- ------------------------------------------------------------------ next spot
-- TomTom: every spot as a pin that stays put when you reach it (cleardistance 0), arrow on the next one.
function Map.SetTomTom(f, pts, map)
    clearTomTom()
    if not (TomTom and TomTom.AddWaypoint) then return false end
    for i, p in ipairs(pts) do
        local ok, uid = pcall(TomTom.AddWaypoint, TomTom, map, p[1] / 100, p[2] / 100, {
            title = "Shmoney: " .. f.name .. (#pts > 1 and (" #" .. i) or ""), persistent = false, cleardistance = 0, arrivaldistance = 15,
            crazy = false })
        if ok and uid then tomtomUIDs[i] = uid end
    end
    return true
end

-- Point the arrow (TomTom) or the game's single map pin at the next spot.
function Map.SetNextPin()
    local f = Map.Farm()
    local pts, map = Map.Points(f)
    if not pts then return end
    local i = math.min(Map.nextIndex, #pts)
    local p = pts[i]
    if TomTom and TomTom.SetCrazyArrow and tomtomUIDs[i] then
        pcall(TomTom.SetCrazyArrow, TomTom, tomtomUIDs[i], 15, "Shmoney: next spot #" .. i)
    elseif C_Map and C_Map.SetUserWaypoint and UiMapPoint then
        pcall(function()
            C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(map, p[1] / 100, p[2] / 100))
            if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
        end)
    end
end

-- Every second: mark spots you're at as checked, and move "next" on to the next spot that's due.
function Map.Tick()
    if not enabled() then return end
    local f = Map.Farm()
    local pts, map, isRoute = Map.Points(f)
    if not pts or #pts < 2 then return end
    local px, py = Map.PlayerPos(map)
    if not px then return end
    local now, respawn = GetTime(), Map.RespawnSecs(f)
    local arrive = isRoute and 30 or Map.ARRIVE_YARDS
    local moved = false
    for i, p in ipairs(pts) do
        if Map.Yards(map, px, py, p[1], p[2]) <= arrive then
            Map.visited[i] = now
            if i == Map.nextIndex then moved = true end
        end
    end
    if moved then
        local n = #pts
        if f and f.openPath and not isRoute then
            -- out and back along the path: turn round at either end
            local j = Map.nextIndex + Map.dir
            if j < 1 or j > n then Map.dir = -Map.dir; j = Map.nextIndex + Map.dir end
            Map.nextIndex = math.max(1, math.min(n, j))
        else
            -- next = the first spot after this one that isn't still dim
            for step = 1, n do
                local j = (Map.nextIndex - 1 + step) % n + 1
                if not Map.visited[j] or now - Map.visited[j] >= respawn or step == n then Map.nextIndex = j; break end
            end
        end
        Map.SetNextPin()
    end
    Map.Redraw()
end

-- 0..1: how "done" a spot is (1 = just checked, 0 = due again)
function Map.Dim(i, f)
    local t = Map.visited[i]
    if not t then return 0 end
    local left = Map.RespawnSecs(f) - (GetTime() - t)
    return left > 0 and left / Map.RespawnSecs(f) or 0
end

-- ------------------------------------------------------------------ drawing
local worldPins, worldLines, miniPins = {}, {}, {}

local function makePin(parent, size)
    local b = CreateFrame("Frame", nil, parent)
    b:SetSize(size, size)
    b.ring = b:CreateTexture(nil, "OVERLAY")
    b.ring:SetAllPoints(); b.ring:SetTexture("Interface\\Icons\\INV_Misc_Coin_01"); b.ring:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.num = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.num:SetPoint("CENTER", 0, 0)
    b:EnableMouse(true)
    b:SetScript("OnEnter", function(self)
        if not self.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:AddLine(self.tip, 1, 0.82, 0)
        if self.tip2 then GameTooltip:AddLine(self.tip2, 0.8, 0.8, 0.8) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

local function pinTips(pin, i, n, f)
    pin.tip = "Shmoney: spot " .. i .. " of " .. n .. (i == Map.nextIndex and "  (next)" or "")
    local t = Map.visited[i]
    if t then
        local ago = GetTime() - t
        local left = Map.RespawnSecs(f) - ago
        pin.tip2 = "Checked " .. ns.FormatDuration(math.floor(ago)) .. " ago" .. (left > 0 and (" - due in " .. ns.FormatDuration(math.floor(left))) or " - due now")
    else pin.tip2 = "Not checked yet" end
end

local function worldCanvas() return WorldMapFrame and WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child end

function Map.DrawWorld()
    for _, p in ipairs(worldPins) do p:Hide() end
    for _, l in ipairs(worldLines) do l:Hide() end
    local c = worldCanvas()
    if not (c and enabled() and WorldMapFrame:IsShown()) then return end
    local f = Map.Farm()
    local pts, map, isRoute = Map.Points(f)
    if not pts or (WorldMapFrame.GetMapID and WorldMapFrame:GetMapID() ~= map) then return end
    local W, H = c:GetWidth(), c:GetHeight()
    if not (W and W > 0) then return end
    local size = math.max(12, W / 70)
    -- the loop
    if #pts > 1 and c.CreateLine then
        for i = 1, #pts do
            local a, b = pts[i], pts[i % #pts + 1]
            local closing = i == #pts
            if not closing or (isRoute and Map.Yards(map, a[1], a[2], b[1], b[2]) < 400) or (not isRoute and not f.openPath) then
                local l = worldLines[i]
                if not l then l = c:CreateLine(nil, "OVERLAY"); worldLines[i] = l end
                l:SetThickness(math.max(2, W / 450))
                l:SetColorTexture(GOLD_LINE[1], GOLD_LINE[2], GOLD_LINE[3], GOLD_LINE[4])
                l:SetStartPoint("TOPLEFT", c, a[1] / 100 * W, -a[2] / 100 * H)
                l:SetEndPoint("TOPLEFT", c, b[1] / 100 * W, -b[2] / 100 * H)
                l:Show()
            end
        end
    end
    -- the spots (a recorded route only gets a few numbered stops, the line shows the path)
    local every = isRoute and math.max(1, math.floor(#pts / 8)) or 1
    for i, p in ipairs(pts) do
        if (i - 1) % every == 0 or i == Map.nextIndex then
            local pin = worldPins[i]
            if not pin then pin = makePin(c, size); worldPins[i] = pin end
            pin:SetSize(size, size)
            pin:ClearAllPoints(); pin:SetPoint("CENTER", c, "TOPLEFT", p[1] / 100 * W, -p[2] / 100 * H)
            pin.num:SetText(i == Map.nextIndex and "|cff40ff40" .. i .. "|r" or tostring(i))
            pin:SetAlpha(1 - 0.65 * Map.Dim(i, f))
            pinTips(pin, i, #pts, f)
            pin:SetFrameLevel((c:GetFrameLevel() or 1) + 20)
            pin:Show()
        end
    end
end

function Map.DrawMinimap()
    local f = enabled() and Map.Farm()
    local pts, map, isRoute = Map.Points(f or nil)
    if not (f and pts and Minimap) then for _, p in ipairs(miniPins) do p:Hide() end return end
    local px, py = Map.PlayerPos(map)
    if not px then for _, p in ipairs(miniPins) do p:Hide() end return end
    local s = Map.ZoneSize(map)
    local zoom = Minimap.GetZoom and Minimap:GetZoom() or 0
    local diam = ((IsIndoors and IsIndoors()) and INDOOR or OUTDOOR)[zoom] or 466
    local radiusPx = (Minimap:GetWidth() or 140) / 2
    local scale = radiusPx / (diam / 2)
    local rotate = GetCVar and GetCVar("rotateMinimap") == "1"
    local facing = rotate and GetPlayerFacing and GetPlayerFacing() or 0
    local sin, cos = math.sin(facing), math.cos(facing)
    local every = isRoute and math.max(1, math.floor(#pts / 8)) or 1
    for i, p in ipairs(pts) do
        local pin = miniPins[i]
        local want = (i - 1) % every == 0 or i == Map.nextIndex
        if want then
            if not pin then pin = makePin(Minimap, 12); miniPins[i] = pin end
            local dx, dy = (p[1] - px) / 100 * s[1], (p[2] - py) / 100 * s[2]
            if rotate then dx, dy = dx * cos - dy * sin, dx * sin + dy * cos end
            local d = math.sqrt(dx * dx + dy * dy)
            local edge = diam / 2 * 0.9
            if d > edge then
                -- off the minimap: only the next spot shows, pinned to the edge as a direction
                if i == Map.nextIndex then dx, dy = dx / d * edge, dy / d * edge else want = false end
            end
            if want then
                pin:ClearAllPoints(); pin:SetPoint("CENTER", Minimap, "CENTER", dx * scale, -dy * scale)
                pin.num:SetText(i == Map.nextIndex and "|cff40ff40" .. i .. "|r" or "")
                pin:SetAlpha(i == Map.nextIndex and 1 or (1 - 0.65 * Map.Dim(i, f)))
                pinTips(pin, i, #pts, f)
                pin:Show()
            end
        end
        if pin and not want then pin:Hide() end
    end
    for i = #pts + 1, #miniPins do miniPins[i]:Hide() end
end

function Map.Redraw()
    ns.Safe("world map", Map.DrawWorld)
    ns.Safe("minimap pins", Map.DrawMinimap)
end

function Map.Init()
    if WorldMapFrame then
        WorldMapFrame:HookScript("OnShow", function() ns.Safe("world map", Map.DrawWorld) end)
        if hooksecurefunc and WorldMapFrame.OnMapChanged then hooksecurefunc(WorldMapFrame, "OnMapChanged", function() ns.Safe("world map", Map.DrawWorld) end) end
    end
    -- restore "next" for a farm that was on the map before /reload
    if Map.Farm() then Map.SetNextPin() end
end

-- Called often (Core OnUpdate): keeps the minimap pins in place as you move and turn.
local acc = 0
function Map.OnUpdate(dt)
    acc = acc + dt
    if acc < 0.1 then return end
    acc = 0
    if Map.Farm() then Map.DrawMinimap() end
end
