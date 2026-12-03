-- Shmoney: /shmoney calibrate - asks the game which zone each point of the two continent maps belongs to,
-- on a fine grid, and saves it (ShmoneyDB.zoneGrid). The farm generator (tools/import_zonegrid.js) uses it to
-- put every spawn in the right zone with the client's own zone shapes, so Shmoney needs no other addon's data.
-- It only reads the map API; it takes a few seconds, spread over frames so the game never stalls.
local _, ns = ...
local C = {}
ns.Calibrate = C

C.CONTINENTS = { 1414, 1415 } -- Kalimdor, Eastern Kingdoms
C.STEPS = 400                 -- grid cells per side (~30-40 yards each)
C.ROWS_PER_FRAME = 4
-- one character per zone in a row string; "." = no zone (sea, or outside every zone)
C.ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!#$%&()*+-/:;<=>?@^_{|}~"

local running = false

-- Pure: one grid row as a string, given a lookup (u, v) -> uiMapID or nil. Tested.
function C.Row(lookup, v, steps, ids, idx, continent)
    local chars = {}
    for col = 0, steps - 1 do
        local id = lookup((col + 0.5) / steps, v)
        local ch = "."
        if id and id ~= continent then
            local k = idx[id]
            if not k then
                k = #ids + 1
                if k > #C.ALPHA then k = nil else ids[k] = id; idx[id] = k end
            end
            if k then ch = C.ALPHA:sub(k, k) end
        end
        chars[col + 1] = ch
    end
    return table.concat(chars)
end

local function lookupFor(continent)
    return function(u, v)
        local info = C_Map.GetMapInfoAtPosition(continent, u, v)
        return info and info.mapID or nil
    end
end

function C.Start(steps)
    if running then ns.Print("calibration is already running."); return end
    if not (C_Map and C_Map.GetMapInfoAtPosition) then ns.Print("this game client has no map API for calibration."); return end
    steps = steps or C.STEPS
    local out = { version = 1, steps = steps, built = time(), maps = {} }
    local ci, row, cur = 1, 0, nil
    running = true
    ns.Print("calibrating zone shapes from the game's map... (a few seconds)")
    local function tick()
        local n = 0
        while ci <= #C.CONTINENTS and n < C.ROWS_PER_FRAME do
            local cont = C.CONTINENTS[ci]
            if not cur then cur = { ids = {}, idx = {}, rows = {} }; out.maps[cont] = cur end
            cur.rows[row + 1] = C.Row(lookupFor(cont), (row + 0.5) / steps, steps, cur.ids, cur.idx, cont)
            row, n = row + 1, n + 1
            if row >= steps then cur.idx = nil; ci, row, cur = ci + 1, 0, nil end
        end
        if ci <= #C.CONTINENTS then
            if C_Timer and C_Timer.After then C_Timer.After(0, tick) else tick() end
        else
            running = false
            ns.db.zoneGrid = out
            local zones = 0
            for _, m in pairs(out.maps) do zones = zones + #m.ids end
            ns.Print(string.format("calibration done: %d zones on %d continents. /reload to save it, then tell Claude to import it.", zones, #C.CONTINENTS))
        end
    end
    tick()
end
