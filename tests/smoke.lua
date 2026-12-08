-- Shmoney UI smoke test: builds the farm browser, tracker and export window against stub frames
-- and drives them the way a player would. Catches nil errors in UI code paths.
-- Run: node tests/run.js smoke.lua
local ROOT, TOC = ...
local W = dofile(ROOT .. "/tests/stubs.lua")
local ns = W.LoadAddon(ROOT, TOC)
local check = W.check
ns.Prices.env.tsm = function() return 12345 end
ns.Prices.env.itemInfo = function() return 100, 7, "" end

local function findButton(text)
    for _, f in ipairs(W.frames) do if f.text == text and f.scripts.OnClick then return f end end
end

ns.UI.Toggle()
check("browser opens", ShmoneyFrame and ShmoneyFrame:IsShown())
for _, label in ipairs({ "Mobs", "Herbs", "Ore", "Fishing", "Dungeons", "All" }) do
    local b = findButton(label)
    local ok, err = pcall(function() b:Click() end)
    check("filter " .. label, b and ok, err)
end
local sortB
for _, f in ipairs(W.frames) do if type(f.text) == "string" and f.text:find("^Sort:") then sortB = f end end
for i = 1, 4 do local ok, err = pcall(function() sortB:Click() end); check("sort cycle " .. i, ok, err) end
local ok, err = pcall(function() SlashCmdList.SHMONEY("") ; SlashCmdList.SHMONEY("") end)
check("toggle twice", ok, err)

local start = findButton("Start farm")
ok, err = pcall(function() start:Click() end)
check("start the selected farm from the browser", ok and ns.Session.current ~= nil, err)
check("tracker shown", ShmoneyHUD and ShmoneyHUD:IsShown())
W.Tick(5)
check("tracker waits for the first kill or loot", ns.Session.current.waiting and ns.Session.current.active == 0)
W.Fire("CHAT_MSG_MONEY", "You loot 2 Silver")
W.Fire("CHAT_MSG_LOOT", "You receive loot: |cffffffff|Hitem:7080::::|h[Essence of Water]|h|rx3.")
W.Tick(120)
check("clock runs after the first loot", ns.Session.current.active == 120, ns.Session.current.active)
check("tracker defaults to detailed", ns.HUD.Mode() == "detailed")
local detailH = ShmoneyHUD:GetHeight()
local feed = ns.Session.Feed(ns.Session.current, 7)
check("loot feed: one line for the coin + essence loot", #feed == 1 and feed[1].coin == 200 and feed[1].items[7080] == 3, #feed)
ok, err = pcall(function() ShmoneyHUD.miniBtn:Click() end)
check("tracker: minus shrinks to one line", ok and ns.HUD.Mode() == "tiny" and ShmoneyHUD:GetHeight() < detailH, err or ShmoneyHUD:GetHeight())
ok, err = pcall(function() ShmoneyHUD.expandBtn:Click() end)
check("tracker: arrow goes tiny -> detailed", ok and ns.HUD.Mode() == "detailed" and ShmoneyHUD:GetHeight() == detailH, err)
ShmoneyFrame:Hide()
ok, err = pcall(function() ShmoneyHUD.expandBtn:Click() end)
check("tracker: arrow again opens the Shmoney window", ok and ShmoneyFrame:IsShown() and ns.HUD.Mode() == "detailed", err)
ok, err = pcall(function() SlashCmdList.SHMONEY("setup") end)
check("first-run setup window", ok and ShmoneyWelcome and ShmoneyWelcome:IsShown(), err)
ok, err = pcall(function() findButton("Close"):Click() end)
check("setup: Later closes it and doesn't nag again", ok and not ShmoneyWelcome:IsShown() and ns.db.setupDone == true, err)
SlashCmdList.SHMONEY("setup")
ok, err = pcall(function() for _, f in ipairs(W.frames) do if f.text == "+" and f.scripts.OnClick and f:GetParent() and f:GetParent():GetParent() == ShmoneyWelcome then f:Click(); break end end end)
check("setup: perks are set right in the setup window", ok, err)
ns.UI.Toggle()
check("setup: opening the Shmoney window closes setup", not ShmoneyWelcome:IsShown() and ShmoneyFrame:IsShown())
for k in pairs(ns.db.settings.legacy) do ns.db.settings.legacy[k] = 0 end
ok, err = pcall(function() SlashCmdList.SHMONEY("taintlog on"); SlashCmdList.SHMONEY("taintlog off") end)
check("taintlog command", ok, err)
ok, err = pcall(ns.HUD.Tooltip, ShmoneyHUD)
check("tracker tooltip", ok, err)
ok, err = pcall(function() findButton("Target macro"):Click() end)
check("macro button", ok, err)
ok, err = pcall(function() findButton("Waypoint"):Click() end)
check("waypoint button (no TomTom, no map API)", ok, err)
ok, err = pcall(function() findButton("Pause"):Click() end)
check("pause from tracker", ok and ns.Session.current.paused, err)
ok, err = pcall(function() findButton("Resume"):Click() end)
check("resume from tracker", ok and not ns.Session.current.paused, err)
W.Fire("CHAT_MSG_LOOT", "You receive loot: |cffffffff|Hitem:7080::::|h[Essence of Water]|h|rx2.")
W.Tick(10)
ok, err = pcall(function() findButton("Stop farm"):Click() end)
check("stop from browser saves the session", ok and #ns.db.sessions == 1, err)
local savedSession = ns.db.sessions[1]
if not ShmoneyFrame:IsShown() then ns.UI.Toggle() end
ok, err = pcall(function() findButton("History"):Click() end)
check("History tab lists the saved session", ok and ns.db.ui.tab == "history" and ShmoneyHistoryScroll ~= nil, err)
ok, err = pcall(function() findButton("Delete"):Click() end)
check("History: first Delete click only arms it", ok and #ns.db.sessions == 1 and findButton("Click again") ~= nil, err)
ok, err = pcall(function() findButton("Click again"):Click() end)
check("History: second click deletes", ok and #ns.db.sessions == 0, err)
ns.db.sessions[1] = savedSession -- put it back for the export/roundtrip checks
ok, err = pcall(function() findButton("Farms"):Click() end)
check("back to Farms tab", ok and ns.db.ui.tab == "farms", err)
ok, err = pcall(ns.UI.ShowExport, false)
check("export window", ok and ShmoneyExport and ShmoneyExport.eb.text:find("^SHM1:"), err)
-- detail sub-tabs and crafting tab
ok, err = pcall(function()
    ns.Session.Stop(true)
    if not ShmoneyFrame:IsShown() then ns.UI.Toggle() end
    findButton("Loot"):Click(); findButton("Route"):Click(); findButton("Overview"):Click()
end)
check("farm card sub-tabs", ok, err)
ok, err = pcall(function()
    findButton("Route"):Click(); findButton("Record route"):Click(); findButton("Stop recording"):Click(); findButton("Overview"):Click()
end)
check("route tab: record and stop buttons", ok, err)
ok, err = pcall(function()
    W.guild = "Smoke Guild"
    findButton("Leaderboard"):Click()
    findButton("This week"):Click(); findButton("All time"):Click()
    findButton("Sort: Best g/h"):Click(); findButton("Sort: Farmed"):Click(); findButton("Sort: Hours"):Click()
    findButton("Sharing: on"):Click(); findButton("Sharing: off"):Click(); findButton("Refresh"):Click()
    W.guild = nil; ns.UI.Refresh()
    findButton("Farms"):Click()
end)
check("leaderboard tab: week/all time, sort, sharing switch, not-in-guild", ok, err)
ok, err = pcall(function() findButton("Crafting"):Click(); findButton("Alch"):Click(); findButton("All"):Click() end)
check("crafting tab with profession filter", ok and ns.db.ui.tab == "crafting", err)
-- recipe sources and vendor spots come from the generated data
local salt
for _, c in ipairs(ns.CRAFTS) do if c.s == 19566 then salt = c end end
check("Salt Shaker listed with Forever's 71h cooldown", salt and salt.cd == 71 and ns.FormatCooldown(salt.cd) == "71h")
local flask
for _, c in ipairs(ns.CRAFTS) do if c.rec and ns.CRAFT_SOURCES[c.rec] and ns.CRAFT_SOURCES[c.rec].v then flask = c; break end end
local lines, spot = ns.Crafts.Source(flask)
check("a vendor recipe says who sells it and gives a waypoint", lines[1]:find("^Sold by") and spot and spot.map and spot.x, lines[1])
check("trainer recipes say so", ns.Crafts.Source({ p = "Tailoring", m = {} })[1] == "Any Tailoring trainer")
check("sales per day keep a decimal under 10", ns.FormatPerDay(0.14) == "0.1" and ns.FormatPerDay(0.5) == "0.5" and ns.FormatPerDay(57.4) == "57")
check("10 minute cooldowns read as minutes", ns.FormatCooldown(0.17) == "10 min")
-- favorites: right-click stars a row and it sorts to the top
ok, err = pcall(function() findButton("Farms"):Click() end)
-- the visible farm list rows, top to bottom (stub frames answer unknown fields with a function, so use rawget)
local function farmRowsShown()
    local out = {}
    for _, f in ipairs(W.frames) do
        local item, cells = rawget(f, "item"), rawget(f, "cells")
        if type(item) == "table" and item.zone and type(cells) == "table" and f.shown then out[#out + 1] = f end
    end
    return out
end
local rowsNow = farmRowsShown()
local second = rowsNow[2] and rawget(rowsNow[2], "item")
ok, err = pcall(function() rowsNow[2].scripts.OnClick(rowsNow[2], "RightButton") end)
check("right-click stars a farm", ok and second and ns.db.favorites and ns.db.favorites[second.id], err)
rowsNow = farmRowsShown()
check("starred farms sort to the top", rawget(rowsNow[1], "item") == second and rawget(rowsNow[1], "cells")[1].text:find("RaidTargetingIcon"),
    rawget(rowsNow[1], "item") and rawget(rowsNow[1], "item").id)
ns.db.favorites = nil
ok, err = pcall(function() findButton("About"):Click() end)
check("About window", ok and ShmoneyAbout and ShmoneyAbout:IsShown(), err)
ok, err = pcall(function() findButton("Farms"):Click() end)
check("back to farms", ok and ns.db.ui.tab == "farms", err)
ok, err = pcall(function() findButton("_"):Click() end)
check("minimize shows the idle tracker", ok and not ShmoneyFrame:IsShown() and ShmoneyHUD:IsShown(), err)
ok, err = pcall(function() findButton("Start"):Click() end)
check("idle tracker Start = quick session", ok and ns.Session.current and ns.Session.current.farm == "custom", err)
ns.Session.Stop(true)
-- legacy panel
ok, err = pcall(ns.UI.ShowLegacy)
check("legacy panel opens", ok and ShmoneyLegacy and ShmoneyLegacy:IsShown(), err)
ok, err = pcall(function() for _, f in ipairs(W.frames) do if f.text == "+" and f.scripts.OnClick then f:Click() end end end)
check("legacy +/- buttons", ok and ns.Legacy.Rank("luremaster") >= 1, err or ns.Legacy.Rank("luremaster"))
for k in pairs(ns.db.settings.legacy) do ns.db.settings.legacy[k] = 0 end
-- minimap button
local mm = ShmoneyMinimapButton
check("minimap button built", mm ~= nil and mm:IsShown())
ok, err = pcall(ns.Minimap.Tooltip, mm)
check("minimap tooltip (idle)", ok, err)
ns.Session.Start(ns.FARMS[1])
mm.scripts.OnClick(mm, "RightButton")
check("minimap right-click pauses", ns.Session.current.paused)
ok, err = pcall(ns.Minimap.Tooltip, mm)
check("minimap tooltip (paused session)", ok, err)
mm.scripts.OnClick(mm, "RightButton")
check("minimap right-click resumes", not ns.Session.current.paused)
ns.Session.Stop(true)
mm.scripts.OnDragStart(mm); mm.scripts.OnUpdate(mm, 0.1); mm.scripts.OnDragStop(mm)
check("minimap drag saves angle", math.abs((ns.db.ui.minimapAngle or 0) - 90) < 0.01, ns.db.ui.minimapAngle)
SlashCmdList.SHMONEY("minimap")
check("/shmoney minimap hides it", not mm:IsShown())
SlashCmdList.SHMONEY("minimap")
check("/shmoney minimap shows it", mm:IsShown())
print("CODE:" .. ns.db.sessions[1].code)
W.done()
