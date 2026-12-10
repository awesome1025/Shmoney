-- Shmoney: guild leaderboard (the Leaderboard tab). Everyone in your guild running Shmoney shares a small summary of their
-- farming over the hidden guild addon channel (never in chat): best gold/hour and gold farmed this week and
-- all time, hours farmed this week, and their best gold/hour per farm. On by default; the Share switch turns
-- it off (and tells guildmates to drop you). Weeks reset on Tuesday at 15:00 UTC (US reset).
-- Sent: your character name (WoW adds it), class, and those numbers. Nothing else.
local _, ns = ...
local G = {}
ns.Guild = G

G.PREFIX = "Shmoney"
G.MIN_SECS = 900             -- a session needs 15 minutes to count for "best gold/hour"
G.WEEK_EPOCH = 486000        -- Tuesday 1970-01-06 15:00 UTC
G.MAX_FARMS = 20             -- per-farm bests sent
G.KEEP_DAYS = 45             -- members not heard from in 45 days drop off the board

function G.Week(t) return math.floor(((t or time()) - G.WEEK_EPOCH) / 604800) end
function G.WeekEnds() return G.WEEK_EPOCH + (G.Week() + 1) * 604800 end

local function me() return ns.UnitQ(UnitName, "player") or "?" end
-- "Name-Realm" / "Name Realm" -> "Name" (character names have neither dashes nor spaces)
local function short(name) return type(name) == "string" and (name:match("^([^%-%s]+)") or name) or name end
G.Short = short
local function guildName() return IsInGuild and IsInGuild() and GetGuildInfo and GetGuildInfo("player") or nil end
function G.Sharing() return ns.db and ns.db.settings.guildShare ~= false end

-- ------------------------------------------------------------------ your numbers
-- From this character's sessions (sessions saved before 1.0.1 don't know their character, so they count too).
function G.MyStats()
    local name, wk = me(), G.Week()
    local s = { week = wk, wb = 0, wt = 0, ws = 0, at = 0, as = 0, ab = 0, farms = {} }
    for _, r in ipairs(ns.db.sessions) do
        if r.char == nil or r.char == name then
            local secs, val = r.active or 0, r.value or 0
            local gph = secs >= G.MIN_SECS and math.floor(val * 3600 / secs) or 0
            s.at, s.as = s.at + val, s.as + secs
            if gph > s.ab then s.ab, s.abf = gph, r.farm end
            if G.Week(r.stop or r.start or 0) == wk then
                s.wt, s.ws = s.wt + val, s.ws + secs
                if gph > s.wb then s.wb, s.wbf = gph, r.farm end
            end
            if gph > 0 and r.farm and r.farm ~= "custom" and gph > (s.farms[r.farm] or 0) then s.farms[r.farm] = gph end
        end
    end
    local _, cls = UnitClass and UnitClass("player")
    s.class = cls
    return s
end

-- ------------------------------------------------------------------ wire format (each message < 255 bytes)
--   S|1|week|class|wb|wbf|wt|ws|at|as|ab|abf    summary (starts a fresh per-farm list)
--   F|1|farmID=gph;farmID=gph...                 per-farm bests, several messages if needed
--   R|1                                          "send me yours"
--   X|1                                          "I stopped sharing - drop me"
function G.Encode(s)
    local msgs = { table.concat({ "S", "1", s.week, s.class or "", math.floor(s.wb), s.wbf or "", math.floor(s.wt), math.floor(s.ws),
        math.floor(s.at), math.floor(s.as), math.floor(s.ab), s.abf or "" }, "|") }
    local list = {}
    for id, g in pairs(s.farms) do list[#list + 1] = { id, g } end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    local cur = "F|1|"
    for i = 1, math.min(#list, G.MAX_FARMS) do
        local part = list[i][1] .. "=" .. math.floor(list[i][2])
        if #cur + #part + 1 > 240 then msgs[#msgs + 1] = cur; cur = "F|1|" end
        cur = cur .. (cur:sub(-1) == "|" and "" or ";") .. part
    end
    if cur ~= "F|1|" then msgs[#msgs + 1] = cur end
    return msgs
end

local function split(s, sep)
    local out = {}
    for part in (s .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out + 1] = part end
    return out
end

-- Apply one message from `sender` to the guild's table. Returns the kind handled.
function G.Receive(msg, sender, store)
    if type(msg) ~= "string" or not sender then return nil end
    sender = short(sender)
    if sender == me() then return nil end -- your own broadcast coming back (you're on the board anyway)
    store = store or G.Store()
    if not store then return nil end
    local p = split(msg, "|")
    local kind = p[1]
    if kind == "S" then
        local e = { seen = time(), week = tonumber(p[3]) or 0, class = p[4] ~= "" and p[4] or nil,
            wb = tonumber(p[5]) or 0, wbf = p[6] ~= "" and p[6] or nil, wt = tonumber(p[7]) or 0, ws = tonumber(p[8]) or 0,
            at = tonumber(p[9]) or 0, as = tonumber(p[10]) or 0, ab = tonumber(p[11]) or 0, abf = p[12] ~= "" and p[12] or nil, farms = {} }
        store[sender] = e
    elseif kind == "F" then
        local e = store[sender]
        if not e then return nil end
        for _, pair in ipairs(split(p[3] or "", ";")) do
            local id, g = pair:match("^(.+)=(%d+)$")
            if id then e.farms[id] = tonumber(g) end
        end
        e.seen = time()
    elseif kind == "X" then
        store[sender] = nil
    elseif kind == "R" then
        G.ReplySoon()
    else return nil end
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
    return kind
end

-- ------------------------------------------------------------------ storage and sending
function G.Store()
    local g = guildName()
    if not g then return nil end
    ns.db.guild = ns.db.guild or {}
    ns.db.guild[g] = ns.db.guild[g] or {}
    return ns.db.guild[g]
end

local function send(msg)
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then return false end
    return pcall(C_ChatInfo.SendAddonMessage, G.PREFIX, msg, "GUILD")
end

local lastSent = -999
function G.Broadcast(force)
    if not (G.Sharing() and guildName()) then return end
    local t = GetTime()
    if not force and t - lastSent < 30 then return end
    lastSent = t
    for _, m in ipairs(G.Encode(G.MyStats())) do send(m) end
end

local replyPending = false
function G.ReplySoon()
    if replyPending or not G.Sharing() then return end
    replyPending = true
    local delay = 2 + math.random() * 6 -- spread the answers out
    if C_Timer and C_Timer.After then C_Timer.After(delay, function() replyPending = false; G.Broadcast(true) end)
    else replyPending = false; G.Broadcast(true) end
end

-- Ask the guild for their numbers (and send yours).
local lastAsk = -999
function G.Request()
    if not guildName() then return end
    if GetTime() - lastAsk < 20 then return end
    lastAsk = GetTime()
    send("R|1")
    G.Broadcast(true)
end

function G.SetSharing(on)
    ns.db.settings.guildShare = on and true or false
    if on then G.Broadcast(true); ns.Print("sharing your farming numbers with your guild (guild addon channel only).")
    else send("X|1"); ns.Print("stopped sharing with your guild - guildmates' boards drop you.") end
    if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
end

-- ------------------------------------------------------------------ the boards
G.SORTS = { { "gph", "Best g/h" }, { "farmed", "Farmed" }, { "hours", "Hours" } }

-- Everyone on the board: guildmates who shared, plus you (always, so you can see where you'd land).
function G.Members()
    local out, store = {}, G.Store() or {}
    local cutoff = time() - G.KEEP_DAYS * 86400
    local mine = me()
    for name, e in pairs(store) do
        local n = short(name)
        if n ~= mine and (e.seen or 0) >= cutoff then out[#out + 1] = { name = n, e = e } end
    end
    local s = G.MyStats()
    s.seen = time()
    out[#out + 1] = { name = mine, e = s, me = true }
    return out
end

-- One table for the leaderboard: { name, class, me, gph, farm, farmed, secs, e }.
--   period: "week" (resets Tuesday) or "all"
--   sort:   "gph" (best gold/hour, 15+ min sessions), "farmed" (gold) or "hours"
--   filter: a player name, or a farm name - then Best g/h is each player's best on that farm
function G.Table(period, sort, filter)
    filter = (filter or ""):lower()
    local wk, rows = G.Week(), {}
    local week = period ~= "all"
    local function farmName(id) return ns.FarmNameByID(id) or "" end
    for _, m in ipairs(G.Members()) do
        local e = m.e
        local cur = not week or e.week == wk
        local r = { name = m.name, class = e.class, me = m.me, e = e,
            gph = cur and (week and e.wb or e.ab) or 0, farm = cur and farmName(week and e.wbf or e.abf) or "",
            farmed = cur and (week and e.wt or e.at) or 0, secs = cur and (week and e.ws or e.as) or 0 }
        local keep = filter == "" or m.name:lower():find(filter, 1, true) ~= nil
        if not keep then
            -- a farm filter: their best on the matching farm(s)
            local best, bestFarm = 0, nil
            for id, g in pairs(e.farms or {}) do
                if farmName(id):lower():find(filter, 1, true) and g > best then best, bestFarm = g, id end
            end
            if bestFarm then keep = true; r.gph, r.farm = best, farmName(bestFarm) end
        end
        if keep and (r.gph > 0 or r.farmed > 0 or r.secs > 0) then rows[#rows + 1] = r end
    end
    local key = sort == "farmed" and "farmed" or sort == "hours" and "secs" or "gph"
    table.sort(rows, function(x, y) if x[key] ~= y[key] then return x[key] > y[key] end return x.name < y.name end)
    return rows
end

-- ------------------------------------------------------------------ events
function G.Init()
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, G.PREFIX) end
    local f = CreateFrame("Frame")
    pcall(f.RegisterEvent, f, "CHAT_MSG_ADDON")
    f:SetScript("OnEvent", function(_, _, prefix, msg, channel, sender)
        if prefix == G.PREFIX and channel == "GUILD" then ns.Safe("guild", G.Receive, msg, sender) end
    end)
    -- say hello a little after login (the guild roster needs a moment)
    if C_Timer and C_Timer.After then C_Timer.After(20, function() ns.Safe("guild", G.Request) end) end
end
