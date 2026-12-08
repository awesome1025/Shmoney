-- Shmoney: the live tracker. Two sizes, then the full window:
--   tiny       one line: gold/hour and time                        [arrow] -> detailed
--   detailed   gold/hour, time, kills, status, the loot feed, buttons  [-] -> tiny, [arrow] -> Shmoney window
--   [x] hides it (a running session keeps going; the minimap button brings it back).
-- The loot feed is one line per corpse / box / catch / node, newest first, with what it was worth.
local _, ns = ...
local H = {}
ns.HUD = H

local W_TINY, W_DETAIL = 230, 300
local TOP, ROW, FEED_ROWS = 30, 20, 7
local GREEN, GRAY, GOLD, ORANGE, WHITE = "|cff40ff40", "|cff9d9d9d", "|cffffd100", "|cffff8020", "|cffffffff"
local KIND_ICON = {
    fish = "Interface\\Icons\\Trade_Fishing", herb = "Interface\\Icons\\Trade_Herbalism", ore = "Interface\\Icons\\Trade_Mining",
    skin = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01", box = "Interface\\Icons\\INV_Box_02",
}
local COIN_ICON = "Interface\\Icons\\INV_Misc_Coin_01"

local frame, title, gphText, timeText, unitText, statusText, sep, emptyText, footer, pauseBtn, stopBtn, resetBtn
local miniBtn, expandBtn, closeBtn
local rows = {}

local function ui() return ns.db.ui end

-- Old saves had mini/normal/large; now it's tiny or detailed.
function H.Mode()
    local u = ui()
    if u.hudMode ~= "tiny" and u.hudMode ~= "detailed" then
        u.hudMode = (u.hudMode == "mini" or u.hudMini) and "tiny" or "detailed"
        u.hudMini, u.hudBig = nil, nil
    end
    return u.hudMode
end
function H.SetMode(m) ui().hudMode = (m == "tiny") and "tiny" or "detailed"; H.Refresh() end

-- arrow: tiny -> detailed -> the Shmoney window
function H.Expand()
    if H.Mode() == "tiny" then H.SetMode("detailed")
    elseif ns.UI then ns.UI.Toggle() end
end

local function itemIcon(id)
    if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(id) end
    if GetItemIcon then return GetItemIcon(id) end
    return nil
end
local function itemName(id) return (GetItemInfo and GetItemInfo(id)) or ns.FARM_ITEM_NAMES[id] or ("item " .. id) end
local function qualityHex(id)
    local q = GetItemInfo and select(3, GetItemInfo(id))
    local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    return (c and c.hex) or WHITE
end

local function tip(b, text)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(type(text) == "function" and text() or text, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- The red square buttons Blizzard (and Yield) use.
local function titleButton(parent, art, tipText, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(24, 24)
    b:SetNormalTexture("Interface\\Buttons\\UI-Panel-" .. art .. "-Up")
    b:SetPushedTexture("Interface\\Buttons\\UI-Panel-" .. art .. "-Down")
    b:SetHighlightTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight", "ADD")
    b:SetScript("OnClick", onClick)
    tip(b, tipText)
    return b
end

local function footButton(parent, text, tipText, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetHeight(20); b:SetText(text); b:SetScript("OnClick", onClick)
    if b.GetFontString and b:GetFontString() then b:GetFontString():SetFontObject("GameFontNormalSmall") end
    tip(b, tipText)
    return b
end

local function feedTooltip(self)
    local e = self.event
    if not e then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddDoubleLine(e.src, ns.Coins(math.floor(e.value)), 1, 0.82, 0, 1, 1, 1)
    if (e.coin or 0) > 0 then GameTooltip:AddDoubleLine("Coin", ns.Coins(e.coin), 0.8, 0.8, 0.8, 1, 1, 1) end
    for id, n in pairs(e.items) do
        -- an unopened box shows no value here; the line for opening it shows what was inside
        local right = ns.Session.IsBox(id) and "|cff999999open it to see|r" or ns.Coins(math.floor(ns.Session.FeedItemValue(id) * n))
        GameTooltip:AddDoubleLine(qualityHex(id) .. itemName(id) .. "|r" .. (n > 1 and (" x" .. n) or ""), right, 1, 1, 1, 1, 1, 1)
    end
    GameTooltip:Show()
end

local function build()
    frame = CreateFrame("Frame", "ShmoneyHUD", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    local pos = ui().hudPos
    if pos then frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else frame:SetPoint("TOP", UIParent, "TOP", 0, -120) end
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
        ui().hudPos = { p, rp, x, y }
    end)

    -- title bar: [-] [arrow] [x]
    closeBtn = titleButton(frame, "MinimizeButton", "Hide the tracker. A running session keeps going; the minimap button brings it back.",
        function() ns.db.settings.hud.shown = false; ui().hudIdle = false; H.Refresh() end)
    closeBtn:SetPoint("TOPRIGHT", -4, -4)
    expandBtn = titleButton(frame, "BiggerButton", function() return H.Mode() == "tiny" and "Show details and the loot feed" or "Open the Shmoney window" end,
        function() ns.Breadcrumb("clicked tracker expand"); H.Expand() end)
    expandBtn:SetPoint("RIGHT", closeBtn, "LEFT", 2, 0)
    miniBtn = titleButton(frame, "SmallerButton", "Shrink to one line", function() ns.Breadcrumb("clicked tracker shrink"); H.SetMode("tiny") end)
    miniBtn:SetPoint("RIGHT", expandBtn, "LEFT", 2, 0)
    frame.miniBtn, frame.expandBtn, frame.closeBtn = miniBtn, expandBtn, closeBtn

    title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -10)
    title:SetJustifyH("LEFT"); title:SetWordWrap(false)

    -- stats; hover for the receipt
    local stats = CreateFrame("Frame", nil, frame)
    stats:SetPoint("TOPLEFT", 12, -TOP); stats:SetPoint("TOPRIGHT", -12, -TOP); stats:SetHeight(20)
    stats:EnableMouse(true)
    stats:SetScript("OnEnter", function(self) H.Tooltip(self) end)
    stats:SetScript("OnLeave", function() GameTooltip:Hide() end)
    frame.stats = stats
    gphText = stats:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    gphText:SetPoint("LEFT", 0, 0); gphText:SetJustifyH("LEFT")
    timeText = stats:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    timeText:SetPoint("RIGHT", 0, 0); timeText:SetJustifyH("RIGHT")

    unitText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    unitText:SetPoint("TOPLEFT", 12, -TOP - 22); unitText:SetPoint("TOPRIGHT", -12, -TOP - 22); unitText:SetJustifyH("LEFT"); unitText:SetWordWrap(false)
    statusText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    statusText:SetPoint("TOPLEFT", 12, -TOP - 36); statusText:SetPoint("TOPRIGHT", -12, -TOP - 36); statusText:SetJustifyH("LEFT"); statusText:SetWordWrap(false)

    sep = frame:CreateTexture(nil, "ARTWORK")
    sep:SetHeight(1); sep:SetColorTexture(1, 0.82, 0, 0.45)
    sep:SetPoint("TOPLEFT", 10, -TOP - 52); sep:SetPoint("TOPRIGHT", -10, -TOP - 52)

    -- loot feed rows: icon, what it was (and what dropped), value
    for i = 1, FEED_ROWS do
        local r = CreateFrame("Frame", nil, frame)
        r:SetHeight(ROW)
        r:SetPoint("TOPLEFT", 10, -TOP - 56 - (i - 1) * ROW); r:SetPoint("TOPRIGHT", -10, -TOP - 56 - (i - 1) * ROW)
        r.bg = r:CreateTexture(nil, "BACKGROUND"); r.bg:SetAllPoints(); r.bg:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.04 or 0)
        r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(18, 18); r.icon:SetPoint("LEFT", 1, 0)
        r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        r.value = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.value:SetPoint("RIGHT", -2, 0); r.value:SetJustifyH("RIGHT"); r.value:SetWidth(64)
        r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.name:SetPoint("LEFT", 24, 0); r.name:SetPoint("RIGHT", r.value, "LEFT", -4, 0)
        r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
        r:EnableMouse(true)
        r:SetScript("OnEnter", feedTooltip)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        rows[i] = r
    end
    emptyText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    emptyText:SetPoint("TOP", sep, "BOTTOM", 0, -10)
    emptyText:SetText("Each corpse, box or catch shows here")

    footer = CreateFrame("Frame", nil, frame)
    footer:SetHeight(22); footer:SetPoint("BOTTOMLEFT", 10, 8); footer:SetPoint("BOTTOMRIGHT", -10, 8)
    pauseBtn = footButton(footer, "Pause", function()
        if not ns.Session.current then return "Start tracking whatever you farm here (or pick a farm in the Shmoney window)" end
        return ns.Session.current.paused and "Count loot and time again" or "Stop counting until you press Resume (bank, flying, breaks). Going AFK stops the clock by itself."
    end, function()
        ns.Breadcrumb("clicked tracker " .. (ns.Session.current and "Pause" or "Start"))
        if ns.Session.current then ns.Session.TogglePause() else ns.Session.Start(nil) end
    end)
    stopBtn = footButton(footer, "Stop", "End this session and save it to your history", function() ns.Breadcrumb("clicked tracker Stop"); ns.Session.Stop() end)
    resetBtn = footButton(footer, "Restart", "Throw this session away and start the same farm from zero", function() ns.Breadcrumb("clicked tracker Restart"); ns.Session.Reset() end)
    local bw = math.floor((W_DETAIL - 20 - 4) / 3)
    pauseBtn:SetWidth(bw); stopBtn:SetWidth(bw); resetBtn:SetWidth(bw)
    pauseBtn:SetPoint("LEFT", 0, 0); stopBtn:SetPoint("LEFT", pauseBtn, "RIGHT", 2, 0); resetBtn:SetPoint("LEFT", stopBtn, "RIGHT", 2, 0)
end

-- Value breakdown, like a receipt.
function H.Tooltip(owner)
    local rec = ns.Session.current
    if not rec then return end
    local b = ns.Prices.Breakdown(rec.items)
    local value = ns.Session.Value(rec)
    local function money(c) return ns.Coins(c) end
    GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Shmoney - " .. ns.FarmName(rec), 1, 0.82, 0)
    GameTooltip:AddLine(ns.Spec.Label(rec), 0.7, 0.7, 0.7)
    GameTooltip:AddDoubleLine("Time counted", ns.FormatDuration(rec.active), 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine("Earned", money(value), 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine("   Items you'd sell on the AH", money(b.ah), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("   Items you'd vendor", money(b.vendor), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("   Coin looted", money(rec.coin), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("If you vendored everything", money(b.floor + rec.coin) .. "  (" .. ns.ShortCoins(math.floor(ns.Session.PerHour(b.floor + rec.coin, rec))) .. "/h)", 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine(ns.Session.UnitName(rec):gsub("^%l", string.upper), tostring(ns.Session.Units(rec)), 1, 1, 1, 1, 1, 1)
    local f = ns.FindFarm(rec.farm)
    local lo, hi = nil, nil
    if f then lo, hi = ns.FarmRange(f) end
    if lo then GameTooltip:AddDoubleLine("Expected for this farm", ns.RangeText(lo, hi, money) .. "/h", 0.6, 0.6, 0.6, 0.6, 0.6, 0.6) end
    local top = {}
    for _, it in ipairs(ns.Session.TopItems(rec, 5)) do top[#top + 1] = it end
    if #top > 0 then GameTooltip:AddLine(" ") ; GameTooltip:AddLine("Most valuable so far", 1, 0.82, 0) end
    for _, it in ipairs(top) do
        GameTooltip:AddDoubleLine(qualityHex(it.id) .. itemName(it.id) .. "|r x" .. it.count, money(math.floor(it.value)), 1, 1, 1, 1, 1, 1)
    end
    GameTooltip:AddLine("Quest items, quest rewards and purchases aren't counted.", 0.5, 0.5, 0.5, true)
    GameTooltip:Show()
end

function H.Show() ns.db.settings.hud.shown = true; H.Refresh() end

local function feedLabel(ev)
    local parts = {}
    if (ev.coin or 0) > 0 and not next(ev.items) then return WHITE .. ev.src .. "|r" end
    for id, n in pairs(ev.items) do
        if #parts >= 2 then parts[#parts + 1] = "..."; break end
        parts[#parts + 1] = qualityHex(id) .. itemName(id) .. "|r" .. (n > 1 and (GRAY .. " x" .. n .. "|r") or "")
    end
    return WHITE .. ev.src .. "|r" .. (#parts > 0 and (GRAY .. ":  |r" .. table.concat(parts, GRAY .. ", |r")) or "")
end

local function fillFeed(rec)
    local feed = rec and ns.Session.Feed(rec, FEED_ROWS) or {}
    for i, r in ipairs(rows) do
        local ev = feed[i]
        if ev then
            r.event = ev
            r.icon:SetTexture((ev.best and itemIcon(ev.best)) or KIND_ICON[ev.kind] or COIN_ICON)
            r.name:SetText(feedLabel(ev))
            -- a line that's just an unopened box isn't worth anything yet - opening it gets its own line
            r.value:SetText((ev.hasBox and ev.value < 100) and (GRAY .. "unopened|r") or ns.ShortCoins(math.floor(ev.value)))
            r:Show()
        else
            r.event = nil
            r:Hide()
        end
    end
    return #feed
end

function H.Refresh()
    if not ns.db then return end
    local rec = ns.Session.current
    if not ns.db.settings.hud.shown or (not rec and not ui().hudIdle) then
        if frame then frame:Hide() end
        return
    end
    if not frame then build() end
    frame:Show()
    local tiny = H.Mode() == "tiny"
    frame:SetWidth(tiny and W_TINY or W_DETAIL)
    miniBtn:SetShown(not tiny)
    title:ClearAllPoints(); title:SetPoint("TOPLEFT", 12, -10)
    title:SetPoint("RIGHT", tiny and expandBtn or miniBtn, "LEFT", -4, 0)

    local f = rec and ns.FindFarm(rec.farm)
    local pred = f and ns.FarmPrediction(f)
    local value = rec and ns.Session.Value(rec) or 0
    local perHour = (rec and rec.active >= 1) and math.floor(ns.Session.PerHour(value, rec)) or nil

    if not rec then
        title:SetText(GOLD .. "Shmoney|r")
        gphText:SetText(GRAY .. (tiny and "not tracking" or "0" .. ns.GOLD_ICON .. " / hour") .. "|r")
        timeText:SetText(tiny and "" or (GRAY .. "not tracking|r"))
        unitText:SetText(ns.db.settings.autoStart ~= false and "Starts by itself on your first kill, loot or gather." or ("Press " .. GOLD .. "Start|r, then kill, loot or gather."))
        statusText:SetText(GRAY .. "Or pick a farm in the Shmoney window.|r")
        pauseBtn:SetText("Start"); stopBtn:Disable(); resetBtn:Disable()
    else
        stopBtn:Enable(); resetBtn:Enable()
        title:SetText(GOLD .. ns.ShortFarmName(ns.FarmName(rec)) .. "|r")
        gphText:SetText(perHour and (GREEN .. ns.ShortCoins(perHour) .. (tiny and "/h" or " / hour") .. "|r") or (GRAY .. "0" .. ns.GOLD_ICON .. " / hour|r"))
        timeText:SetText(ns.FormatDuration(rec.active))
        local units, unitName = ns.Session.Units(rec), ns.Session.UnitName(rec)
        unitText:SetText("Earned " .. WHITE .. ns.ShortCoins(value) .. "|r" .. GRAY .. "   |   |r" .. units .. " " .. unitName
            .. (rec.active >= 60 and (GRAY .. string.format(" (%.0f/h)", ns.Session.PerHour(units, rec)) .. "|r") or ""))
        local free = ns.Session.bagsFree
        if free and free <= ns.Session.BAG_WARN and not rec.paused then
            statusText:SetText("|cffff4040" .. (free == 0 and "Bags full|r - loot is being left behind" or ("Bags almost full|r - " .. free .. " free")))
        elseif rec.paused then statusText:SetText(ORANGE .. "Paused|r - stays paused until you press Resume")
        elseif rec.afk then statusText:SetText(ORANGE .. "AFK|r - carries on when you're back")
        elseif rec.waiting then statusText:SetText(GOLD .. "Ready|r - the clock starts on your first kill, loot or gather")
        else statusText:SetText((pred and pred > 0) and (GRAY .. "Expected for this farm: " .. ns.RangeText(ns.FarmRange(f)) .. "/h|r") or (GREEN .. "Tracking|r")) end
        pauseBtn:SetText(rec.paused and "Resume" or "Pause")
    end

    if tiny then
        for _, r in ipairs(rows) do r:Hide() end
        unitText:Hide(); statusText:Hide(); sep:Hide(); emptyText:Hide(); footer:Hide()
        frame:SetHeight(TOP + 28)
        return
    end
    unitText:Show(); statusText:Show(); sep:Show(); footer:Show()
    local shown = fillFeed(rec)
    emptyText:SetShown(shown == 0)
    local body = shown > 0 and (shown * ROW + 4) or 30
    frame:SetHeight(TOP + 56 + body + 36)
end
