-- Shmoney: dungeon run guides. A solo route (Zul'Farrak per class, ...) as a step card next to the tracker:
-- what to do now, what's next, the run clock against your best, and your instance entries this hour.
-- Classic has no dungeon maps, so inside there are no coordinates to point an arrow at: the card moves on by
-- itself when a step's boss dies (ENCOUNTER_END) or after a step's fights (you leave combat alive), and the
-- Next / Back buttons (or a keybind) cover the rest. Outside, the arrow points at the entrance.
--
-- Farm data (gen_farms, from solo_routes.json "guide"):
--   f.guide = { instance = 209, entrance = { map, x, y, zone }, steps = { { t, boss, fights, out, tip }, ... } }
--   t: what to do   boss: name (or part of it) of the boss that ends the step   fights: fights that end it
--   out: done outside the instance (reset, run back in)   tip: a short how-to line
local _, ns = ...
local G = {}
ns.Guide = G

G.ENTRY_CAP, G.ENTRY_WINDOW = 5, 3600 -- WoW Forever: 5 instance entries per hour

local GOLD, GRAY, GREEN, ORANGE, WHITE = "|cffffd100", "|cff9d9d9d", "|cff40ff40", "|cffff8020", "|cffffffff"
local W, PAD = 300, 12
local frame

local function now() return time() end
local function state() return ns.charDB and ns.charDB.guide end

function G.Farm()
    local s = state()
    local f = s and ns.FindFarm(s.farm)
    return (f and f.guide) and f or nil
end

-- Guides for an instance, the ones your class can run first.
function G.ForInstance(instID)
    local mine, other = {}, {}
    for _, f in ipairs(ns.Farms()) do
        if f.guide and f.guide.instance == instID then
            if ns.PlayerClassOK(f) then mine[#mine + 1] = f else other[#other + 1] = f end
        end
    end
    return mine, other
end

local function steps(f) return f and f.guide and f.guide.steps or {} end
local function firstInside(f)
    for i, st in ipairs(steps(f)) do if not st.out then return i end end
    return 1
end

-- ------------------------------------------------------------------ instance entries (5 an hour)
local function entries()
    ns.charDB.entries = ns.charDB.entries or {}
    local list, cut = ns.charDB.entries, now() - G.ENTRY_WINDOW
    while list[1] and list[1] <= cut do table.remove(list, 1) end
    return list
end
function G.EntriesThisHour() return #entries() end
-- Seconds until you can enter again (0 when you can now).
function G.NextEntryIn()
    local list = entries()
    if #list < G.ENTRY_CAP then return 0 end
    return math.max(0, list[#list - G.ENTRY_CAP + 1] + G.ENTRY_WINDOW - now())
end

-- ------------------------------------------------------------------ start / move / stop
function G.Start(f, quiet)
    if not (f and f.guide) then return false end
    local inst = ns.Session.InstanceTag()
    local inside = inst and inst.id == f.guide.instance or false
    if not quiet and ns.charDB.guideOff then ns.charDB.guideOff[f.guide.instance] = nil end
    ns.charDB.guide = { farm = f.id, step = inside and firstInside(f) or 1, inside = inside, fights = 0,
        runStart = inside and now() or nil }
    if not quiet then ns.Print("guide: " .. f.name .. ". The card moves on when a step's boss dies; Next / Back (or your keybind) for the rest.") end
    if not inside then G.PointAtEntrance(f) end
    G.Refresh()
    return true
end

-- dismiss: you closed it, so it doesn't open by itself in that dungeon again (until you start one yourself)
function G.Stop(dismiss)
    local f = G.Farm()
    if dismiss and f and ns.charDB then
        ns.charDB.guideOff = ns.charDB.guideOff or {}
        ns.charDB.guideOff[f.guide.instance] = true
    end
    if ns.charDB then ns.charDB.guide = nil end
    G.Refresh()
end

function G.Go(i)
    local s, f = state(), G.Farm()
    if not (s and f) then return end
    local n = #steps(f)
    if i > n then -- past the last step: the run is done, next one starts at the top
        G.FinishRun()
        i = 1
    end
    s.step, s.fights = math.max(1, i), 0
    G.Refresh()
end
function G.Next() local s = state(); if s then G.Go(s.step + 1) end end
function G.Prev() local s = state(); if s then G.Go(s.step - 1) end end

-- A run ends when you walk out after the last inside step (or press Next on the last step).
function G.FinishRun()
    local s, f = state(), G.Farm()
    if not (s and f and s.runStart) then return end
    local secs = now() - s.runStart
    s.runStart = nil
    if secs < 60 then return end
    ns.charDB.guideRuns = ns.charDB.guideRuns or {}
    local r = ns.charDB.guideRuns[f.id] or { n = 0, total = 0 }
    r.n, r.total, r.last = r.n + 1, r.total + secs, secs
    if not r.best or secs < r.best then
        if r.best then ns.Print(string.format("guide: new best run, %s (was %s).", ns.FormatDuration(secs), ns.FormatDuration(r.best))) end
        r.best = secs
    end
    ns.charDB.guideRuns[f.id] = r
end

-- Does this boss end the current step (or a later one: you skipped ahead without pressing Next)?
local function bossMatch(want, name)
    if type(want) ~= "string" or type(name) ~= "string" then return false end
    local ok, hit = pcall(function() return name:lower():find(want:lower(), 1, true) ~= nil end)
    return ok and hit
end
function G.OnBossKill(name)
    local s, f = state(), G.Farm()
    if not (s and f) then return end
    local list = steps(f)
    for i = s.step, #list do
        if bossMatch(list[i].boss, name) then G.Go(i + 1); return true end
    end
    return false
end

-- Out of combat alive: a step that's "these fights" counts one.
function G.OnCombatEnd()
    local s, f = state(), G.Farm()
    if not (s and f and s.inside) then return end
    local st = steps(f)[s.step]
    if not (st and st.fights) then return end
    if ns.UnitQ(UnitIsDeadOrGhost, "player") then return end
    s.fights = (s.fights or 0) + 1
    if s.fights >= st.fights then G.Next() else G.Refresh() end
end

-- Zoning: walking into the guide's instance starts a run at the first inside step (and counts an entry);
-- walking out goes to the outside steps (reset, run back in) with the arrow on the entrance.
function G.OnZoneChange()
    local s = state()
    local inst = ns.Session.InstanceTag()
    local here = inst and inst.id or nil
    -- an entry: into an instance you weren't in a moment ago (a /reload or relog inside isn't one)
    if here and here ~= ns.charDB.lastInst and not G.reloading then
        local list = entries(); list[#list + 1] = now()
    end
    G.reloading = nil
    ns.charDB.lastInst = here
    -- no guide running: entering an instance that has guides opens the one for your class
    if not s and here then
        local mine = G.ForInstance(here)
        if mine[1] and ns.db.settings.autoGuide ~= false and not (ns.charDB.guideOff and ns.charDB.guideOff[here]) then
            G.Start(mine[1], true)
            ns.Print("guide: " .. mine[1].name .. " (" .. (#mine > 1 and (#mine - 1 .. " more for your class - ") or "") .. "/shmoney guide to pick another, /shmoney guide off to stop).")
            s = state()
        end
    end
    local f = G.Farm()
    if s and f then
        local inside = here == f.guide.instance
        if inside and not s.inside then
            s.inside, s.runStart, s.step, s.fights = true, now(), firstInside(f), 0
        elseif not inside and s.inside and not ns.UnitQ(UnitIsDeadOrGhost, "player") then
            s.inside = false
            G.FinishRun()
            local list = steps(f)
            local nextOut
            for i = s.step, #list do if list[i].out then nextOut = i; break end end
            s.step, s.fights = nextOut or 1, 0
            G.PointAtEntrance(f)
        end
    end
    G.Refresh()
end

-- After /reload or a relog the zone event fires again: that isn't a new entry.
function G.Restore() G.reloading = true end

function G.PointAtEntrance(f)
    local e = f and f.guide and f.guide.entrance
    if not (e and e.map and e.x) then return end
    ns.Safe("guide", ns.Waypoint, { map = e.map, x = e.x, y = e.y, zone = e.zone or "", name = f.guide.name or "the entrance" })
end

-- ------------------------------------------------------------------ the card
local function button(parent, text, w, onClick, tipText)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, 20); b:SetText(text); b:SetScript("OnClick", onClick)
    if b.GetFontString and b:GetFontString() then b:GetFontString():SetFontObject("GameFontNormalSmall") end
    if tipText then
        b:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine(tipText, 1, 1, 1, true); GameTooltip:Show() end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    return b
end

local function build()
    frame = CreateFrame("Frame", "ShmoneyGuide", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    frame:SetFrameStrata("MEDIUM"); frame:SetClampedToScreen(true); frame:SetWidth(W)
    local pos = ns.db.ui.guidePos
    if pos then frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else frame:SetPoint("TOP", UIParent, "TOP", 0, -400) end
    if frame.SetBackdrop then
        frame:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            edgeSize = 16, insets = { left = 4, right = 4, top = 4, bottom = 4 } })
        frame:SetBackdropColor(0.02, 0.02, 0.02, 0.9)
    end
    frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        ns.db.ui.guidePos = { p, rp, x, y }
    end)
    local close = CreateFrame("Button", nil, frame)
    close:SetSize(24, 24); close:SetPoint("TOPRIGHT", -4, -4)
    close:SetNormalTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Up")
    close:SetPushedTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Down")
    close:SetHighlightTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight", "ADD")
    close:SetScript("OnClick", function() G.Stop(true); ns.Print("guide closed - it won't open by itself here again. /shmoney guide brings it back.") end)

    frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    frame.title:SetPoint("TOPLEFT", PAD, -10); frame.title:SetPoint("RIGHT", close, "LEFT", -4, 0)
    frame.title:SetJustifyH("LEFT"); frame.title:SetWordWrap(false)
    frame.now = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.now:SetPoint("TOPLEFT", PAD, -32); frame.now:SetWidth(W - 2 * PAD); frame.now:SetJustifyH("LEFT")
    frame.tip = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.tip:SetPoint("TOPLEFT", frame.now, "BOTTOMLEFT", 0, -4); frame.tip:SetWidth(W - 2 * PAD); frame.tip:SetJustifyH("LEFT")
    frame.nxt = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.nxt:SetPoint("TOPLEFT", frame.tip, "BOTTOMLEFT", 0, -6); frame.nxt:SetWidth(W - 2 * PAD); frame.nxt:SetJustifyH("LEFT")
    frame.clock = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.clock:SetPoint("BOTTOMLEFT", PAD, 34); frame.clock:SetPoint("BOTTOMRIGHT", -PAD, 34); frame.clock:SetJustifyH("LEFT")

    frame.back = button(frame, "Back", 60, function() ns.Breadcrumb("clicked guide Back"); G.Prev() end)
    frame.back:SetPoint("BOTTOMLEFT", PAD - 2, 10)
    frame.fwd = button(frame, "Next", 80, function() ns.Breadcrumb("clicked guide Next"); G.Next() end, "Done with this step. Boss steps move on by themselves when the boss dies.")
    frame.fwd:SetPoint("LEFT", frame.back, "RIGHT", 2, 0)
    frame.way = button(frame, "Entrance", 80, function() G.PointAtEntrance(G.Farm()) end, "Point the arrow (or map pin) at the dungeon entrance")
    frame.way:SetPoint("BOTTOMRIGHT", -PAD + 2, 10)
end

function G.Refresh()
    if not ns.db then return end
    local s, f = state(), G.Farm()
    if not (s and f) then if frame then frame:Hide() end; return end
    if not frame then build() end
    local list = steps(f)
    local st = list[s.step] or {}
    frame.title:SetText(GOLD .. ns.ShortFarmName(f.name) .. "|r" .. GRAY .. "   " .. s.step .. "/" .. #list .. "|r")
    local extra = (st.fights and st.fights > 1) and (GRAY .. "  (" .. (s.fights or 0) .. "/" .. st.fights .. " fights)|r") or ""
    frame.now:SetText(WHITE .. (st.t or "") .. "|r" .. extra)
    frame.tip:SetText(st.tip and (GRAY .. st.tip .. "|r") or "")
    local n2 = list[s.step + 1]
    frame.nxt:SetText(n2 and ("Then: " .. n2.t) or "Then: walk out, reset, go again")
    local runs = ns.charDB.guideRuns and ns.charDB.guideRuns[f.id]
    local parts = {}
    if s.runStart then parts[#parts + 1] = "Run " .. WHITE .. ns.FormatDuration(now() - s.runStart) .. "|r" end
    if runs and runs.best then parts[#parts + 1] = "best " .. ns.FormatDuration(runs.best) end
    local used, wait = G.EntriesThisHour(), G.NextEntryIn()
    parts[#parts + 1] = (used >= G.ENTRY_CAP and ORANGE or GREEN) .. "entries " .. used .. "/" .. G.ENTRY_CAP .. "|r"
        .. (wait > 0 and (ORANGE .. " - next in " .. ns.FormatDuration(wait) .. "|r") or "")
    frame.clock:SetText(GRAY .. table.concat(parts, "  |  ") .. "|r")
    frame.way:SetShown(f.guide.entrance ~= nil)
    frame.back:SetEnabled(s.step > 1)
    local h = 32 + (frame.now:GetStringHeight() or 14) + 4 + (frame.tip:GetStringHeight() or 0) + 6 + (frame.nxt:GetStringHeight() or 12) + 56
    frame:SetHeight(math.max(110, h))
    frame:Show()
end

-- ------------------------------------------------------------------ events
local ev = CreateFrame("Frame")
for _, e in ipairs({ "ENCOUNTER_END", "BOSS_KILL" }) do pcall(ev.RegisterEvent, ev, e) end -- not every client has both
ev:SetScript("OnEvent", function(_, event, a, b, _, _, success)
    if event == "ENCOUNTER_END" then
        if success == 1 or success == true then ns.Safe("guide", G.OnBossKill, b) end
    elseif event == "BOSS_KILL" then
        ns.Safe("guide", G.OnBossKill, b)
    end
end)

-- keybinds (Bindings.xml)
BINDING_HEADER_SHMONEY = "Shmoney"
BINDING_NAME_SHMONEY_GUIDE_NEXT = "Dungeon guide: next step"
BINDING_NAME_SHMONEY_GUIDE_PREV = "Dungeon guide: previous step"
function Shmoney_GuideNext() G.Next() end
function Shmoney_GuidePrev() G.Prev() end

-- /shmoney guide [off|next|back|<name or class>]
function G.Slash(rest)
    rest = (rest or ""):lower()
    if rest == "off" or rest == "stop" then G.Stop(true); ns.Print("guide closed - it won't open by itself here again. /shmoney guide brings it back."); return end
    if rest == "next" then G.Next(); return end
    if rest == "back" or rest == "prev" then G.Prev(); return end
    local all = {}
    for _, f in ipairs(ns.Farms()) do if f.guide then all[#all + 1] = f end end
    if rest ~= "" then
        for _, f in ipairs(all) do
            if f.name:lower():find(rest, 1, true) or f.id:lower():find(rest, 1, true) then G.Start(f); return end
        end
    end
    ns.Print("dungeon guides (/shmoney guide <part of the name>):")
    for _, f in ipairs(all) do ns.Print("  " .. (ns.PlayerClassOK(f) and GREEN or GRAY) .. f.name .. "|r") end
end
