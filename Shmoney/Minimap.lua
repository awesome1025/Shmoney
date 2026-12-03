-- Shmoney: a square minimap button (deliberately not round, so it stands out from the other addon buttons).
-- Left-click: farm browser.  Right-click: pause/resume, or quick-start a custom session.  Shift-click: tracker.  Drag: move.
-- The gold frame turns green while a session is tracking and orange while it is paused.
local _, ns = ...
local B = {}
ns.Minimap = B

local SIZE, EDGE = 26, 2
local ICON = "Interface\\Icons\\INV_Misc_Coin_02"
local COLORS = {
    idle    = { 1.00, 0.82, 0.00 },  -- gold
    running = { 0.25, 1.00, 0.25 },  -- green
    paused  = { 1.00, 0.50, 0.10 },  -- orange
}

local button, edges, label

local function place()
    local angle = math.rad(ns.db.ui.minimapAngle or 200)
    local r = (Minimap:GetWidth() or 140) / 2 + 8
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

local function onDragUpdate()
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    ns.db.ui.minimapAngle = math.deg((math.atan2 or math.atan)(cy / scale - my, cx / scale - mx))
    place()
end

local function build()
    button = CreateFrame("Button", "ShmoneyMinimapButton", Minimap)
    button:SetSize(SIZE, SIZE)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetMovable(true)

    local bg = button:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 0.9)

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", EDGE + 1, -(EDGE + 1))
    icon:SetPoint("BOTTOMRIGHT", -(EDGE + 1), EDGE + 1)
    icon:SetTexture(ICON)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)  -- trim the built-in round-ish icon border so it reads as a square tile

    -- square border from four bars
    edges = {}
    local function bar(p1, p2, w, h)
        local t = button:CreateTexture(nil, "OVERLAY")
        t:SetPoint(p1); t:SetPoint(p2)
        if w then t:SetWidth(w) else t:SetHeight(h) end
        edges[#edges + 1] = t
    end
    bar("TOPLEFT", "TOPRIGHT", nil, EDGE)
    bar("BOTTOMLEFT", "BOTTOMRIGHT", nil, EDGE)
    bar("TOPLEFT", "BOTTOMLEFT", EDGE, nil)
    bar("TOPRIGHT", "BOTTOMRIGHT", EDGE, nil)

    -- small "$" badge in the corner
    label = button:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    label:SetPoint("BOTTOMRIGHT", -1, 1)
    label:SetText("$")

    local hl = button:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(icon)
    hl:SetColorTexture(1, 1, 1, 0.25)

    button:SetScript("OnClick", function(_, which)
        if IsShiftKeyDown and IsShiftKeyDown() then
            ns.db.settings.hud.shown = not ns.db.settings.hud.shown; ns.HUD.Refresh()
        elseif which == "RightButton" then
            if ns.Session.current then ns.Session.TogglePause()
            else ns.Session.Start(nil) end   -- quick start: track whatever you farm here
        else
            ns.UI.Toggle()
        end
        B.Refresh()
    end)
    button:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", onDragUpdate) end)
    button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    button:SetScript("OnEnter", function(self) B.Tooltip(self) end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    place()
end

function B.Tooltip(owner)
    GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
    GameTooltip:AddLine("Shmoney " .. (ns.VERSION or ""), 1, 0.82, 0)
    local rec = ns.Session.current
    if rec then
        local value = ns.Session.Value(rec)
        GameTooltip:AddLine(rec.farmName .. (rec.paused and "  |cffff8020(paused)|r" or ""), 1, 1, 1)
        GameTooltip:AddDoubleLine("Time", ns.FormatDuration(rec.active or 0), 0.8, 0.8, 0.8, 1, 1, 1)
        GameTooltip:AddDoubleLine("Gold", ns.FormatMoney(value), 0.8, 0.8, 0.8, 1, 1, 1)
        GameTooltip:AddDoubleLine("Gold/hour", ns.FormatMoney(math.floor(ns.Session.PerHour(value, rec))), 0.8, 0.8, 0.8, 0.25, 1, 0.25)
    else
        GameTooltip:AddLine("No farm running", 0.7, 0.7, 0.7)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("|cffffffffLeft-click|r farm browser", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("|cffffffffRight-click|r " .. (rec and (rec.paused and "resume" or "pause") or "quick start (track anything)"), 0.7, 0.7, 0.7)
    GameTooltip:AddLine("|cffffffffShift-click|r show / hide the tracker", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("|cffffffffDrag|r move around the minimap", 0.7, 0.7, 0.7)
    GameTooltip:Show()
end

function B.Refresh()
    if not Minimap then return end
    if ns.db.ui.minimapHidden then
        if button then button:Hide() end
        return
    end
    if not button then build() end
    button:Show()
    local rec = ns.Session.current
    local c = COLORS[rec and (rec.paused and "paused" or "running") or "idle"]
    for _, t in ipairs(edges) do t:SetColorTexture(c[1], c[2], c[3], 1) end
    label:SetTextColor(c[1], c[2], c[3])
end

function B.Toggle()
    ns.db.ui.minimapHidden = not ns.db.ui.minimapHidden
    B.Refresh()
    ns.Print(ns.db.ui.minimapHidden and "minimap button hidden (/shmoney minimap to show it)" or "minimap button shown")
end

function B.Button() return button end
