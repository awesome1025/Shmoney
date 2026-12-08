-- Shmoney: route recorder. Press Record, run your loop once, and Shmoney keeps it for that farm: it's drawn
-- on your world map and minimap (Map.lua) and the next-spot pin follows it. It stops by itself when you come
-- back to where you started, or press Stop. Routes hold map coordinates only, and go out with your export so
-- good loops can become a farm's default route.
local _, ns = ...
local R = {}
ns.Route = R

R.STEP_YARDS = 25   -- a point every 25 yards
R.MAX_RAW = 900     -- 6+ km of running is plenty for one loop
R.MAX_SAVED = 60
R.CLOSE_YARDS = 40  -- back within 40 yards of the start (after going 150+ away) closes the loop

function R.DB()
    ns.db.routes = ns.db.routes or {}
    return ns.db.routes
end

function R.For(farmID) return farmID and ns.db and ns.db.routes and ns.db.routes[farmID] or nil end

-- The farm to record for: the one running, else the one on your map.
local function targetFarm(f)
    if f then return f end
    local rec = ns.Session and ns.Session.current
    local cur = rec and ns.FindFarm(rec.farm)
    return cur or (ns.Map and ns.Map.Farm())
end

function R.Start(f)
    f = targetFarm(f)
    if not (f and f.map) then ns.Print("pick a farm first (start one, or press Waypoint on it), then record your route."); return end
    R.rec = { farm = f.id, name = f.name, map = f.map, pts = {}, t0 = GetTime(), far = false }
    ns.Print("recording your route for " .. f.name .. ": run your loop once. It stops by itself when you're back at the start (or /shmoney route stop).")
    R.Tick()
    ns.Refresh()
end

-- Douglas-Peucker: drop points that sit on a straight line (within tol yards), keeping the shape.
function R.Simplify(pts, map, tol)
    if #pts <= 2 then return pts end
    local s = ns.Map.ZoneSize(map)
    local function xy(p) return p[1] / 100 * s[1], p[2] / 100 * s[2] end
    local keep = { [1] = true, [#pts] = true }
    local function seg(i, j)
        if j <= i + 1 then return end
        local ax, ay = xy(pts[i]); local bx, by = xy(pts[j])
        local dx, dy = bx - ax, by - ay
        local len2 = dx * dx + dy * dy
        local best, bi = -1, nil
        for k = i + 1, j - 1 do
            local px, py = xy(pts[k])
            local d
            if len2 == 0 then d = math.sqrt((px - ax) ^ 2 + (py - ay) ^ 2)
            else
                local t = math.max(0, math.min(1, ((px - ax) * dx + (py - ay) * dy) / len2))
                d = math.sqrt((px - ax - t * dx) ^ 2 + (py - ay - t * dy) ^ 2)
            end
            if d > best then best, bi = d, k end
        end
        if best > tol then keep[bi] = true; seg(i, bi); seg(bi, j) end
    end
    seg(1, #pts)
    local out = {}
    for i, p in ipairs(pts) do if keep[i] then out[#out + 1] = p end end
    return out
end

function R.Stop(cancel)
    local r = R.rec
    R.rec = nil
    if not r then return end
    if cancel then ns.Print("route recording cancelled."); ns.Refresh(); return end
    if #r.pts < 4 then ns.Print("route too short to keep - run the whole loop, then stop."); ns.Refresh(); return end
    local tol = 15
    local pts = R.Simplify(r.pts, r.map, tol)
    while #pts > R.MAX_SAVED do tol = tol * 1.5; pts = R.Simplify(r.pts, r.map, tol) end
    local secs = math.floor(GetTime() - r.t0)
    R.DB()[r.farm] = { v = 1, map = r.map, pts = pts, secs = secs, at = time() }
    ns.Print(string.format("route saved for %s: %d points, a %s loop. It's on your world map and minimap now.", r.name, #pts, ns.FormatDuration(secs)))
    local f = ns.FindFarm(r.farm)
    if f and ns.Map then ns.Map.SetFarm(f) end
    ns.Refresh()
end

function R.Clear(farmID)
    if farmID and R.DB()[farmID] then
        R.DB()[farmID] = nil
        ns.Print("route deleted - the farm's own spots are back on your map.")
        if ns.Map then ns.Map.Redraw() end
        ns.Refresh()
    end
end

-- Every second while recording: a point each time you've moved 25 yards; closes itself when you're back at the start.
function R.Tick()
    local r = R.rec
    if not r then return end
    local px, py = ns.Map.PlayerPos(r.map)
    if not px then return end
    local pts = r.pts
    local last = pts[#pts]
    if not last or ns.Map.Yards(r.map, last[1], last[2], px, py) >= R.STEP_YARDS then
        pts[#pts + 1] = { math.floor(px * 10 + 0.5) / 10, math.floor(py * 10 + 0.5) / 10 }
        if #pts >= R.MAX_RAW then ns.Print("route is very long - saving it."); R.Stop(); return end
    end
    local first = pts[1]
    local d = ns.Map.Yards(r.map, first[1], first[2], px, py)
    if d > 150 then r.far = true end
    if r.far and #pts >= 8 and d <= R.CLOSE_YARDS then
        ns.Print("you're back at the start - loop closed.")
        R.Stop()
    end
end

function R.Recording() return R.rec end
