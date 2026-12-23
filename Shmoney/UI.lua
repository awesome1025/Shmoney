-- Shmoney: the main window.
--   Farms tab:    filter/search/sort list on the left, a fixed detail card on the right with
--                 Overview / Loot / Route sub-tabs (no endless scrolling), Start / Waypoint / Macro.
--   Crafting tab: every item-making recipe priced live; cheap AH flips and vendor flips, per profession.
--   History tab:  your saved sessions, newest first, with your best and average per farm.
-- Plus the export window and the legacy-perks panel. The "_" button shrinks everything to the tracker.
local _, ns = ...
local UI = {}
ns.UI = UI

local WIDTH, HEIGHT, ROW_H, ROWS = 920, 560, 18, 21
local LIST_W, CARD_W = 568, 316
local GREEN, GRAY, GOLD, ORANGE, RED, WHITE = "|cff40ff40", "|cff909090", "|cffffd100", "|cffff8000", "|cffff4040", "|cffffffff"
local TYPES = { { "all", "All" }, { "mob", "Mobs" }, { "herb", "Herbs" }, { "ore", "Ore" }, { "fish", "Fishing" }, { "dungeon", "Dungeons" }, { "untested", "Untested" } }
local TYPE_LABEL = { mob = "Mob", herb = "Herb", ore = "Ore", fish = "Fish", dungeon = "Dgn" }
local SORTS = { { "pred", "g/h" }, { "mine", "Your g/h" }, { "measured", "Community" }, { "zone", "Zone" } }
local CRAFT_SORTS = { { "profit", "Profit" }, { "vendor", "Vendor flip" }, { "margin", "Margin %" }, { "sold", "Sold/day" } }
local COST_CAPS = { { 10000, "1g" }, { 50000, "5g" }, { 200000, "20g" }, { 0, "any" } }

local frame, tabs, views = nil, {}, {}
local selected, selectedCraft
local farmList, craftList, card, craftCard, statusText, search, craftSearch, sortBtn, craftSortBtn, capBtn
local histList, histCard, histSearch, selectedSession, armedSession -- armed = Delete clicked once
local typeButtons, profButtons = {}, {}
local guildList, guildCard, guildSearch, selectedMember, periodBtn, lbSortBtn

-- ------------------------------------------------------------------ widgets
local function Label(parent, text, template)
    local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
    fs:SetText(text or ""); fs:SetJustifyH("LEFT")
    return fs
end
local function Button(parent, text, w, onClick, h)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, h or 22); b:SetText(text)
    local fs = b.GetFontString and b:GetFontString()
    local tw = fs and fs.GetStringWidth and fs:GetStringWidth()
    if tw and tw + 20 > w then b:SetWidth(tw + 20) end
    b:SetScript("OnClick", function(...) ns.Breadcrumb("clicked " .. text); onClick(...) end)
    return b
end
local function Check(parent, text, get, set)
    local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    c:SetSize(22, 22)
    local l = Label(c, text); l:SetPoint("LEFT", c, "RIGHT", 0, 1)
    c:SetScript("OnShow", function(self) self:SetChecked(get()) end)
    c:SetScript("OnClick", function(self) set(self:GetChecked() and true or false); UI.Refresh() end)
    return c
end
local function Panel(parent)
    local p = CreateFrame("Frame", nil, parent)
    local bg = p:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(0, 0, 0, 0.35)
    return p
end

-- A scrolling list (FauxScrollFrame) with fixed columns.
local function List(parent, name, cols, onPick)
    local L = { rows = {}, data = {} }
    local header = CreateFrame("Frame", nil, parent)
    header:SetSize(LIST_W, ROW_H); header:SetPoint("TOPLEFT", 14, -88)
    local x = 4
    for _, col in ipairs(cols) do
        local fs = Label(header, col[1], "GameFontNormalSmall")
        fs:SetPoint("LEFT", x, 0); fs:SetWidth(col[2] - 4); fs:SetJustifyH(col[3] or "LEFT")
        x = x + col[2]
    end
    local rule = header:CreateTexture(nil, "ARTWORK")
    rule:SetHeight(1); rule:SetPoint("BOTTOMLEFT", 0, -1); rule:SetPoint("BOTTOMRIGHT", -22, -1); rule:SetColorTexture(1, 0.82, 0, 0.35)
    local scroll = CreateFrame("ScrollFrame", name, parent, "FauxScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -2)
    scroll:SetSize(LIST_W - 22, ROWS * ROW_H)
    L.scroll = scroll
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, parent)
        row:SetSize(LIST_W - 22, ROW_H)
        row:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, -(i - 1) * ROW_H)
        local stripe = row:CreateTexture(nil, "BACKGROUND", nil, -1); stripe:SetAllPoints(); stripe:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.035 or 0)
        local hl = row:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
        row.sel = row:CreateTexture(nil, "BACKGROUND"); row.sel:SetAllPoints(); row.sel:SetColorTexture(1, 0.82, 0, 0.14); row.sel:Hide()
        row.cells = {}
        local cx = 4
        for c, col in ipairs(cols) do
            local fs = Label(row, "")
            fs:SetPoint("LEFT", cx, 0); fs:SetWidth(col[2] - 4); fs:SetJustifyH(col[3] or "LEFT"); fs:SetWordWrap(false)
            row.cells[c] = fs
            cx = cx + col[2]
        end
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnClick", function(self, button)
            if not self.item then return end
            if button == "RightButton" and L.onFavorite then L.onFavorite(self.item) else onPick(self.item) end
        end)
        L.rows[i] = row
    end
    function L:Update(current)
        local offset = FauxScrollFrame_GetOffset(self.scroll)
        FauxScrollFrame_Update(self.scroll, #self.data, ROWS, ROW_H)
        for i, row in ipairs(self.rows) do
            local r = self.data[i + offset]
            row.item = r and r.item
            if r then
                for c, fs in ipairs(row.cells) do fs:SetText(r.cells[c] or "") end
                row.sel:SetShown(current == r.item)
                row:Show()
            else row:Hide() end
        end
    end
    scroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, function() L:Update(L.current) end)
    end)
    return L
end

-- ------------------------------------------------------------------ farm helpers
local function money(c) return ns.ShortCoins(math.floor(c or 0)) end
local function lmoney(c) return ns.ListCoins(math.floor(c or 0)) end

-- Favorites: right-click a farm or recipe to star it; starred rows sort to the top.
local STAR = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:12:12|t"
local function isFav(key) return (ns.db.favorites and ns.db.favorites[key]) and true or false end
local function toggleFav(key)
    ns.db.favorites = ns.db.favorites or {}
    ns.db.favorites[key] = (not ns.db.favorites[key]) or nil
    UI.Refresh()
end

-- "TSM - last AH scan 3h ago": where prices come from and how fresh your own scan is
local function priceStatus()
    local src = ns.Prices.HasTSM() and "TSM" or (ns.Prices.HasAuctionator() and "Auctionator" or "vendor prices only")
    local sv = AUCTIONATOR_SAVEDVARS
    local t = type(sv) == "table" and math.max(tonumber(sv.TimeOfLastBrowseScan) or 0, tonumber(sv.TimeOfLastGetAllScan) or 0) or 0
    if t > 0 then src = src .. "  -  last AH scan " .. ns.FormatAge(time() - t) .. " ago" end
    return src
end

-- Headline number for a farm: players' reported range when we have one, else the model at your prices.
-- Headline: a range (players' reported one, else the model's low-high at your prices - see ns.FarmRange).
local function headline(f, fmt)
    if f.reportedGPH then return f.reportedGPH[1] .. "-" .. f.reportedGPH[2] .. ns.GOLD_ICON, "reported by players" end
    local lo, hi = ns.FarmRange(f)
    if not lo then return "?", f.type == "dungeon" and "no data yet - track a run" or "no estimate" end
    return ns.RangeText(lo, hi, fmt or money), "expected range: contested/unlucky - with rare drops"
end

local function lvlText(f)
    if f.type == "herb" or f.type == "ore" then return tostring(f.skillReq or "") end
    if f.type == "fish" then return f.req and tostring(f.req.fishing) or "" end
    if f.lvlMin and f.lvlMax then return f.lvlMin == f.lvlMax and tostring(f.lvlMin) or (f.lvlMin .. "-" .. f.lvlMax) end
    return ""
end

local function farmRows()
    local s = ns.db.settings
    local mine = ns.Session.PersonalStats()
    local q = search and search:GetText() and search:GetText():lower() or ""
    local out = {}
    for _, f in ipairs(ns.Farms()) do
        -- untested leads live only under their own filter
        local ok
        if s.filterType == "untested" then ok = f.untested == true
        else ok = not f.untested and (s.filterType == "all" or f.type == s.filterType) end
        ok = ok and (not s.fitsMe or ns.FitsPlayer(f))
        if ok and q ~= "" then
            local names = {}
            for _, it in ipairs(f.items or {}) do names[#names + 1] = ns.FARM_ITEM_NAMES[it[1]] or "" end
            local hay = (f.name .. " " .. f.zone .. " " .. table.concat(f.mobs or {}, " ") .. " " .. table.concat(names, " ")):lower()
            ok = hay:find(q, 1, true) ~= nil
        end
        if ok then
            local pred = ns.FarmPrediction(f)
            local m = mine[f.id]
            local myGph = m and m.secs > 300 and (m.value * 3600 / m.secs) or nil
            local meas = f.measured and ns.FarmPrediction(f, "measured")
            local head = headline(f, lmoney)
            local fav = isFav(f.id)
            out[#out + 1] = {
                item = f, pred = pred or -1, mine = myGph or -1, meas = meas or -1, fav = fav,
                cells = { fav and STAR or "", f.untested and (ORANGE .. "Test|r") or TYPE_LABEL[f.type] or f.type, ns.ShortFarmName(f.name), f.zone, lvlText(f),
                    (f.reportedGPH and GOLD or "") .. head .. (f.reportedGPH and "|r" or ""),
                    myGph and (GREEN .. lmoney(myGph) .. "|r") or (GRAY .. "-|r") },
            }
        end
    end
    local key = s.sortKey
    table.sort(out, function(a, b)
        if a.fav ~= b.fav then return a.fav end
        if key == "zone" then if a.item.zone ~= b.item.zone then return a.item.zone < b.item.zone end return a.pred > b.pred end
        if key == "mine" and a.mine ~= b.mine then return a.mine > b.mine end
        if key == "measured" and a.meas ~= b.meas then return a.meas > b.meas end
        if a.pred ~= b.pred then return a.pred > b.pred end
        return a.item.name < b.item.name
    end)
    return out
end

-- ------------------------------------------------------------------ farm detail card
local SUBTABS = { { "overview", "Overview" }, { "loot", "Loot" }, { "route", "Route" } }

local function itemName(id) return (GetItemInfo and GetItemInfo(id)) or ns.FARM_ITEM_NAMES[id] or (ns.CRAFT_NAMES and ns.CRAFT_NAMES[id]) or ("item " .. id) end
local function itemIcon(id)
    if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(id) end
    if GetItemIcon then return GetItemIcon(id) end
end

local function chips(f)
    local t = {}
    if f.perHour then
        t[#t + 1] = string.format("%.0f %s/h", f.perHour, f.unit or "")
    end
    if f.runMinutes then t[#t + 1] = f.runMinutes .. " min/run" end
    if f.type ~= "fish" and f.type ~= "herb" and f.type ~= "ore" and f.lvlMin then t[#t + 1] = "lvl " .. lvlText(f) end
    if f.spots then t[#t + 1] = #f.spots .. " pools" end
    if f.respawnMin then t[#t + 1] = f.respawnMin .. "m respawn" end
    if f.skinning then t[#t + 1] = "skin" end
    if f.layers then t[#t + 1] = "spawn-limited" end
    return table.concat(t, GRAY .. "  |  |r")
end

local function overviewText(f)
    local L = {}
    -- requirements with a green/red mark where we can check
    for _, r in ipairs(ns.Legacy.RequirementLines(f)) do L[#L + 1] = "- " .. r end
    if f.classes then
        local cls = {}
        for _, c in ipairs(f.classes) do cls[#cls + 1] = c:sub(1, 1) .. c:sub(2):lower() end
        L[#L + 1] = (ns.PlayerClassOK(f) and GREEN or RED) .. "- " .. table.concat(cls, ", ") .. "|r"
    end
    local perks = ns.Legacy.PerkNote(f)
    if perks then L[#L + 1] = GREEN .. perks .. "|r" end
    if f.untested then
        L[#L + 1] = ORANGE .. "Untested lead|r" .. GRAY .. " - nobody has tracked this yet. Run a session and the numbers become real.|r"
        if f.untestedNote then L[#L + 1] = f.untestedNote end
    elseif f.note then
        L[#L + 1] = f.note
    end
    if f.warning then L[#L + 1] = ORANGE .. f.warning .. "|r" end
    if f.reportedGPH then
        local model = ns.FarmPrediction(f, "model")
        L[#L + 1] = GRAY .. "Model estimate: " .. ((model or 0) > 0 and (money(model) .. "/h") or "none (no classic data)") .. "|r"
    end
    if f.reportedText then L[#L + 1] = GRAY .. f.reportedText .. "|r" end
    if f.measured then
        local m = f.measured
        L[#L + 1] = string.format("%sCommunity:|r %d sessions, %.1f h, %s/h", GOLD, m.sessions or 0, m.hours or 0, money(ns.FarmPrediction(f, "measured")))
    end
    local mine = ns.Session.PersonalStats()[f.id]
    if mine then
        L[#L + 1] = string.format("%sYou:|r %d sessions, %s, %s/h", GOLD, mine.n, ns.FormatDuration(mine.secs),
            money(mine.secs > 0 and (mine.value * 3600 / mine.secs) or 0))
    end
    if #L == 0 then L[1] = GRAY .. "No special requirements." .. "|r" end
    return table.concat(L, "\n")
end

local function routeText(f)
    local L = {}
    local route = ns.Route.For(f.id)
    local recording = ns.Route.Recording()
    if recording and recording.farm == f.id then
        L[#L + 1] = GREEN .. "Recording your route|r - " .. #recording.pts .. " points so far. Run your loop; it stops when you're back at the start."
    elseif route then
        L[#L + 1] = GREEN .. "Your route:|r " .. #route.pts .. " points, a " .. ns.FormatDuration(route.secs or 0) .. " loop. Waypoint puts it on your maps."
    end
    if f.steps then
        for i, s in ipairs(f.steps) do L[#L + 1] = GOLD .. i .. ".|r " .. s end
    elseif f.spots then
        L[#L + 1] = (f.type == "fish" and "Loop these spots" or "Circle these camps") .. " - Waypoint puts them all on your world map and minimap; the pin moves to the next one as you reach each:"
        local n = #f.spots
        for i = 1, math.min(n, 8) do local p = f.spots[i]; L[#L + 1] = "  " .. i .. ".  " .. p[1] .. ", " .. p[2] end
        if n > 8 then L[#L + 1] = GRAY .. "  ...and " .. (n - 8) .. " more on your map." .. "|r" end
        if f.livePools then L[#L + 1] = GRAY .. "About " .. f.livePools .. " of these have a pool up at once; a fished-out pool comes back at another spot after " .. (f.respawnMin or 3) .. " min.|r" end
        if f.type == "mob" and f.mobs then
            L[#L + 1] = "Kill:"
            for i, m in ipairs(f.mobs) do if i > 4 then break end local d = ns.Mobs.ByName(m)
                L[#L + 1] = "  " .. m .. (d and (GRAY .. "  ~" .. money(d.v) .. "/kill|r") or "") .. ((d and d.t) and (ORANGE .. "  " .. d.t .. "|r") or "") end
        end
    elseif f.type == "mob" then
        L[#L + 1] = "Kill, in order of how many you'll get (coin on their nameplate while the farm runs):"
        for i, m in ipairs(f.mobs or {}) do local d = ns.Mobs.ByName(m)
            L[#L + 1] = "  " .. i .. ".  " .. m .. (d and (GRAY .. "  ~" .. money(d.v) .. "/kill|r") or "") .. ((d and d.t) and (ORANGE .. "  " .. d.t .. "|r") or "") end
        if f.x then L[#L + 1] = GRAY .. "Camp center: " .. f.x .. ", " .. f.y .. "|r" end
    elseif f.type == "herb" or f.type == "ore" then
        L[1] = "Loop the zone on your mount. Main nodes:"
        for _, m in ipairs(f.mobs or {}) do L[#L + 1] = "  - " .. m end
    else
        L[1] = GRAY .. "Fish anywhere in this area." .. "|r"
    end
    if f.source then L[#L + 1] = GRAY .. "Source: " .. f.source .. "|r" end
    return table.concat(L, "\n")
end

local LOOT_ROWS = 11
local function buildCard(parent)
    local c = Panel(parent)
    c:SetSize(CARD_W, ROWS * ROW_H + ROW_H + 2)
    c:SetPoint("TOPLEFT", 14 + LIST_W + 8, -88)
    c.title = Label(c, "", "GameFontNormal"); c.title:SetPoint("TOPLEFT", 8, -8); c.title:SetWidth(CARD_W - 16); c.title:SetWordWrap(false)
    c.sub = Label(c, "", "GameFontDisableSmall"); c.sub:SetPoint("TOPLEFT", c.title, "BOTTOMLEFT", 0, -2); c.sub:SetWidth(CARD_W - 16)
    c.big = Label(c, "", "GameFontNormalHuge"); c.big:SetPoint("TOPLEFT", c.sub, "BOTTOMLEFT", 0, -6)
    c.bigNote = Label(c, "", "GameFontDisableSmall"); c.bigNote:SetPoint("LEFT", c.big, "RIGHT", 8, -2)
    c.chips = Label(c, "", "GameFontHighlightSmall"); c.chips:SetPoint("TOPLEFT", c.big, "BOTTOMLEFT", 0, -4); c.chips:SetWidth(CARD_W - 16)
    -- sub-tabs
    c.tabs = {}
    for i, t in ipairs(SUBTABS) do
        local b = Button(c, t[2], 78, function() ns.db.ui.cardTab = t[1]; UI.Refresh() end, 20)
        b:SetPoint("TOPLEFT", 8 + (i - 1) * 82, -96)
        c.tabs[t[1]] = b
    end
    c.text = Label(c, "", "GameFontHighlightSmall")
    c.text:SetPoint("TOPLEFT", 10, -122); c.text:SetWidth(CARD_W - 20); c.text:SetJustifyV("TOP"); c.text:SetSpacing(3)
    c.text:SetHeight(ROWS * ROW_H - 150)
    -- loot rows
    c.loot = {}
    for i = 1, LOOT_ROWS do
        local r = CreateFrame("Frame", nil, c)
        r:SetSize(CARD_W - 20, 16); r:SetPoint("TOPLEFT", 10, -122 - (i - 1) * 17)
        r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(14, 14); r.icon:SetPoint("LEFT")
        r.name = Label(r, ""); r.name:SetPoint("LEFT", 18, 0); r.name:SetWidth(CARD_W - 120); r.name:SetWordWrap(false)
        r.value = Label(r, ""); r.value:SetPoint("RIGHT"); r.value:SetJustifyH("RIGHT")
        r:EnableMouse(true)
        r:SetScript("OnEnter", function(self)
            if not self.itemID then return end
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            if GameTooltip.SetItemByID then GameTooltip:SetItemByID(self.itemID) else GameTooltip:SetHyperlink("item:" .. self.itemID) end
            local v, src = ns.Prices.Value(self.itemID)
            GameTooltip:AddLine("Shmoney: " .. ns.Coins(v) .. " each (" .. src .. ")", 0.25, 1, 0.25)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        c.loot[i] = r
    end
    -- actions
    c.start = Button(c, "Start farm", 96, function()
        if ns.Session.current then ns.Session.Stop()
        elseif selected then
            ns.Session.Start(selected)
            if ns.db.settings.autoWaypoint ~= false and selected.x then ns.Waypoint(selected) end
        end
    end)
    c.start:SetPoint("BOTTOMLEFT", 8, 8)
    c.way = Button(c, "Waypoint", 84, function() if selected then ns.Waypoint(selected) end end)
    c.way:SetPoint("LEFT", c.start, "RIGHT", 4, 0)
    c.macro = Button(c, "Target macro", 104, function()
        if not selected then return end
        if selected.guide then ns.Guide.Start(selected) else ns.Macros.Create(selected) end
    end)
    c.macro:SetPoint("LEFT", c.way, "RIGHT", 4, 0)
    -- route tab: record / stop / delete your own loop
    c.rec = Button(c, "Record route", 110, function()
        if not selected then return end
        local r = ns.Route.Recording()
        if r then ns.Route.Stop() else
            if not (ns.Session.current and ns.Session.current.farm == selected.id) and ns.Map then ns.Map.SetFarm(selected) end
            ns.Route.Start(selected)
        end
        UI.Refresh()
    end, 20)
    c.rec:SetPoint("BOTTOMLEFT", 8, 34)
    c.clr = Button(c, "Delete route", 100, function() if selected then ns.Route.Clear(selected.id) end end, 20)
    c.clr:SetPoint("LEFT", c.rec, "RIGHT", 4, 0)
    return c
end

local function fillCard(f)
    local c = card
    if not f then c.title:SetText("Pick a farm"); c.sub:SetText(""); c.big:SetText(""); c.bigNote:SetText(""); c.chips:SetText(""); c.text:SetText(""); for _, r in ipairs(c.loot) do r:Hide() end return end
    c.title:SetText(f.name)
    c.sub:SetText(f.zone .. ((f.x and f.y) and ("  " .. f.x .. ", " .. f.y) or ""))
    local head, note = headline(f)
    c.big:SetText(GREEN .. head .. "/h|r")
    c.bigNote:SetText(note)
    c.chips:SetText(chips(f))
    local tab = ns.db.ui.cardTab or "overview"
    if tab == "route" and not (f.steps or f.spots or f.mobs or f.map) then tab = "overview" end
    for k, b in pairs(c.tabs) do if k == tab then b:LockHighlight() else b:UnlockHighlight() end end
    for _, r in ipairs(c.loot) do r:Hide() end
    if tab == "loot" then
        c.text:SetText("")
        local scale, itemMult = ns.Legacy.Modifiers(f)
        local rowsData = {}
        local coin = f.coinPH or f.coinPR
        if coin and coin > 0 then rowsData[#rowsData + 1] = { icon = "Interface\\Icons\\INV_Misc_Coin_01", name = "Coin", value = coin * scale } end
        for _, it in ipairs(f.items or {}) do
            local v = ns.PredictValue(it[1])
            local n = it[2] * scale * itemMult(it[1])
            rowsData[#rowsData + 1] = { id = it[1], name = string.format("%s%.1f x %s", it[3] == 1 and ORANGE or "", n, itemName(it[1])),
                value = v * n }
            -- a box (Mithril Bound Trunk...): what's expected inside that many, at your prices
            local box = ns.BoxContents(it[1])
            if box and math.floor(box.total) >= ns.Prices.Value(it[1]) then
                for k, x in ipairs(box.items) do
                    if k > 5 then break end
                    rowsData[#rowsData + 1] = { id = x[1], name = string.format("%s   %.1f x %s|r", GRAY, x[2] * n, itemName(x[1])), value = x[3] * n }
                end
                local rest = box.total - box.coin
                for k, x in ipairs(box.items) do if k <= 5 then rest = rest - x[3] end end
                if box.coin > 0 then rowsData[#rowsData + 1] = { icon = "Interface\\Icons\\INV_Misc_Coin_01", name = GRAY .. "   coin inside|r", value = box.coin * n } end
                if rest * n >= 100 then rowsData[#rowsData + 1] = { name = GRAY .. "   everything else inside|r", value = rest * n } end
            end
        end
        local other = f.otherPH or f.otherPR
        if other and other > 0 then rowsData[#rowsData + 1] = { name = GRAY .. "Everything else (vendor)", value = other * scale } end
        for i, r in ipairs(c.loot) do
            local d = rowsData[i]
            if d then
                r.itemID = d.id
                r.icon:SetTexture(d.icon or (d.id and itemIcon(d.id)) or nil)
                r.name:SetText(d.name)
                r.value:SetText(money(d.value) .. "/h")
                r:Show()
            end
        end
    elseif tab == "route" then
        c.text:SetText(routeText(f))
    else
        c.text:SetText(overviewText(f))
    end
    local onRoute = tab == "route"
    local rec = ns.Route.Recording()
    c.rec:SetShown(onRoute and f.map ~= nil); c.clr:SetShown(onRoute and ns.Route.For(f.id) ~= nil and not rec)
    c.rec:SetText(rec and "Stop recording" or "Record route")
    local running = ns.Session.current
    c.start:SetText(running and "Stop farm" or "Start farm")
    c.start:SetEnabled(running ~= nil or f ~= nil)
    c.macro:SetText(f.guide and "Run guide" or "Target macro")
    c.macro:SetEnabled(f.type == "mob" or f.guide ~= nil)
    c.way:SetEnabled(f.x ~= nil)
end

-- ------------------------------------------------------------------ crafting
local function craftRows()
    local s = ns.db.settings
    local q = craftSearch and craftSearch:GetText() and craftSearch:GetText():lower() or ""
    local cap = s.craftCostCap or 50000
    local out = {}
    for _, c in ipairs(ns.Crafts.List()) do
        local ok = (s.craftProf == "all" or c.p == s.craftProf) and (not s.craftCanMake or ns.Crafts.CanCraft(c))
        if ok and q ~= "" then ok = (ns.Crafts.Title(c) .. " " .. c.p):lower():find(q, 1, true) ~= nil end
        if ok then
            local e = ns.Crafts.Evaluate(c)
            ok = e.cost ~= nil and (cap == 0 or e.cost <= cap)
            if ok and s.craftVendorOnly then ok = (e.vendorProfit or 0) > 0 end
            if ok and (e.profit or 0) <= 0 then ok = false end
            if ok then
                local margin = e.cost > 0 and (e.profit / e.cost) or 99
                local fav = isFav("craft:" .. c.s)
                out[#out + 1] = { item = c, e = e, margin = margin, fav = fav,
                    cells = { fav and STAR or "", ns.Crafts.SHORT[c.p] or c.p, ns.Crafts.Title(c) .. (c.cd and (GRAY .. " (cd)|r") or ""), tostring(c.r or ""),
                        lmoney(e.cost), e.ah and lmoney(e.ah) or (GRAY .. "-|r"), lmoney(e.vendor),
                        GREEN .. "+" .. lmoney(s.craftVendorOnly and e.vendorProfit or e.profit) .. "|r",
                        ns.FormatPerDay(e.sold) or (GRAY .. "-|r") } }
            end
        end
    end
    local key = s.craftSort or "profit"
    table.sort(out, function(a, b)
        if a.fav ~= b.fav then return a.fav end
        local x, y
        if key == "vendor" then x, y = a.e.vendorProfit or -1e9, b.e.vendorProfit or -1e9
        elseif key == "margin" then x, y = a.margin, b.margin
        elseif key == "sold" then x, y = a.e.sold or -1, b.e.sold or -1
        else x, y = a.e.profit, b.e.profit end
        if x ~= y then return x > y end
        return ns.Crafts.Title(a.item) < ns.Crafts.Title(b.item)
    end)
    return out
end

local function buildCraftCard(parent)
    local c = Panel(parent)
    c:SetSize(CARD_W, ROWS * ROW_H + ROW_H + 2)
    c:SetPoint("TOPLEFT", 14 + LIST_W + 8, -88)
    c.title = Label(c, "", "GameFontNormal"); c.title:SetPoint("TOPLEFT", 8, -8); c.title:SetWidth(CARD_W - 16); c.title:SetWordWrap(false)
    c.sub = Label(c, "", "GameFontDisableSmall"); c.sub:SetPoint("TOPLEFT", c.title, "BOTTOMLEFT", 0, -2); c.sub:SetWidth(CARD_W - 16)
    c.big = Label(c, "", "GameFontNormalHuge"); c.big:SetPoint("TOPLEFT", c.sub, "BOTTOMLEFT", 0, -6)
    c.bigNote = Label(c, "", "GameFontDisableSmall"); c.bigNote:SetPoint("LEFT", c.big, "RIGHT", 8, -2)
    c.text = Label(c, "", "GameFontHighlightSmall")
    c.text:SetPoint("TOPLEFT", 10, -80); c.text:SetWidth(CARD_W - 20); c.text:SetJustifyV("TOP"); c.text:SetSpacing(3)
    -- waypoints to the recipe (vendor or the mob that drops it) and to a vendor selling the materials
    c.recBtn = Button(c, "Go to recipe", 110, function() if c.recSpot then ns.Waypoint(c.recSpot) end end)
    c.recBtn:SetPoint("BOTTOMLEFT", 8, 8)
    c.matBtn = Button(c, "Go to vendor", 110, function() if c.matSpot then ns.Waypoint(c.matSpot) end end)
    c.matBtn:SetPoint("LEFT", c.recBtn, "RIGHT", 4, 0)
    return c
end

local function fillCraftCard(c)
    local k = craftCard
    if not c then
        k.title:SetText("Pick a recipe"); k.sub:SetText(""); k.big:SetText(""); k.bigNote:SetText(""); k.text:SetText("")
        k.recBtn:Hide(); k.matBtn:Hide(); return
    end
    local e = ns.Crafts.Evaluate(c)
    k.title:SetText(ns.Crafts.Title(c) .. (c.c ~= 1 and (" x" .. c.c) or ""))
    local cd = c.cd and ("  -  " .. ns.FormatCooldown(c.cd) .. " cooldown" .. (c.sh and " (shared with transmutes)" or "")) or ""
    k.sub:SetText(c.p .. " " .. (c.r or "?") .. cd)
    k.big:SetText(GREEN .. "+" .. money(e.profit) .. "|r")
    k.bigNote:SetText("profit per craft")

    local L = { GOLD .. "Materials|r" }
    for _, m in ipairs(c.m) do
        local each, src = ns.Crafts.MatCost(m[1])
        L[#L + 1] = string.format("  %dx %s  %s%s|r %s(%s)|r", m[2], ns.Crafts.Name(m[1]), WHITE, each and money(each * m[2]) or "?", GRAY, src or "no price")
    end
    L[#L + 1] = "  Total: " .. WHITE .. money(e.cost) .. "|r" .. (ns.Legacy.Rank("bartering") > 0 and (GRAY .. "  (Bartering -" .. ns.Legacy.Rank("bartering") * 5 .. "% at vendors)|r") or "")
    local vendorMats, matSpot = ns.Crafts.VendorMats(c), nil
    for _, vm in ipairs(vendorMats) do
        local v = vm[2]
        if v then
            L[#L + 1] = GRAY .. string.format("  %s: %s, %s %.0f, %.0f", ns.Crafts.Name(vm[1]), v[1], v[2], v[3], v[4]) .. "|r"
            matSpot = matSpot or ns.Crafts.Spot(v[1], v[2], v[3], v[4], v[5])
        end
    end

    L[#L + 1] = " "
    L[#L + 1] = GOLD .. "Sell|r"
    L[#L + 1] = "  AH, after the cut: " .. (e.ah and money(e.ah) or (GRAY .. "no price|r"))
    L[#L + 1] = "  Vendor: " .. money(e.vendor) .. ((e.vendorProfit or 0) > 0 and (GREEN .. "  (vendor flip +" .. money(e.vendorProfit) .. ")|r") or "")
    local perDay = ns.FormatPerDay(e.sold)
    L[#L + 1] = "  Sold per day: " .. (perDay or "?") .. ((e.sold and e.sold < 1 and e.sold > 0) and (ORANGE .. string.format("  (about 1 every %.0f days)", 1 / e.sold) .. "|r") or "")

    L[#L + 1] = " "
    L[#L + 1] = GOLD .. "Recipe|r"
    local lines, recSpot = ns.Crafts.Source(c)
    for _, line in ipairs(lines) do L[#L + 1] = "  " .. line end
    if not ns.Crafts.CanCraft(c) then L[#L + 1] = RED .. "  You don't have " .. c.p .. " " .. (c.r or "") .. "|r" end
    k.text:SetText(table.concat(L, "\n"))

    k.recSpot, k.matSpot = recSpot, matSpot
    k.recBtn:SetShown(recSpot ~= nil)
    k.matBtn:SetShown(matSpot ~= nil)
    k.matBtn:ClearAllPoints()
    if recSpot then k.matBtn:SetPoint("LEFT", k.recBtn, "RIGHT", 4, 0) else k.matBtn:SetPoint("BOTTOMLEFT", 8, 8) end
end

-- ------------------------------------------------------------------ history
local function sessionGPH(r) return ns.Session.PerHour(r.value or 0, r) end

local function historyRows()
    local q = histSearch and histSearch:GetText() and histSearch:GetText():lower() or ""
    local out, list = {}, ns.db.sessions
    for i = #list, 1, -1 do
        local r = list[i]
        if q == "" or ns.FarmName(r):lower():find(q, 1, true) then
            out[#out + 1] = { item = r, cells = { date("%m-%d %H:%M", r.start or 0), ns.ShortFarmName(ns.FarmName(r)), ns.FormatDuration(r.active or 0),
                money(r.value), GREEN .. money(sessionGPH(r)) .. "|r",
                string.format("%.0f %s", ns.Session.PerHour(ns.Session.Units(r), r), ns.Session.UnitName(r)) } }
        end
    end
    return out
end

-- Your record on one farm: sessions, best and average g/h, the last few runs (newest first).
function UI.FarmRecord(farmID)
    local n, secs, value, best, recent = 0, 0, 0, 0, {}
    local list = ns.db.sessions
    for i = #list, 1, -1 do
        local r = list[i]
        if r.farm == farmID then
            n = n + 1; secs = secs + (r.active or 0); value = value + (r.value or 0)
            local g = sessionGPH(r); if g > best then best = g end
            if #recent < 5 then recent[#recent + 1] = g end
        end
    end
    return { n = n, avg = secs > 0 and value * 3600 / secs or 0, best = best, recent = recent }
end

local function buildHistoryCard(parent)
    local c = Panel(parent)
    c:SetSize(CARD_W, ROWS * ROW_H + ROW_H + 2)
    c:SetPoint("TOPLEFT", 14 + LIST_W + 8, -88)
    c.title = Label(c, "", "GameFontNormal"); c.title:SetPoint("TOPLEFT", 8, -8); c.title:SetWidth(CARD_W - 16); c.title:SetWordWrap(false)
    c.sub = Label(c, "", "GameFontDisableSmall"); c.sub:SetPoint("TOPLEFT", c.title, "BOTTOMLEFT", 0, -2); c.sub:SetWidth(CARD_W - 16)
    c.big = Label(c, "", "GameFontNormalHuge"); c.big:SetPoint("TOPLEFT", c.sub, "BOTTOMLEFT", 0, -6)
    c.bigNote = Label(c, "", "GameFontDisableSmall"); c.bigNote:SetPoint("LEFT", c.big, "RIGHT", 8, -2)
    c.text = Label(c, "", "GameFontHighlightSmall")
    c.text:SetPoint("TOPLEFT", 10, -80); c.text:SetWidth(CARD_W - 20); c.text:SetJustifyV("TOP"); c.text:SetSpacing(3)
    c.start = Button(c, "Start this farm", 130, function()
        local r = selectedSession; if not r then return end
        ns.Session.Start(ns.FindFarm(r.farm))
    end)
    c.start:SetPoint("BOTTOMLEFT", 8, 8)
    c.del = Button(c, "Delete", 90, function(self)
        local r = selectedSession; if not r then return end
        if not armedSession then armedSession = r; self:SetText("Click again"); return end
        if armedSession == r then
            for i, x in ipairs(ns.db.sessions) do if x == r then table.remove(ns.db.sessions, i); break end end
            selectedSession = nil
        end
        armedSession = nil; self:SetText("Delete"); UI.Refresh()
    end)
    c.del:SetPoint("BOTTOMRIGHT", -8, 8)
    return c
end

local function fillHistoryCard(r)
    local k = histCard
    if armedSession ~= r then armedSession = nil; k.del:SetText("Delete") end
    if not r then
        k.title:SetText("No sessions yet"); k.sub:SetText(""); k.big:SetText(""); k.bigNote:SetText("")
        k.text:SetText("Start a farm and press Stop when you're done: each session lands here with its gold/hour.")
        k.start:Disable(); k.del:Disable()
        return
    end
    k.start:SetEnabled(ns.FindFarm(r.farm) ~= nil); k.del:Enable()
    k.title:SetText(ns.FarmName(r))
    k.sub:SetText(date("%A %b %d, %H:%M", r.start or 0) .. "  -  " .. ns.Spec.Label(r))
    k.big:SetText(GREEN .. money(sessionGPH(r)) .. "/h|r")
    k.bigNote:SetText("over " .. ns.FormatDuration(r.active or 0))
    local L = {}
    L[#L + 1] = "Earned " .. WHITE .. ns.Coins(r.value or 0) .. "|r" .. GRAY .. "  (coin " .. money(r.coin) .. ")|r"
    L[#L + 1] = string.format("%d %s  %s(%.0f/h)|r", ns.Session.Units(r), ns.Session.UnitName(r), GRAY, ns.Session.PerHour(ns.Session.Units(r), r))
    local f = ns.FindFarm(r.farm)
    local lo, hi = nil, nil
    if f then lo, hi = ns.FarmRange(f) end
    if lo then L[#L + 1] = GRAY .. "Shmoney expected " .. ns.RangeText(lo, hi, money) .. "/h for this farm.|r" end
    local top = ns.Session.TopItems(r, 6)
    if #top > 0 then
        L[#L + 1] = " "; L[#L + 1] = GOLD .. "Best loot|r" .. GRAY .. " (today's prices)|r"
        for _, it in ipairs(top) do L[#L + 1] = string.format("  %s x%d  %s%s|r", itemName(it.id), it.count, WHITE, money(it.value)) end
    end
    local rec = UI.FarmRecord(r.farm)
    if rec.n > 1 then
        local recent = {}
        for _, g in ipairs(rec.recent) do recent[#recent + 1] = money(g) end
        L[#L + 1] = " "; L[#L + 1] = GOLD .. "You on this farm|r"
        L[#L + 1] = string.format("  %d sessions  -  best %s/h  -  average %s/h", rec.n, money(rec.best), money(rec.avg))
        L[#L + 1] = GRAY .. "  Latest: " .. table.concat(recent, ", ") .. "|r"
    end
    k.text:SetText(table.concat(L, "\n"))
end

-- ------------------------------------------------------------------ guild leaderboard
local CLASS_HEX = { WARRIOR = "c79c6e", PALADIN = "f58cba", HUNTER = "abd473", ROGUE = "fff569", PRIEST = "ffffff",
    SHAMAN = "0070de", MAGE = "69ccf0", WARLOCK = "9482c9", DRUID = "ff7d0a" }
local function classColor(name, cls) return "|cff" .. (CLASS_HEX[cls or ""] or "d0d0d0") .. name .. "|r" end
local function hours(secs) return string.format("%.1f", (secs or 0) / 3600) end

local function guildRows()
    local period, sort = ns.db.ui.lbPeriod or "week", ns.db.ui.lbSort or "gph"
    local q = guildSearch and guildSearch:GetText() or ""
    local out = {}
    local function hi(key, text) return (sort == key and WHITE or GRAY) .. text .. "|r" end
    for i, r in ipairs(ns.Guild.Table(period, sort, q)) do
        out[#out + 1] = { item = r, cells = { tostring(i), classColor(r.name, r.class) .. (r.me and (GRAY .. " (you)|r") or ""),
            hi("gph", r.gph > 0 and lmoney(r.gph) or "-"), hi("farmed", lmoney(r.farmed)), hi("hours", hours(r.secs)),
            GRAY .. ns.ShortFarmName(r.farm ~= "" and r.farm or "-") .. "|r",
            r.me and (GRAY .. "now|r") or (GRAY .. ns.FormatAge(time() - ((r.e and r.e.seen) or time())) .. "|r") } }
    end
    return out
end

local function buildGuildCard(parent)
    local c = Panel(parent)
    c:SetSize(CARD_W, ROWS * ROW_H + ROW_H + 2)
    c:SetPoint("TOPLEFT", 14 + LIST_W + 8, -88)
    c.title = Label(c, "", "GameFontNormal"); c.title:SetPoint("TOPLEFT", 8, -8); c.title:SetWidth(CARD_W - 16); c.title:SetWordWrap(false)
    c.sub = Label(c, "", "GameFontDisableSmall"); c.sub:SetPoint("TOPLEFT", c.title, "BOTTOMLEFT", 0, -2); c.sub:SetWidth(CARD_W - 16)
    c.big = Label(c, "", "GameFontNormalHuge"); c.big:SetPoint("TOPLEFT", c.sub, "BOTTOMLEFT", 0, -6)
    c.bigNote = Label(c, "", "GameFontDisableSmall"); c.bigNote:SetPoint("LEFT", c.big, "RIGHT", 8, -2)
    c.text = Label(c, "", "GameFontHighlightSmall")
    c.text:SetPoint("TOPLEFT", 10, -80); c.text:SetWidth(CARD_W - 20); c.text:SetJustifyV("TOP"); c.text:SetSpacing(3)
    c.share = Button(c, "", 130, function() ns.Guild.SetSharing(not ns.Guild.Sharing()) end)
    c.share:SetPoint("BOTTOMLEFT", 8, 8)
    c.ask = Button(c, "Refresh", 80, function() ns.Guild.Request(); UI.Refresh() end)
    c.ask:SetPoint("LEFT", c.share, "RIGHT", 4, 0)
    return c
end

local function fillGuildCard(r)
    local k = guildCard
    k.share:SetText(ns.Guild.Sharing() and "Sharing: on" or "Sharing: off")
    if not (IsInGuild and IsInGuild()) then
        k.title:SetText("Not in a guild"); k.sub:SetText(""); k.big:SetText(""); k.bigNote:SetText("")
        k.text:SetText("Join a guild: everyone in it running Shmoney shows up here, ranked by gold per hour, gold farmed and hours, this week and all time.")
        return
    end
    if not r then
        k.title:SetText("No one yet"); k.sub:SetText(""); k.big:SetText(""); k.bigNote:SetText("")
        k.text:SetText("Guildmates show up once they run Shmoney 1.0.1+ and log in. Refresh asks everyone online for their numbers.")
        return
    end
    local e = r.e or {}
    k.title:SetText(classColor(r.name, r.class) .. (r.me and (GRAY .. " (you)|r") or ""))
    k.sub:SetText(r.me and "your numbers, as your guild sees them" or ("last heard " .. ns.FormatAge(time() - (e.seen or time())) .. " ago"))
    local weekly = e.week == ns.Guild.Week()
    k.big:SetText(GREEN .. money(weekly and e.wb or 0) .. "/h|r"); k.bigNote:SetText("best session this week")
    local function fname(id) local n = ns.FarmNameByID(id); return n and ns.ShortFarmName(n) or "" end
    local function avg(val, secs) return (secs or 0) >= 60 and (money(math.floor(val * 3600 / secs)) .. "/h") or "-" end
    local L = {
        GOLD .. "This week|r",
        "  Best session: " .. WHITE .. money(weekly and e.wb or 0) .. "/h|r " .. GRAY .. (weekly and fname(e.wbf) or "") .. "|r",
        "  Farmed: " .. WHITE .. money(weekly and e.wt or 0) .. "|r  in " .. ns.FormatDuration(math.floor(weekly and e.ws or 0)),
        "  Average: " .. WHITE .. avg(weekly and e.wt or 0, weekly and e.ws or 0) .. "|r " .. GRAY .. "(all sessions)|r",
        " ",
        GOLD .. "All time|r",
        "  Best session: " .. WHITE .. money(e.ab or 0) .. "/h|r " .. GRAY .. fname(e.abf) .. "|r",
        "  Farmed: " .. WHITE .. money(e.at or 0) .. "|r  in " .. ns.FormatDuration(math.floor(e.as or 0)),
        "  Average: " .. WHITE .. avg(e.at or 0, e.as or 0) .. "|r " .. GRAY .. "(all sessions)|r",
    }
    local farms = {}
    for id, g in pairs(e.farms or {}) do farms[#farms + 1] = { id, g } end
    table.sort(farms, function(a, b) return a[2] > b[2] end)
    if #farms > 0 then
        L[#L + 1] = " "; L[#L + 1] = GOLD .. "Best farms|r"
        for i, x in ipairs(farms) do if i > 6 then break end L[#L + 1] = "  " .. fname(x[1]) .. "  " .. WHITE .. money(x[2]) .. "/h|r" end
    end
    k.text:SetText(table.concat(L, "\n"))
end

-- ------------------------------------------------------------------ window
local function setTab(name)
    ns.db.ui.tab = name
    for k, v in pairs(views) do v:SetShown(k == name) end
    for k, b in pairs(tabs) do if k == name then b:LockHighlight() else b:UnlockHighlight() end end
    UI.Refresh()
end

local function build()
    frame = CreateFrame("Frame", "ShmoneyFrame", UIParent, "BasicFrameTemplateWithInset")
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetPoint("CENTER")
    frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetFrameStrata("HIGH")
    tinsert(UISpecialFrames, "ShmoneyFrame")
    local title = type(frame.TitleText) == "table" and frame.TitleText or Label(frame, "", "GameFontNormal")
    if type(frame.TitleText) ~= "table" then title:SetPoint("TOP", 0, -5) end
    title:SetText("ShmoneyWoWAddon")

    -- shrink to the tracker (like Yield's minimize)
    local mini = Button(frame, "_", 22, function() UI.Minimize() end, 18)
    mini:SetPoint("TOPRIGHT", -26, -2)

    -- top tabs
    local tx = 14
    for _, t in ipairs({ { "farms", "Farms" }, { "crafting", "Crafting" }, { "history", "History" } }) do
        local b = Button(frame, t[2], 66, function() setTab(t[1]) end, 24)
        b:SetPoint("TOPLEFT", tx, -28); tabs[t[1]] = b; tx = tx + b:GetWidth() + 2
    end
    -- the leaderboard sits on its own at the right end of the tab row
    local lb = Button(frame, "Leaderboard", 104, function() setTab("guild") end, 24)
    lb:SetPoint("TOPRIGHT", -16, -28); tabs.guild = lb
    local filterX = tx + 10

    -- FARMS view
    local fv = CreateFrame("Frame", nil, frame); fv:SetAllPoints(); views.farms = fv
    local x = filterX
    for _, t in ipairs(TYPES) do
        local b = Button(fv, t[2], 64, function() ns.db.settings.filterType = t[1]; FauxScrollFrame_SetOffset(farmList.scroll, 0); UI.Refresh() end, 22)
        b:SetPoint("TOPLEFT", x, -29); typeButtons[t[1]] = b; x = x + b:GetWidth() + 2
    end
    search = CreateFrame("EditBox", nil, fv, "InputBoxTemplate")
    search:SetSize(160, 20); search:SetPoint("TOPLEFT", 22, -60); search:SetAutoFocus(false)
    search:SetScript("OnTextChanged", function() if farmList then FauxScrollFrame_SetOffset(farmList.scroll, 0); UI.Refresh() end end)
    search:SetScript("OnEscapePressed", search.ClearFocus)
    local sl = Label(fv, "search zone, mob, item", "GameFontDisableSmall"); sl:SetPoint("LEFT", search, "RIGHT", 6, 0)
    local fits = Check(fv, "Fits me", function() return ns.db.settings.fitsMe end, function(v) ns.db.settings.fitsMe = v end)
    fits:SetPoint("TOPLEFT", 340, -58)
    sortBtn = Button(fv, "", 130, function()
        local s = ns.db.settings
        for i, v in ipairs(SORTS) do if v[1] == s.sortKey then s.sortKey = SORTS[(i % #SORTS) + 1][1]; break end end
        UI.Refresh()
    end)
    sortBtn:SetPoint("TOPLEFT", 432, -58)
    farmList = List(fv, "ShmoneyFarmScroll", { { "", 16 }, { "Type", 36 }, { "Farm", 196 }, { "Zone", 136 }, { "Lvl", 42, "CENTER" }, { "g/h", 62, "RIGHT" }, { "You", 58, "RIGHT" } },
        function(f) selected = f; UI.Refresh() end)
    farmList.onFavorite = function(f) toggleFav(f.id) end
    card = buildCard(fv)

    -- CRAFTING view
    local cv = CreateFrame("Frame", nil, frame); cv:SetAllPoints(); views.crafting = cv
    x = filterX
    local profs = { { "all", "All" } }
    for _, p in ipairs(ns.Crafts.PROFESSIONS) do profs[#profs + 1] = { p, ns.Crafts.SHORT[p] } end
    for _, p in ipairs(profs) do
        local b = Button(cv, p[2], 46, function() ns.db.settings.craftProf = p[1]; FauxScrollFrame_SetOffset(craftList.scroll, 0); UI.Refresh() end, 22)
        b:SetPoint("TOPLEFT", x, -29); profButtons[p[1]] = b; x = x + b:GetWidth() + 2
    end
    craftSearch = CreateFrame("EditBox", nil, cv, "InputBoxTemplate")
    craftSearch:SetSize(130, 20); craftSearch:SetPoint("TOPLEFT", 22, -60); craftSearch:SetAutoFocus(false)
    craftSearch:SetScript("OnTextChanged", function() if craftList then FauxScrollFrame_SetOffset(craftList.scroll, 0); UI.Refresh() end end)
    craftSearch:SetScript("OnEscapePressed", craftSearch.ClearFocus)
    local vend = Check(cv, "Vendor flips", function() return ns.db.settings.craftVendorOnly end, function(v) ns.db.settings.craftVendorOnly = v end)
    vend:SetPoint("TOPLEFT", 160, -58)
    local can = Check(cv, "I can make", function() return ns.db.settings.craftCanMake end, function(v) ns.db.settings.craftCanMake = v end)
    can:SetPoint("TOPLEFT", 262, -58)
    capBtn = Button(cv, "", 100, function()
        local s = ns.db.settings
        for i, v in ipairs(COST_CAPS) do if v[1] == (s.craftCostCap or 50000) then s.craftCostCap = COST_CAPS[(i % #COST_CAPS) + 1][1]; break end end
        UI.Refresh()
    end)
    capBtn:SetPoint("TOPLEFT", 360, -58)
    craftSortBtn = Button(cv, "", 110, function()
        local s = ns.db.settings
        for i, v in ipairs(CRAFT_SORTS) do if v[1] == (s.craftSort or "profit") then s.craftSort = CRAFT_SORTS[(i % #CRAFT_SORTS) + 1][1]; break end end
        UI.Refresh()
    end)
    craftSortBtn:SetPoint("TOPLEFT", 464, -58)
    craftList = List(cv, "ShmoneyCraftScroll", { { "", 16 }, { "Prof", 36 }, { "Craft", 184 }, { "Skill", 34, "CENTER" }, { "Cost", 56, "RIGHT" },
        { "AH", 56, "RIGHT" }, { "Vendor", 52, "RIGHT" }, { "Profit", 64, "RIGHT" }, { "/day", 48, "RIGHT" } },
        function(c) selectedCraft = c; UI.Refresh() end)
    craftList.onFavorite = function(c) toggleFav("craft:" .. c.s) end
    craftCard = buildCraftCard(cv)

    -- HISTORY view
    local hv = CreateFrame("Frame", nil, frame); hv:SetAllPoints(); views.history = hv
    histSearch = CreateFrame("EditBox", nil, hv, "InputBoxTemplate")
    histSearch:SetSize(160, 20); histSearch:SetPoint("TOPLEFT", 22, -60); histSearch:SetAutoFocus(false)
    histSearch:SetScript("OnTextChanged", function() if histList then FauxScrollFrame_SetOffset(histList.scroll, 0); UI.Refresh() end end)
    histSearch:SetScript("OnEscapePressed", histSearch.ClearFocus)
    local hl = Label(hv, "search farm", "GameFontDisableSmall"); hl:SetPoint("LEFT", histSearch, "RIGHT", 6, 0)
    histList = List(hv, "ShmoneyHistoryScroll", { { "When", 74 }, { "Farm", 222 }, { "Time", 56, "RIGHT" }, { "Earned", 62, "RIGHT" },
        { "g/h", 62, "RIGHT" }, { "Rate", 70, "RIGHT" } },
        function(r) selectedSession = r; UI.Refresh() end)
    histCard = buildHistoryCard(hv)

    -- GUILD view
    local gv = CreateFrame("Frame", nil, frame); gv:SetAllPoints(); views.guild = gv
    periodBtn = Button(gv, "", 110, function()
        ns.db.ui.lbPeriod = (ns.db.ui.lbPeriod or "week") == "week" and "all" or "week"
        FauxScrollFrame_SetOffset(guildList.scroll, 0); UI.Refresh()
    end)
    periodBtn:SetPoint("TOPLEFT", 400, -58)
    lbSortBtn = Button(gv, "", 130, function()
        local cur = ns.db.ui.lbSort or "gph"
        for i, v in ipairs(ns.Guild.SORTS) do if v[1] == cur then ns.db.ui.lbSort = ns.Guild.SORTS[(i % #ns.Guild.SORTS) + 1][1]; break end end
        FauxScrollFrame_SetOffset(guildList.scroll, 0); UI.Refresh()
    end)
    lbSortBtn:SetPoint("LEFT", periodBtn, "RIGHT", 4, 0)
    guildSearch = CreateFrame("EditBox", nil, gv, "InputBoxTemplate")
    guildSearch:SetSize(160, 20); guildSearch:SetPoint("TOPLEFT", 22, -60); guildSearch:SetAutoFocus(false)
    guildSearch:SetScript("OnTextChanged", function() if guildList then FauxScrollFrame_SetOffset(guildList.scroll, 0); UI.Refresh() end end)
    guildSearch:SetScript("OnEscapePressed", guildSearch.ClearFocus)
    local gl = Label(gv, "player or farm", "GameFontDisableSmall"); gl:SetPoint("LEFT", guildSearch, "RIGHT", 6, 0)
    guildList = List(gv, "ShmoneyGuildScroll", { { "#", 24 }, { "Player", 122 }, { "Best g/h", 74, "RIGHT" }, { "Farmed", 74, "RIGHT" },
        { "Hours", 48, "RIGHT" }, { "Best farm", 152 }, { "Seen", 52, "RIGHT" } },
        function(r) selectedMember = r; UI.Refresh() end)
    guildCard = buildGuildCard(gv)

    -- bottom bar
    local exp = Button(frame, "Export sessions", 120, function() UI.ShowExport(false) end)
    exp:SetPoint("BOTTOMLEFT", 16, 12)
    local leg = Button(frame, "Legacy perks", 110, function() UI.ShowLegacy() end)
    leg:SetPoint("LEFT", exp, "RIGHT", 6, 0)
    local about = Button(frame, "About", 70, function() UI.ShowAbout() end)
    about:SetPoint("LEFT", leg, "RIGHT", 6, 0)
    statusText = Label(frame, "", "GameFontDisableSmall")
    statusText:SetPoint("BOTTOMRIGHT", -16, 18); statusText:SetJustifyH("RIGHT")

    frame:SetScript("OnShow", function() UI.Refresh() end)
    for k, v in pairs(views) do v:SetShown(k == (ns.db.ui.tab or "farms")) end
    frame:Hide() -- new frames start shown; Toggle decides
end

function UI.Refresh()
    if not frame or not frame:IsShown() then return end
    local s = ns.db.settings
    local tab = ns.db.ui.tab or "farms"
    for k, b in pairs(tabs) do if k == tab then b:LockHighlight() else b:UnlockHighlight() end end
    if tab == "history" then
        local rows = historyRows()
        histList.data = rows
        if selectedSession then
            local still = false
            for _, r in ipairs(ns.db.sessions) do if r == selectedSession then still = true end end
            if not still then selectedSession = nil end
        end
        if not selectedSession and rows[1] then selectedSession = rows[1].item end
        histList.current = selectedSession
        histList:Update(selectedSession)
        fillHistoryCard(selectedSession)
        local secs, value = 0, 0
        for _, r in ipairs(ns.db.sessions) do secs = secs + (r.active or 0); value = value + (r.value or 0) end
        statusText:SetText(string.format("%d sessions  -  %s tracked  -  %s earned  -  %s/h overall", #ns.db.sessions,
            ns.FormatDuration(secs), money(value), money(secs > 0 and value * 3600 / secs or 0)))
        return
    end
    if tab == "guild" then
        periodBtn:SetText((ns.db.ui.lbPeriod or "week") == "week" and "This week" or "All time")
        for _, v in ipairs(ns.Guild.SORTS) do if v[1] == (ns.db.ui.lbSort or "gph") then lbSortBtn:SetText("Sort: " .. v[2]) end end
        local rows = guildRows()
        guildList.data = rows
        local keep
        for _, r in ipairs(rows) do if selectedMember and r.item.name == selectedMember.name then keep = r.item end end
        selectedMember = keep or (rows[1] and rows[1].item)
        guildList.current = selectedMember
        guildList:Update(selectedMember)
        fillGuildCard(selectedMember)
        local n = #ns.Guild.Members() - 1
        statusText:SetText(string.format("%d guildmate%s sharing  -  week resets in %s  -  Best g/h = best single session of 15+ min",
            n, n == 1 and "" or "s", ns.FormatDuration(math.max(0, ns.Guild.WeekEnds() - time()))))
        return
    end
    if tab == "crafting" then
        for k, b in pairs(profButtons) do if k == (s.craftProf or "all") then b:LockHighlight() else b:UnlockHighlight() end end
        for _, v in ipairs(COST_CAPS) do if v[1] == (s.craftCostCap or 50000) then capBtn:SetText("Max cost: " .. v[2]) end end
        for _, v in ipairs(CRAFT_SORTS) do if v[1] == (s.craftSort or "profit") then craftSortBtn:SetText("Sort: " .. v[2]) end end
        local rows = craftRows()
        craftList.data = rows
        if not selectedCraft and rows[1] then selectedCraft = rows[1].item end
        craftList.current = selectedCraft
        craftList:Update(selectedCraft)
        fillCraftCard(selectedCraft)
        statusText:SetText(string.format("%d profitable recipes  -  %s  -  right-click to star", #rows, priceStatus()))
        return
    end
    for k, b in pairs(typeButtons) do if k == s.filterType then b:LockHighlight() else b:UnlockHighlight() end end
    for _, v in ipairs(SORTS) do if v[1] == s.sortKey then sortBtn:SetText("Sort: " .. v[2]) end end
    local rows = farmRows()
    farmList.data = rows
    if not selected and rows[1] then selected = rows[1].item end
    farmList.current = selected
    farmList:Update(selected)
    fillCard(selected)
    statusText:SetText(string.format("%d farms  -  %s  -  right-click to star", #rows, priceStatus()))
end

function UI.Toggle()
    if not frame then build() end
    if frame:IsShown() then frame:Hide() else if UI.HideWelcome then UI.HideWelcome() end; frame:Show(); setTab(ns.db.ui.tab or "farms") end
end

-- Shrink the window to the compact tracker (it shows "not tracking" until you start a farm).
function UI.Minimize()
    if frame then frame:Hide() end
    ns.db.ui.hudIdle = true
    ns.HUD.Show()
end

-- ------------------------------------------------------------------ legacy perks panel
local legacyFrame
local function legacyRefresh()
    local s = ns.db.settings
    for _, r in ipairs(legacyFrame.rows) do
        local rank = ns.Legacy.Rank(r.perk.key)
        r.value:SetText(rank .. " / " .. r.perk.max)
        r.desc:SetText(GRAY .. string.format(r.perk.text, math.max(rank, 1) * r.perk.per) .. "|r")
    end
    local ds = ns.Legacy.Rank("dedicatedStudy") > 0 and ("Dedicated Study at max professions: about " .. ns.ShortCoins(ns.Legacy.DedicatedStudyValue()) .. " per day (2-4 essences).") or ""
    legacyFrame.foot:SetText(GRAY .. ds .. "|r")
    if UI.OnPerksChanged then UI.OnPerksChanged() end
end
function UI.ShowLegacy()
    if UI.HideWelcome then UI.HideWelcome() end
    if not legacyFrame then
        local f = CreateFrame("Frame", "ShmoneyLegacy", UIParent, "BasicFrameTemplateWithInset")
        f:SetSize(470, 310); f:SetPoint("CENTER", 0, 40); f:SetFrameStrata("DIALOG")
        f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
        tinsert(UISpecialFrames, "ShmoneyLegacy")
        local t = type(f.TitleText) == "table" and f.TitleText or Label(f, "", "GameFontNormal")
        t:SetText("Shmoney - legacy perks")
        local hint = Label(f, "WoW Forever has no API for legacy perks, so set your ranks here. Predictions update live.", "GameFontHighlightSmall")
        hint:SetPoint("TOPLEFT", 14, -30); hint:SetWidth(440)
        f.rows = {}
        local entries = {}
        for _, p in ipairs(ns.Legacy.PERKS) do entries[#entries + 1] = { key = p.key, perk = p, name = p.name } end
        for i, e in ipairs(entries) do
            local y = -54 - (i - 1) * 36
            local name = Label(f, e.name, "GameFontNormal"); name:SetPoint("TOPLEFT", 16, y)
            local desc = Label(f, e.desc and (GRAY .. e.desc .. "|r") or "", "GameFontHighlightSmall")
            desc:SetPoint("TOPLEFT", 16, y - 15); desc:SetWidth(330); desc:SetWordWrap(false)
            local value = Label(f, "", "GameFontHighlight"); value:SetPoint("TOPRIGHT", -70, y - 6); value:SetJustifyH("RIGHT")
            local function change(d)
                local s = ns.db.settings
                ns.Legacy.SetRank(e.perk.key, ns.Legacy.Rank(e.perk.key) + d)
                legacyRefresh()
            end
            local minus = Button(f, "-", 24, function() change(-1) end); minus:SetPoint("TOPRIGHT", -42, y - 2)
            local plus = Button(f, "+", 24, function() change(1) end); plus:SetPoint("TOPRIGHT", -16, y - 2)
            f.rows[i] = { key = e.key, perk = e.perk, value = value, desc = desc }
        end
        f.foot = Label(f, "", "GameFontHighlightSmall"); f.foot:SetPoint("BOTTOMLEFT", 16, 12); f.foot:SetWidth(440)
        legacyFrame = f
    end
    legacyRefresh()
    legacyFrame:Show()
end

-- ------------------------------------------------------------------ first-run setup
-- One window: prices (status), your legacy perk ranks (set right here), auto-start. Closes itself when
-- another Shmoney window opens.
local welcomeFrame
local function welcomeRefresh()
    local f, s = welcomeFrame, ns.db.settings
    local tsm, atr = ns.Prices.HasTSM(), ns.Prices.HasAuctionator()
    f.prices:SetText((tsm or atr) and (GREEN .. "Using " .. ((tsm and atr) and "TSM + Auctionator" or tsm and "TSM" or "Auctionator") .. "|r for AH prices.")
        or (ORANGE .. "No TSM or Auctionator found|r - values use vendor prices until you install one."))
    for _, r in ipairs(f.perkRows) do
        local rank = ns.Legacy.Rank(r.perk.key)
        r.value:SetText((rank > 0 and GREEN or GRAY) .. rank .. " / " .. r.perk.max .. "|r")
        r.desc:SetText(GRAY .. string.format(r.perk.text, math.max(rank, 1) * r.perk.per):gsub(" %- not counted in farm values", "") .. "|r")
    end
    local auto = s.autoStart ~= false
    f.auto:SetText(auto and "Tracking starts on your first kill, loot or gather." or (GRAY .. "Off - press Start in the tracker.|r"))
    f.autoBtn:SetText(auto and "Turn off" or "Turn on")
end
function UI.OnPerksChanged() if welcomeFrame and welcomeFrame:IsShown() then welcomeRefresh() end end
function UI.HideWelcome() if welcomeFrame then welcomeFrame:Hide() end end

function UI.ShowWelcome()
    if not welcomeFrame then
        local W_, PERK_H = 470, 26
        local f = CreateFrame("Frame", "ShmoneyWelcome", UIParent, "BasicFrameTemplateWithInset")
        f:SetSize(W_, 382); f:SetPoint("CENTER", 0, 60); f:SetFrameStrata("DIALOG")
        f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
        tinsert(UISpecialFrames, "ShmoneyWelcome")
        local t = type(f.TitleText) == "table" and f.TitleText or Label(f, "", "GameFontNormal")
        t:SetText("Shmoney setup")

        local logo = f:CreateTexture(nil, "ARTWORK"); logo:SetSize(36, 36); logo:SetPoint("TOPLEFT", 16, -32)
        logo:SetTexture("Interface\\Icons\\INV_Misc_Coin_02"); logo:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        local head = Label(f, GOLD .. "Welcome to Shmoney|r", "GameFontNormalLarge"); head:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, -1)
        local tag = Label(f, "Pick a farm or just start playing - it tracks your real gold per hour.", "GameFontHighlightSmall")
        tag:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -4)

        local function section(y, title)
            local h = Label(f, GOLD .. title .. "|r", "GameFontNormal"); h:SetPoint("TOPLEFT", 18, y)
            local rule = f:CreateTexture(nil, "ARTWORK"); rule:SetHeight(1); rule:SetColorTexture(1, 0.82, 0, 0.3)
            rule:SetPoint("LEFT", h, "RIGHT", 8, 0); rule:SetPoint("RIGHT", f, "RIGHT", -18, 0)
        end

        -- prices
        section(-80, "Prices")
        f.prices = Label(f, "", "GameFontHighlightSmall"); f.prices:SetPoint("TOPLEFT", 18, -98); f.prices:SetWidth(W_ - 36); f.prices:SetWordWrap(false)

        -- legacy perks, set inline
        section(-122, "Legacy perks")
        local note = Label(f, GRAY .. "Forever has no API for these, so set your ranks once.|r", "GameFontHighlightSmall"); note:SetPoint("TOPLEFT", 18, -140)
        f.perkRows = {}
        for i, p in ipairs(ns.Legacy.PERKS) do
            local y = -158 - (i - 1) * PERK_H
            local r = Panel(f); r:SetSize(W_ - 32, PERK_H - 2); r:SetPoint("TOPLEFT", 16, y)
            local name = Label(r, p.name, "GameFontNormalSmall"); name:SetPoint("LEFT", 8, 0); name:SetWidth(118)
            local desc = Label(r, "", "GameFontHighlightSmall"); desc:SetPoint("LEFT", 128, 0); desc:SetWidth(W_ - 32 - 128 - 118); desc:SetWordWrap(false)
            local plus = Button(r, "+", 22, function() ns.Legacy.SetRank(p.key, ns.Legacy.Rank(p.key) + 1); welcomeRefresh() end, 20)
            plus:SetPoint("RIGHT", -4, 0)
            local minus = Button(r, "-", 22, function() ns.Legacy.SetRank(p.key, ns.Legacy.Rank(p.key) - 1); welcomeRefresh() end, 20)
            minus:SetPoint("RIGHT", plus, "LEFT", -2, 0)
            local value = Label(r, "", "GameFontHighlight"); value:SetPoint("RIGHT", minus, "LEFT", -8, 0); value:SetJustifyH("RIGHT")
            f.perkRows[i] = { perk = p, value = value, desc = desc }
        end

        -- tracking
        local ty = -158 - #ns.Legacy.PERKS * PERK_H - 12
        section(ty, "Tracking")
        f.auto = Label(f, "", "GameFontHighlightSmall"); f.auto:SetPoint("TOPLEFT", 18, ty - 20); f.auto:SetWidth(W_ - 140); f.auto:SetWordWrap(false)
        f.autoBtn = Button(f, "Turn off", 90, function() local s = ns.db.settings; s.autoStart = not (s.autoStart ~= false); welcomeRefresh() end, 20)
        f.autoBtn:SetPoint("TOPRIGHT", -18, ty - 16)

        local done = Button(f, "Show me farms", 130, function()
            ns.db.setupDone = true; f:Hide()
            if not (frame and frame:IsShown()) then UI.Toggle() end
        end)
        done:SetPoint("BOTTOMRIGHT", -16, 12)
        local close = Button(f, "Close", 80, function() ns.db.setupDone = true; f:Hide() end)
        close:SetPoint("RIGHT", done, "LEFT", -6, 0)
        local foot = Label(f, GRAY .. "/shmoney setup opens this again|r", "GameFontHighlightSmall"); foot:SetPoint("BOTTOMLEFT", 18, 18)
        f:SetScript("OnShow", welcomeRefresh)
        f:SetScript("OnHide", function() ns.db.setupDone = true end)
        welcomeFrame = f
    end
    -- one Shmoney window at a time
    if frame and frame:IsShown() then frame:Hide() end
    welcomeRefresh()
    welcomeFrame:Show()
end

-- ------------------------------------------------------------------ export window
local exportFrame
-- ------------------------------------------------------------------ about
local aboutFrame
function UI.ShowAbout()
    if not aboutFrame then
        local f = CreateFrame("Frame", "ShmoneyAbout", UIParent, "BasicFrameTemplateWithInset")
        f:SetSize(400, 400); f:SetPoint("CENTER", 0, 40); f:SetFrameStrata("DIALOG")
        f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
        tinsert(UISpecialFrames, "ShmoneyAbout")
        local t = type(f.TitleText) == "table" and f.TitleText or Label(f, "", "GameFontNormal")
        t:SetText("About Shmoney")
        local head = Label(f, GOLD .. "Shmoney " .. ns.VERSION .. "|r", "GameFontNormalLarge"); head:SetPoint("TOPLEFT", 18, -34)
        local body = Label(f, table.concat({
            "Find a farm, play, and see what you really make per hour.",
            " ",
            GOLD .. "Where the numbers come from|r",
            "Spawns, respawn timers and drop rates are from the classic world",
            "database, priced with your own TSM or Auctionator data. The tracker",
            "only counts what you actually loot.",
            " ",
            GOLD .. "Help make it better|r",
            "Export your sessions and post the codes. Real runs beat the model.",
            "Shmoney also counts what each mob drops, so new zones can get",
            "farms. That stays on your PC unless you export it. No names.",
            "The Leaderboard shares your gold numbers with your guild only",
            "(hidden addon channel). Turn it off with the Sharing button.",
            " ",
            GOLD .. "Credits|r",
            "World data: vMaNGOS (GPL-2.0). Zone maps: wago.tools.",
            "Prices: TradeSkillMaster, Auctionator.",
            "Shmoney is free software under the GPL-2.0.",
        }, "\n"), "GameFontHighlightSmall")
        body:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -8); body:SetWidth(364); body:SetSpacing(2)
        -- copy boxes: click, Ctrl+C (typing can't change them)
        local function copyBox(label, url, y)
            local l = Label(f, label, "GameFontNormalSmall"); l:SetPoint("BOTTOMLEFT", 18, y + 4)
            local link = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
            link:SetSize(270, 20); link:SetPoint("BOTTOMLEFT", 78, y); link:SetAutoFocus(false)
            link:SetScript("OnShow", function(self) self:SetText(url or ""); self:SetCursorPosition(0) end)
            link:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
            link:SetScript("OnTextChanged", function(self, user) if user then self:SetText(url or ""); self:HighlightText() end end)
            link:SetScript("OnEscapePressed", link.ClearFocus)
            local hint = Label(f, "Ctrl+C", "GameFontDisableSmall"); hint:SetPoint("LEFT", link, "RIGHT", 6, 0)
        end
        copyBox("Updates", ns.CURSEFORGE, 68)
        copyBox("Discord", ns.DISCORD, 42)
        copyBox("GitHub", ns.URL, 16)
        aboutFrame = f
    end
    aboutFrame:Show()
end

function UI.ShowExport(all)
    local codes = ns.Export.Collect(all)
    if not exportFrame then
        exportFrame = CreateFrame("Frame", "ShmoneyExport", UIParent, "BasicFrameTemplateWithInset")
        exportFrame:SetSize(520, 300); exportFrame:SetPoint("CENTER"); exportFrame:SetFrameStrata("DIALOG")
        exportFrame:SetMovable(true); exportFrame:EnableMouse(true); exportFrame:RegisterForDrag("LeftButton")
        exportFrame:SetScript("OnDragStart", exportFrame.StartMoving); exportFrame:SetScript("OnDragStop", exportFrame.StopMovingOrSizing)
        tinsert(UISpecialFrames, "ShmoneyExport")
        local t = type(exportFrame.TitleText) == "table" and exportFrame.TitleText or Label(exportFrame, "", "GameFontNormal")
        t:SetText("Shmoney - session codes")
        local hint = Label(exportFrame, "Ctrl+A, Ctrl+C, then paste in #export-codes on " .. ns.DISCORD:gsub("^https://", "") .. " (a file is fine too).", "GameFontHighlightSmall")
        hint:SetPoint("TOPLEFT", 14, -30)
        local sf = CreateFrame("ScrollFrame", nil, exportFrame, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 14, -50); sf:SetPoint("BOTTOMRIGHT", -32, 14)
        local eb = CreateFrame("EditBox", nil, sf)
        eb:SetMultiLine(true); eb:SetFontObject(ChatFontNormal); eb:SetWidth(460); eb:SetAutoFocus(false)
        eb:SetScript("OnEscapePressed", function() exportFrame:Hide() end)
        sf:SetScrollChild(eb)
        exportFrame.eb = eb
    end
    local drops = ns.Drops.Code()
    if drops then codes[#codes + 1] = drops end
    local text = #codes > 0 and table.concat(codes, "\n") or "Nothing to export yet. (/shmoney export all re-exports every session.)"
    exportFrame.eb:SetText(text)
    exportFrame:Show()
    exportFrame.eb:SetFocus(); exportFrame.eb:HighlightText()
end
