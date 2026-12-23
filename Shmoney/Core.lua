-- Shmoney: saved data, farm helpers, events and slash commands.
-- Informational only: it never moves, targets, loots, buys or sells for you.
local ADDON, ns = ...
ns.VERSION = "1.0.4"
ns.URL = "https://github.com/awesome1025/Shmoney"
ns.DISCORD = "https://discord.gg/gGTABbGSVj"
ns.CURSEFORGE = "https://www.curseforge.com/wow/addons/shmoney-gold-farm-finder-tracker"

local DEFAULT_SETTINGS = {
    priceSource = "auto",            -- auto (TSM -> Auctionator -> vendor) | tsm | auctionator | vendor
    tsmSource = "DBRegionSaleAvg",   -- what actually sells; DBMarket / DBMinBuyout also work
    tsmFallback = "DBMarket",
    ahCutPct = 5,
    gearAtVendor = true,             -- random-suffix gear has no reliable AH price
    maxSessions = 300,
    hud = { shown = true },
    filterType = "all",
    fitsMe = false,
    sortKey = "pred",
    -- WoW Forever legacy perk ranks (no game API, so you set them) and how many layers you hop
    legacy = { bountifulHarvest = 0, luremaster = 0, bartering = 0, masterChef = 0, dedicatedStudy = 0 },
    layers = 1,
    autoWaypoint = true,            -- Start farm also sets the waypoint
    autoStart = true,               -- the first kill/loot/gather starts tracking (like Yield)
    mobTips = true,                 -- mob tooltips (worth per kill, stuns/kicks) and coins on farm mobs' nameplates
    mapOverlay = true,              -- the farm's spots and loop on the world map and minimap
    guildShare = true,              -- share your numbers on the guild leaderboard (guild addon channel)
    sellPatience = "normal",        -- slow-seller discount: quick | normal | patient (Prices.Liquidity)
    craftProf = "all", craftCostCap = 50000, craftSort = "profit", craftVendorOnly = false, craftCanMake = false,
}

local function applyDefaults(t, d)
    for k, v in pairs(d) do
        if t[k] == nil then t[k] = type(v) == "table" and ns.ShallowCopy(v) or v
        elseif type(v) == "table" and type(t[k]) == "table" then applyDefaults(t[k], v) end
    end
end

function ns.InitDB()
    ShmoneyDB = ShmoneyDB or {}
    local db = ShmoneyDB
    if (db.schemaVersion or 1) < 2 then
        -- 0.x stored quest/price data; the farm tracker starts clean but keeps nothing it can't use.
        local keep = db.sessions
        for k in pairs(db) do db[k] = nil end
        db.sessions = keep
        db.schemaVersion = 2
    end
    db.sessions = db.sessions or {}
    db.settings = db.settings or {}
    db.ui = db.ui or {}
    applyDefaults(db.settings, DEFAULT_SETTINGS)
    ns.db = db
    ShmoneyCharDB = ShmoneyCharDB or {}
    ns.charDB = ShmoneyCharDB
end

-- ns.Print, breadcrumbs and the blocked-action catcher live in Blocked.lua (loaded first).

function ns.Refresh()
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
    if ns.HUD and ns.HUD.Refresh then ns.HUD.Refresh() end
    if ns.Minimap then ns.Minimap.Refresh() end
    if ns.Mobs then ns.Safe("nameplates", ns.Mobs.RefreshPlates) end
end

-- ------------------------------------------------------------------ farms

local byID
function ns.Farms() return ns.FARMS or {} end
function ns.FindFarm(id)
    if not byID then
        byID = {}
        -- merged camps keep their old ids as aliases so older sessions still find their farm
        for _, f in ipairs(ns.Farms()) do for _, a in ipairs(f.aliases or {}) do byID[a] = byID[a] or f end end
        for _, f in ipairs(ns.Farms()) do byID[f.id] = f end
    end
    return byID[id]
end
-- Dungeon and raid names by instance id (classic ids; new ones are learned when you track a session inside).
ns.INSTANCE_NAMES = { [33] = "Shadowfang Keep", [34] = "The Stockade", [36] = "The Deadmines", [43] = "Wailing Caverns",
    [47] = "Razorfen Kraul", [48] = "Blackfathom Deeps", [70] = "Uldaman", [90] = "Gnomeregan", [109] = "Sunken Temple",
    [129] = "Razorfen Downs", [189] = "Scarlet Monastery", [209] = "Zul'Farrak", [229] = "Blackrock Spire",
    [230] = "Blackrock Depths", [249] = "Onyxia's Lair", [289] = "Scholomance", [309] = "Zul'Gurub", [329] = "Stratholme",
    [349] = "Maraudon", [389] = "Ragefire Chasm", [409] = "Molten Core", [429] = "Dire Maul", [469] = "Blackwing Lair",
    [509] = "Ruins of Ahn'Qiraj", [531] = "Temple of Ahn'Qiraj", [533] = "Naxxramas" }

-- A farm's name from its id, also for dungeon and raid sessions ("instance:289" -> "Scholomance",
-- "instance:229:ubrs" -> "Upper Blackrock Spire"). nil for no farm.
function ns.FarmNameByID(id)
    if type(id) ~= "string" or id == "" or id == "custom" then return nil end
    local f = ns.FindFarm(id)
    if f then return f.name end
    local inst, wing = id:match("^instance:(%d+):?(%w*)$")
    if not inst then return id end
    inst = tonumber(inst)
    for _, w in ipairs((ns.INSTANCE_WINGS and ns.INSTANCE_WINGS[inst]) or {}) do if w.key == wing then return w.name end end
    local learned = ns.db and ns.db.instanceNames
    return (learned and learned[inst]) or ns.INSTANCE_NAMES[inst] or ("Dungeon " .. inst)
end

-- The farm's current name (names change between versions; sessions keep the one they were saved with).
function ns.FarmName(rec)
    local f = rec and rec.farm and ns.FindFarm(rec.farm)
    return f and f.name or (rec and rec.farmName) or "?"
end

-- Live prediction in copper per hour (per run for dungeons), repriced with your current prices.
-- source = "model" (generated) or "measured" (community sessions, when present).
-- Value of one unit for predictions: your price, or a box's expected contents (Mithril Bound Trunk etc.).
-- A box's contents at your prices: { coin = copper, items = { {id, perBox, value}, ... } (most valuable first), total }.
function ns.BoxContents(id)
    local b = ns.FARM_BOX and (ns.FARM_BOX[id] or ns.FARM_BOX[tostring(id)])
    if not b then return nil end
    local out = { coin = b.c or 0, items = {}, total = b.c or 0 }
    for _, x in ipairs(b.i or {}) do
        local v = ns.Prices.Value(x[1]) * x[2]
        out.items[#out.items + 1] = { x[1], x[2], v }
        out.total = out.total + v
    end
    table.sort(out.items, function(a, b2) return a[3] > b2[3] end)
    return out
end

function ns.PredictValue(id)
    local v = ns.Prices.Value(id)
    local live = ns.BoxContents(id)
    if live then return math.max(v, math.floor(live.total)) end
    local c = ns.FARM_CONTENTS and (ns.FARM_CONTENTS[id] or ns.FARM_CONTENTS[tostring(id)])
    if c and c > v then return c end
    return v
end

function ns.FarmPrediction(f, source)
    -- routes with player reports: the reported midpoint is the headline (source "model" gives the model)
    if source == nil and f.reportedGPH then
        return math.floor((f.reportedGPH[1] + f.reportedGPH[2]) / 2 * 10000), 0
    end
    local d = f
    if source == "measured" then
        d = f.measured
        if not d then return nil end
    end
    -- everything is per hour; measured dungeon data is per run, scaled by the measured runs per hour
    local per = (d.coinPH == nil and d.coinPR ~= nil) and "PR" or "PH"
    local scale = per == "PR" and (d.perHour or f.perHour or 1) or 1
    -- model predictions include your layers and legacy perks; measured data is used as recorded
    local mods, itemMult = 1, function() return 1 end
    if source ~= "measured" and ns.Legacy then mods, itemMult = ns.Legacy.Modifiers(f) end
    scale = scale * mods
    local total = (d["coin" .. per] or 0) + (d["other" .. per] or 0)
    for _, it in ipairs(d.items or {}) do
        if it[3] ~= 1 then total = total + ns.PredictValue(it[1]) * it[2] * itemMult(it[1]) end
    end
    local rare = d["rareOther" .. per] or 0
    for _, it in ipairs(d.items or {}) do
        if it[3] == 1 then rare = rare + ns.PredictValue(it[1]) * it[2] * itemMult(it[1]) end
    end
    return math.floor(total * scale), math.floor(rare * scale)
end

-- What a farm really makes swings with contention, layers and rare drops, so the headline is a range (copper/h):
--   low  = the steady loot at 60% (tested farms came in at 50-80% of the model once other farmers were around)
--   high = the steady loot plus the rare drops' average
-- Community sessions widen it to include what people measured. Players' reported ranges are used as they are.
ns.RANGE_LOW = 0.6
function ns.FarmRange(f)
    if f.reportedGPH then return f.reportedGPH[1] * 10000, f.reportedGPH[2] * 10000 end
    local pred, rare = ns.FarmPrediction(f)
    if not pred or pred <= 0 then return nil end
    local lo, hi = math.floor(pred * ns.RANGE_LOW), pred + (rare or 0)
    local meas = f.measured and ns.FarmPrediction(f, "measured")
    if meas and meas > 0 then lo, hi = math.min(lo, meas), math.max(hi, meas) end
    return lo, hi
end

-- "18-31g" (whole gold from 10g up), else both ends in full.
function ns.RangeText(lo, hi, fmt)
    fmt = fmt or ns.ShortCoins
    if lo >= 100000 then return math.floor(lo / 10000 + 0.5) .. "-" .. math.floor(hi / 10000 + 0.5) .. ns.GOLD_ICON end
    return fmt(math.floor(lo)) .. " - " .. fmt(math.floor(hi))
end

function ns.PlayerClassOK(f)
    if not f.classes then return true end
    local _, cls = UnitClass("player")
    for _, c in ipairs(f.classes) do if c == cls then return true end end
    return false
end

-- Does the farm suit this character? Mobs no more than 3 levels above you. Gathering only drops out when we can
-- read your skill and it's below the farm's hard minimum (the lowest node / the zone's fishing skill): a skill we
-- can't read (a collapsed skill header, another client's API) never hides a farm.
function ns.FitsPlayer(f)
    local lvl = UnitLevel("player") or 60
    if f.type == "dungeon" then
        if not ns.PlayerClassOK(f) or lvl < (f.lvlMin or 0) then return false end
        return f.profession == nil or ns.ProfessionSkill(f.profession) ~= nil
    end
    if f.type == "mob" then
        return (f.lvlMax or 0) <= lvl + 3
    end
    if f.type == "herb" or f.type == "ore" then
        local want = f.type == "herb" and "Herbalism" or "Mining"
        local skill = ns.ProfessionSkill(want)
        if skill == nil and next(ns.SkillLines()) then return false end -- your skills are readable: you don't have it
        return skill == nil or skill >= (f.skillReq or 0)
    end
    if f.type == "fish" then
        local skill = ns.Legacy.FishingSkill()
        return skill == nil or skill >= ((f.req and f.req.fishing) or 0)
    end
    return true
end

-- Every skill line, even under a collapsed header ("Secondary Skills" folded away hides Fishing from
-- GetSkillLineInfo): fold-outs are opened to read and closed again. Returns name -> { rank, mod }.
-- Cached 30 s: the farm list asks for every farm on every redraw.
local skillCache, skillAt = nil, -99
function ns.SkillLinesReset() skillCache = nil end
function ns.SkillLines()
    local now = GetTime and GetTime() or 0
    if skillCache and now - skillAt < 30 then return skillCache end
    local out = {}
    if not (GetNumSkillLines and GetSkillLineInfo) then return out end
    skillCache, skillAt = out, now
    local function read()
        local closed = {}
        for i = 1, GetNumSkillLines() do
            local n, isHeader, expanded, rank, _, mod = GetSkillLineInfo(i)
            if isHeader and not expanded then closed[#closed + 1] = n
            elseif n and not isHeader then out[n] = { rank or 0, mod or 0 } end
        end
        return closed
    end
    local closed = read()
    if #closed > 0 and ExpandSkillHeader and CollapseSkillHeader and not (InCombatLockdown and InCombatLockdown()) then
        local was = {}
        for _, n in ipairs(closed) do was[n] = true end
        for i = GetNumSkillLines(), 1, -1 do
            local n, isHeader, expanded = GetSkillLineInfo(i)
            if isHeader and not expanded then ExpandSkillHeader(i) end
        end
        read()
        for i = GetNumSkillLines(), 1, -1 do -- back to how you had it
            local n, isHeader, expanded = GetSkillLineInfo(i)
            if isHeader and expanded and was[n] then CollapseSkillHeader(i) end
        end
    end
    return out
end

function ns.ProfessionSkill(name)
    local line = ns.SkillLines()[name]
    if line then return line[1] end
    if GetProfessions and GetProfessionInfo then
        local a, b, c, d, e = GetProfessions()
        for _, idx in ipairs({ a, b, c, d, e }) do
            if idx then
                local n, _, rank = GetProfessionInfo(idx)
                if n == name then return rank end
            end
        end
    end
    return nil
end

-- Waypoint via TomTom if installed, else the built-in map pin when available.
function ns.Waypoint(f)
    if not (f.map and f.x and f.y) then ns.Print(f.zone .. ": no single spot for this farm - it covers the zone."); return end
    -- a farm: its whole loop goes on your maps, and the pin/arrow moves on to the next spot as you reach each one
    if f.id and ns.FindFarm(f.id) == f and ns.Map then
        ns.Map.SetFarm(f)
        local pts, map, isRoute = ns.Map.Points(f)
        local n = pts and #pts or 1
        local tom = ns.Map.SetTomTom(f, pts, map)
        ns.Map.SetNextPin()
        local what = isRoute and "your recorded route" or (n > 1 and (n .. " spots") or "the camp")
        ns.Print((tom and "TomTom: " or "map: ") .. what .. " in " .. f.zone .. " on your world map and minimap. "
            .. (n > 1 and ("The " .. (tom and "arrow" or "map pin") .. " moves to the next spot as you reach each one; checked spots dim until they respawn.") or ""))
        return
    end
    if TomTom and TomTom.AddWaypoint then
        local spots = f.spots or { { f.x, f.y } }
        for i, p in ipairs(spots) do
            TomTom:AddWaypoint(f.map, p[1] / 100, p[2] / 100, { title = "Shmoney: " .. f.name .. (#spots > 1 and (" #" .. i) or "") })
        end
        ns.Print(#spots > 1 and string.format("TomTom: %d waypoints set in %s - circle through them.", #spots, f.zone)
            or ("TomTom waypoint set: " .. f.zone .. " " .. f.x .. ", " .. f.y))
        return
    end
    local ok = pcall(function()
        C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(f.map, f.x / 100, f.y / 100))
        if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
    end)
    ns.Print(ok and ("map pin set: " .. f.zone .. " " .. f.x .. ", " .. f.y) or (f.zone .. " " .. f.x .. ", " .. f.y))
end

-- ------------------------------------------------------------------ slash commands

local HELP = {
    "|cffffd100/shmoney|r - open the farm browser",
    "/shmoney start <farm id> | pause | stop | discard - control the tracker",
    "/shmoney remove [item] - take an item out of the current session (shift-click it in)",
    "/shmoney setup - the setup window (prices, legacy perks, auto-start)",
    "/shmoney autostart on|off - start tracking on your first kill, loot or gather (default on)",
    "/shmoney hud - show/hide the tracker",
    "/shmoney route record | stop | cancel | clear - record your loop for the farm you're on",
    "/shmoney guide [name] | next | back | off - dungeon run guide (Zul'Farrak per class); keybinds in Key Bindings > Shmoney",
    "/shmoney map on|off - the farm's spots and loop on your world map and minimap",
    "/shmoney mobtips on|off - mob tooltips (worth per kill, stuns/kicks) and coins on farm mobs",
    "/shmoney guild [share on|off] - the guild leaderboard",
    "/shmoney minimap - show/hide the minimap button",
    "/shmoney export [all] - copy codes for your sessions (share them to improve the farm data)",
    "/shmoney price auto|tsm|auctionator|vendor - pricing source (auto = TSM, then Auctionator, then vendor)",
    "/shmoney tsmsource <TSM price source> - e.g. DBRegionSaleAvg (default), DBMarket",
    "/shmoney gear vendor|market - value gear at vendor price (default) or market",
    "/shmoney patience quick|normal|patient - how hard slow-selling items are discounted (default normal)",
    "/shmoney legacy [perk rank] - your WoW Forever legacy perks, e.g. /shmoney legacy luremaster 2",
    "/shmoney status - data and price sources",
    "/shmoney debug - errors and anything WoW blocked, and what you clicked just before (debug clear empties it)",
    "/shmoney taintlog on|off - make WoW log the cause of 'blocked' popups to Logs\\taint.log",
}

function ns.StatusLines()
    local s = ns.db.settings
    local lines = {}
    lines[#lines + 1] = string.format("Farm list: %d farms, generated %s ago.", #ns.Farms(), ns.FormatAge(time() - (ns.FARMS_GENERATED or time())))
    lines[#lines + 1] = "Pricing: " .. s.priceSource .. "  (TSM " .. (ns.Prices.HasTSM() and ("on, " .. s.tsmSource) or "not loaded")
        .. "; Auctionator " .. (ns.Prices.HasAuctionator() and "on" or "not loaded") .. "; gear at " .. (s.gearAtVendor and "vendor" or "market") .. ")"
    local un = 0; for _, r in ipairs(ns.db.sessions) do if not r.exported then un = un + 1 end end
    lines[#lines + 1] = string.format("Sessions saved: %d (%d not exported yet).", #ns.db.sessions, un)
    return lines
end

SLASH_SHMONEY1 = "/shmoney"
SLASH_SHMONEY2 = "/shm"
SlashCmdList.SHMONEY = function(msg)
    ns.Breadcrumb("typed /shmoney " .. (msg or ""))
    local cmd, rest = (msg or ""):match("^(%S*)%s*(.-)%s*$")
    cmd = (cmd or ""):lower()
    local s = ns.db.settings
    if cmd == "" then ns.UI.Toggle()
    elseif cmd == "help" then for _, l in ipairs(HELP) do ns.Print(l) end
    elseif cmd == "craft" or cmd == "crafting" then
        ns.db.ui.tab = "crafting"; ns.UI.Toggle()
    elseif cmd == "start" then
        local f = ns.FindFarm(rest)
        if rest ~= "" and not f then ns.Print("unknown farm id - pick one in /shmoney"); return end
        ns.Session.Start(f)
    elseif cmd == "pause" then ns.Session.TogglePause()
    elseif cmd == "stop" then ns.Session.Stop()
    elseif cmd == "discard" then ns.Session.Stop(true)
    elseif cmd == "remove" then
        local id = ns.ParseItemID(rest) or tonumber(rest)
        local n = id and ns.Session.RemoveItem(id)
        if not ns.Session.current then ns.Print("no session running.")
        elseif not id then ns.Print("usage: /shmoney remove [item] (shift-click the item into the command)")
        elseif n == 0 then ns.Print("that item isn't in this session.")
        else ns.Print("removed " .. n .. " x " .. ((GetItemInfo and GetItemInfo(id)) or ("item " .. id)) .. " from this session."); ns.Refresh() end
    elseif cmd == "hud" then s.hud.shown = not s.hud.shown; ns.HUD.Refresh()
    elseif cmd == "minimap" then ns.Minimap.Toggle()
    elseif cmd == "guide" then ns.Guide.Slash(rest)
    elseif cmd == "route" then
        local v = rest:lower()
        if v == "record" or v == "start" or v == "" then ns.Route.Start()
        elseif v == "stop" or v == "save" then ns.Route.Stop()
        elseif v == "cancel" then ns.Route.Stop(true)
        elseif v == "clear" or v == "delete" then local f = ns.Map.Farm(); if f then ns.Route.Clear(f.id) end
        else ns.Print("usage: /shmoney route record | stop | cancel | clear") end
    elseif cmd == "map" then
        s.mapOverlay = rest:lower() ~= "off"; ns.Map.Redraw()
        ns.Print("map overlay: " .. (s.mapOverlay and "on" or "off"))
    elseif cmd == "mobtips" then
        s.mobTips = rest:lower() ~= "off"; ns.Mobs.RefreshPlates()
        ns.Print("mob tips: " .. (s.mobTips and "on" or "off"))
    elseif cmd == "guild" then
        local v = rest:lower()
        if v == "share off" or v == "off" then ns.Guild.SetSharing(false)
        elseif v == "share on" or v == "on" then ns.Guild.SetSharing(true)
        else ns.db.ui.tab = "guild"; ns.Guild.Request(); if not (ShmoneyFrame and ShmoneyFrame:IsShown()) then ns.UI.Toggle() else ns.UI.Refresh() end end
    elseif cmd == "export" then ns.UI.ShowExport(rest == "all")
    elseif cmd == "price" then
        local v = rest:lower()
        if v == "auto" or v == "tsm" or v == "auctionator" or v == "vendor" then
            s.priceSource = v; ns.Prices.InvalidateCache(); ns.Print("pricing: " .. v); ns.Refresh()
        else ns.Print("usage: /shmoney price auto|tsm|auctionator|vendor") end
    elseif cmd == "tsmsource" and rest ~= "" then
        s.tsmSource = rest; ns.Prices.InvalidateCache(); ns.Print("TSM source: " .. rest); ns.Refresh()
    elseif cmd == "gear" then
        s.gearAtVendor = rest:lower() ~= "market"; ns.Prices.InvalidateCache()
        ns.Print("gear valued at " .. (s.gearAtVendor and "vendor price" or "market price")); ns.Refresh()
    elseif cmd == "legacy" then
        local key, rank = rest:match("^(%S+)%s+(%d+)$")
        if key then
            local found
            for _, p in ipairs(ns.Legacy.PERKS) do
                if p.key:lower() == key:lower() or p.name:lower():gsub(" ", "") == key:lower() then found = p end
            end
            if found and ns.Legacy.SetRank(found.key, rank) then ns.Print(found.name .. " set to " .. ns.Legacy.Rank(found.key) .. "/" .. found.max)
            else ns.Print("unknown perk - try bountifulharvest, luremaster, bartering, masterchef, dedicatedstudy") end
        elseif ns.UI.ShowLegacy then ns.UI.ShowLegacy() end
    elseif cmd == "setup" then ns.UI.ShowWelcome()
    elseif cmd == "autostart" then
        s.autoStart = rest:lower() ~= "off"
        ns.Print("auto-start: " .. (s.autoStart and "on - your first kill, loot or gather starts tracking" or "off - press Start in the tracker"))
    elseif cmd == "patience" then
        local v = rest:lower()
        if ns.Prices.PATIENCE[v] then s.sellPatience = v; ns.Prices.InvalidateCache(); ns.Print("selling patience: " .. v); ns.Refresh()
        else ns.Print("usage: /shmoney patience quick|normal|patient - how much slow-selling items are discounted") end
    elseif cmd == "calibrate" then ns.Calibrate.Start()
    elseif cmd == "debug" and rest:lower() == "clear" then
        ns.db.errors, ns.db.blocked = nil, nil
        ns.Print("debug list cleared.")
    elseif cmd == "debug" then ns.DebugReport()
    elseif cmd == "taintlog" then
        local on = rest:lower() ~= "off"
        local ok = SetCVar and pcall(SetCVar, "taintLog", on and "2" or "0")
        local now = GetCVar and GetCVar("taintLog")
        if on and not (ok and now and now ~= "0") then
            ns.Print("WoW didn't let Shmoney turn it on - type /console taintLog 2 yourself.")
        else
            ns.Print(on and "taint logging on (level 2). Make the popup happen, then /reload: WoW writes the cause to Logs\\taint.log. /shmoney taintlog off when done."
                or "taint logging off.")
        end
    elseif cmd == "status" then for _, l in ipairs(ns.StatusLines()) do ns.Print(l) end
    else ns.Print("unknown command - /shmoney help") end
end

-- ------------------------------------------------------------------ events

local f = CreateFrame("Frame")
-- No COMBAT_LOG_EVENT_UNFILTERED: WoW Forever forbids addons from registering it (that was the
-- "blocked from an action only available to the Blizzard UI" popup at every login). Kills come from
-- your dead target and the corpses you loot instead (Session.CheckTarget / OnLootOpened).
local EVENTS = { "ADDON_LOADED", "PLAYER_LOGIN", "CHAT_MSG_LOOT", "CHAT_MSG_MONEY",
    "UNIT_SPELLCAST_SUCCEEDED", "LOOT_READY", "LOOT_OPENED", "LOOT_CLOSED", "BAG_UPDATE_DELAYED", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA",
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "QUEST_COMPLETE", "QUEST_FINISHED",
}
for _, e in ipairs(EVENTS) do ns.registering = e; f:RegisterEvent(e) end -- a blocked report names the event
ns.registering = nil
local function onEvent(self, event, ...)
    if event == "ADDON_LOADED" then
        if ... == ADDON then ns.InitDB(); ns.FlushBlocked(); self:UnregisterEvent("ADDON_LOADED") end
    elseif event == "PLAYER_LOGIN" then
        ns.Session.Restore()
        ns.Guide.Restore()
        for _, m in ipairs({ "Mobs", "Map", "Guild" }) do if ns[m] and ns[m].Init then ns.Safe(m:lower(), ns[m].Init) end end
        if C_Timer and C_Timer.After then C_Timer.After(8, function() ns.Legacy.LoginReminder() end) end
        if not ns.db.setupDone and C_Timer and C_Timer.After then C_Timer.After(4, function() if not ns.db.setupDone then ns.UI.ShowWelcome() end end) end
        if ns.HUD then ns.HUD.Refresh() end
        if ns.Minimap then ns.Minimap.Refresh() end
    elseif event == "CHAT_MSG_LOOT" then ns.Session.OnLoot((...))
    elseif event == "CHAT_MSG_MONEY" then ns.Session.OnMoney((...))
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellID = ...
        if unit == "player" and spellID then
            local name = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID)) or (GetSpellInfo and GetSpellInfo(spellID))
            ns.Session.OnSpellSucceeded(name)
        end
    elseif event == "LOOT_READY" or event == "LOOT_OPENED" then ns.Session.OnLootOpened() -- fast auto loot can skip LOOT_OPENED
    elseif event == "LOOT_CLOSED" then ns.Session.OnLootClosed()
    elseif event == "BAG_UPDATE_DELAYED" then ns.Session.CheckBags(); if ns.HUD and ns.Session.current then ns.HUD.Refresh() end
    elseif event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
        ns.Session.OnZoneChange()
        ns.Safe("guide", ns.Guide.OnZoneChange)
    elseif event == "QUEST_COMPLETE" or event == "QUEST_FINISHED" then ns.Session.OnQuestWindow(event == "QUEST_COMPLETE")
    elseif event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
        ns.Session.OnCombat(event == "PLAYER_REGEN_DISABLED")
        if event == "PLAYER_REGEN_ENABLED" then ns.Safe("guide", ns.Guide.OnCombatEnd) end
    end
end
f:SetScript("OnEvent", function(self, event, ...) ns.Safe(event, onEvent, self, event, ...) end)

local elapsed, targetCheck = 0, 0
f:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    targetCheck = targetCheck + dt
    -- the clock ticks first, and every step is isolated: an error in one can never stop the clock
    if elapsed >= 1 then
        elapsed = elapsed - 1
        ns.Safe("clock", ns.Session.Tick)
        if ns.Route then ns.Safe("route", ns.Route.Tick) end
        if ns.Map then ns.Safe("map", ns.Map.Tick) end
        if ns.HUD and ns.Session.current then ns.Safe("tracker", ns.HUD.Refresh) end
        if ns.Minimap then ns.Safe("minimap", ns.Minimap.Refresh) end
        if ns.Guide.Farm() then ns.Safe("guide", ns.Guide.Refresh) end
    end
    if targetCheck >= 0.2 then targetCheck = 0; ns.Safe("kill check", ns.Session.CheckTarget) end
    if ns.Map then ns.Safe("minimap pins", ns.Map.OnUpdate, dt) end
end)
