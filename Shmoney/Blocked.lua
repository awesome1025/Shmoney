-- Shmoney: catches "Shmoney has been blocked from an action only available to the Blizzard UI".
-- Loaded FIRST (see the .toc) so it also sees anything that happens while the other files load.
-- Records what WoW blocked, the load phase, the Lua stack and your last Shmoney clicks; prints once chat is ready.
local ADDON, ns = ...

function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Shmoney:|r " .. tostring(msg))
end

-- Load phase, so a block at login says when it happened.
local phase = "loading Shmoney's files"
function ns.LoadPhase() return phase end

-- Breadcrumbs: the last few things you did in Shmoney.
local crumbs = {}
function ns.Breadcrumb(what)
    crumbs[#crumbs + 1] = { what = what, t = GetTime and GetTime() or 0 }
    if #crumbs > 8 then table.remove(crumbs, 1) end
end
function ns.Breadcrumbs() return crumbs end

-- Messages wait until the chat window is ready (anything printed during the loading screen can be lost).
local inWorld, queued = false, {}
local function say(msg)
    if inWorld then ns.Print(msg) else queued[#queued + 1] = msg end
end

local pendingBlocked = {} -- caught before saved data loaded
local function storeBlocked(entry)
    if not ns.db then pendingBlocked[#pendingBlocked + 1] = entry; return end
    ns.db.blocked = ns.db.blocked or {}
    table.insert(ns.db.blocked, 1, entry)
    while #ns.db.blocked > 10 do table.remove(ns.db.blocked) end
    ns.db.lastBlocked = entry
end
function ns.FlushBlocked()
    for _, e in ipairs(pendingBlocked) do storeBlocked(e) end
    pendingBlocked = {}
end

local function context()
    local inCombat = InCombatLockdown and InCombatLockdown() or false
    local trail = {}
    for i = #crumbs, math.max(1, #crumbs - 3), -1 do trail[#trail + 1] = crumbs[i].what end
    local shown = {}
    if ShmoneyFrame and ShmoneyFrame:IsShown() then shown[#shown + 1] = "browser" end
    if ShmoneyHUD and ShmoneyHUD:IsShown() then shown[#shown + 1] = "tracker" end
    local stack = debugstack and debugstack(3, 12, 0) or nil
    return inCombat, table.concat(trail, " < "), table.concat(shown, "+"), stack
end

local function entryFor(event, func)
    local inCombat, trail, shown, stack = context()
    return { event = event, func = func, at = time(), phase = phase, combat = inCombat, trail = trail, shown = shown, stack = stack,
        zone = GetRealZoneText and GetRealZoneText() or nil }
end

local lastEventAt = -10
function ns.OnBlocked(event, who, fn)
    if who ~= ADDON and not (type(who) == "string" and who:find(ADDON)) then return end
    lastEventAt = GetTime and GetTime() or 0
    local e = entryFor(event, tostring(fn) .. (ns.registering and (" (" .. ns.registering .. ")") or ""))
    fn = e.func
    local last = crumbs[#crumbs]
    e.after = last and last.what
    storeBlocked(e)
    local msg = "WoW blocked " .. tostring(fn) .. " while " .. phase
        .. (last and (", right after you " .. last.what) or "") .. (e.combat and ", in combat" or "")
    say("|cffff4040" .. msg .. "|r - /shmoney debug for details.")
    if UIErrorsFrame and UIErrorsFrame.AddMessage then UIErrorsFrame:AddMessage("Shmoney: " .. msg, 1, 0.25, 0.25) end
end

-- Second net: the popup itself, in case the event never reaches us.
function ns.OnBlockedPopup(which, who)
    if which ~= "ADDON_ACTION_FORBIDDEN" and which ~= "ADDON_ACTION_BLOCKED" then return end
    if type(who) ~= "string" or not who:find(ADDON) then return end
    if GetTime and GetTime() - lastEventAt < 2 then return end -- already reported by the event
    local e = entryFor("popup " .. which, "(popup only - WoW didn't send the event)")
    e.after = e.trail ~= "" and e.trail or nil
    storeBlocked(e)
    say("|cffff4040WoW showed the 'blocked' popup for Shmoney|r while " .. phase
        .. (e.trail ~= "" and (" - last clicks: " .. e.trail) or "") .. (e.combat and ", in combat" or "") .. ". /shmoney debug for details.")
end
if hooksecurefunc and StaticPopup_Show then
    hooksecurefunc("StaticPopup_Show", function(which, text1) ns.OnBlockedPopup(which, text1) end)
end

local f = CreateFrame("Frame")
for _, e in ipairs({ "ADDON_ACTION_FORBIDDEN", "ADDON_ACTION_BLOCKED", "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD" }) do f:RegisterEvent(e) end
f:SetScript("OnEvent", function(self, event, a1, a2)
    if event == "ADDON_ACTION_FORBIDDEN" or event == "ADDON_ACTION_BLOCKED" then ns.OnBlocked(event, a1, a2)
    elseif event == "ADDON_LOADED" then
        if a1 == ADDON then phase = "starting up (saved data loaded)" end
    elseif event == "PLAYER_LOGIN" then phase = "logging in"
    elseif event == "PLAYER_ENTERING_WORLD" then
        phase = "entering the world"
        local function ready()
            phase = "playing"; inWorld = true
            for _, m in ipairs(queued) do ns.Print(m) end
            queued = {}
        end
        if C_Timer and C_Timer.After then C_Timer.After(3, ready) else ready() end
    end
end)

-- Secret values: in dungeons and raids the Forever client hides unit details (GUIDs, names, some yes/no answers)
-- from addons. Touching one (indexing it, testing it, passing it on) is an error, so anything read from a unit
-- goes through these: a secret comes back as nil, which callers treat as "can't tell".
function ns.Open(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end
-- fn(...) with secrets in or out turned into nil (a secret unit token as an argument is an error too).
function ns.UnitQ(fn, ...)
    if not fn then return nil end
    for i = 1, select("#", ...) do if issecretvalue and issecretvalue((select(i, ...))) then return nil end end
    local ok, v = pcall(fn, ...)
    if not ok then return nil end
    return ns.Open(v)
end

-- Errors in Shmoney's own code. WoW hides addon errors by default, so a bug that fires every second
-- (say, in the tracker refresh) would otherwise freeze things silently. ns.Safe runs fn; on error it
-- keeps the last 10 (deduplicated) for /shmoney debug and says so in chat once per login.
local errSeen, errWarned = {}, false
function ns.Safe(where, fn, ...)
    local ok, err = pcall(fn, ...)
    if ok then return true end
    local msg = where .. ": " .. tostring(err)
    if errSeen[msg] then return false end
    errSeen[msg] = true
    if ns.db then
        ns.db.errors = ns.db.errors or {}
        local list = ns.db.errors
        table.insert(list, 1, { at = time and time() or 0, msg = msg, phase = phase })
        while #list > 10 do table.remove(list) end
    end
    if not errWarned then
        errWarned = true
        ns.Print("hit an error (the clock keeps running). Type /shmoney debug and post what it says in the Shmoney Discord or a GitHub issue.")
    end
    return false
end

function ns.DebugReport()
    if ns.Drops then local m, c = ns.Drops.Stats(); ns.Print(string.format("drop data: %d mobs, %d corpses looted", m, c)) end
    local errs = ns.db.errors or {}
    if #errs > 0 then
        ns.Print("errors (newest first):")
        for i, e in ipairs(errs) do ns.Print(string.format("%d) %s  %s", i, date("%m-%d %H:%M", e.at), e.msg)) end
    end
    local list = ns.db.blocked or {}
    if #list == 0 then
        ns.Print("no blocked actions recorded since this was installed.")
    else
        for i, e in ipairs(list) do
            ns.Print(string.format("%d) %s  %s  %s  while %s%s%s", i, date("%m-%d %H:%M", e.at), e.event or "", e.func or "?", e.phase or "?",
                e.trail and e.trail ~= "" and ("  after: " .. e.trail) or (e.after and ("  after: " .. e.after) or ""),
                e.combat and "  [combat]" or ""))
        end
    end
    local tl = GetCVar and GetCVar("taintLog")
    ns.Print("taint logging is " .. ((tl and tl ~= "0") and ("on (" .. tl .. ")") or "off") .. ".")
    ns.Print("For the full cause: /shmoney taintlog on, make it happen again, /reload, then attach Logs/taint.log.")
    ns.Print("To report it: screenshot this and post it in the Shmoney Discord (discord.gg/gGTABbGSVj) or open an issue at github.com/awesome1025/Shmoney.")
end
