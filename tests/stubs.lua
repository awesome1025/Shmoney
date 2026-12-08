-- Minimal WoW API stubs shared by the Shmoney tests (fengari runs Lua 5.3; WoW runs 5.1).
local W = { printed = {}, now = 1800000000, gametime = 1000, frames = {}, macros = {}, afk = false, inInstance = false,
    combat = false, playerGUID = "Player-1-0001", petGUID = "Pet-0-1-2" }
_G.W = W

-- generic frame: any unknown method is a no-op returning nil
local function newObj(kind)
    local o = { scripts = {}, events = {}, shown = true, text = "", kind = kind }
    local methods = {
        RegisterEvent = function(self, e) self.events[e] = true end,
        UnregisterEvent = function(self, e) self.events[e] = nil end,
        SetScript = function(self, k, fn) self.scripts[k] = fn end,
        GetScript = function(self, k) return self.scripts[k] end,
        Show = function(self) self.shown = true; if self.scripts.OnShow then self.scripts.OnShow(self) end end,
        Hide = function(self) self.shown = false end,
        IsShown = function(self) return self.shown end,
        SetShown = function(self, v) self.shown = v and true or false end,
        SetText = function(self, t) self.text = t end,
        GetText = function(self) return self.text end,
        GetStringHeight = function() return 12 end,
        SetHeight = function(self, h) self.height = h end,
        GetHeight = function(self) return rawget(self, "height") or 0 end,
        GetStringWidth = function() return 40 end,
        SetWidth = function(self, w) self.width = w end,
        GetWidth = function(self) return rawget(self, "width") or 0 end,
        GetPoint = function() return "CENTER", nil, "CENTER", 0, 0 end,
        GetChecked = function(self) return self.checked end,
        SetChecked = function(self, v) self.checked = v end,
        CreateFontString = function() return newObj("FontString") end,
        CreateTexture = function() return newObj("Texture") end,
        IsEnabled = function(self) return self.enabled ~= false end,
        SetEnabled = function(self, v) self.enabled = v and true or false end,
        Click = function(self) if self.scripts.OnClick then self.scripts.OnClick(self, "LeftButton") end end,
    }
    return setmetatable(o, { __index = function(_, k) return methods[k] or function() return nil end end })
end
function CreateFrame(kind, name)
    local f = newObj(kind)
    W.frames[#W.frames + 1] = f
    if name then _G[name] = f end
    return f
end
UIParent = newObj("Frame")
Minimap = newObj("Frame")
Minimap.GetWidth = function() return 140 end
Minimap.GetCenter = function() return 1000, 700 end
Minimap.GetEffectiveScale = function() return 1 end
GetCursorPosition = function() return 1000, 800 end
UISpecialFrames = {}
tinsert = table.insert
GameTooltip = newObj("GameTooltip")
ChatFontNormal = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) W.printed[#W.printed + 1] = m end }
SlashCmdList = {}
FauxScrollFrame_GetOffset = function() return 0 end
FauxScrollFrame_Update = function() end
FauxScrollFrame_SetOffset = function() end
FauxScrollFrame_OnVerticalScroll = function(_, _, _, fn) fn() end

time = function() return W.now end
date = date or function() return "12-01 12:00" end
GetTime = function() return W.gametime end
UnitLevel = function() return 60 end
UnitClass = function() return "Mage", "MAGE" end
-- W.target = { guid, name, dead, tapDenied, player, friend }; W.lootSources = { guid per loot slot }
UnitGUID = function(u) if u == "player" then return W.playerGUID elseif u == "pet" then return W.petGUID elseif u == "target" and W.target then return W.target.guid end end
UnitExists = function(u) return u == "player" or (u == "target" and W.target ~= nil) end
UnitIsDead = function(u) return u == "target" and W.target and W.target.dead or false end
UnitIsTapDenied = function(u) return u == "target" and W.target and W.target.tapDenied or false end
UnitIsPlayer = function(u) return u == "player" or (u == "target" and W.target and W.target.player) or false end
UnitIsFriend = function(_, u) return u == "target" and W.target and W.target.friend or false end
local baseUnitName = UnitName
UnitName = function(u) if u == "target" and W.target then return W.target.name end return baseUnitName and baseUnitName(u) or "Tester" end
GetItemCount = function(id) return (W.bags or {})[id] or 0 end
C_Container = { GetContainerNumFreeSlots = function(bag) local b = (W.bagFree or {})[bag]; if b then return b[1], b[2] end return 0, 0 end }
GetNumLootItems = function() return #(W.lootSources or {}) end
-- W.lootSources[slot] = guid, or { guid, qty, guid2, qty2 }; W.lootSlots[slot] = { link = ..., coin = "2 Silver" }
GetLootSourceInfo = function(slot) local s = (W.lootSources or {})[slot]; if type(s) == "table" then return table.unpack(s) end return s, 1 end
GetLootSlotLink = function(slot) local s = (W.lootSlots or {})[slot]; return s and s.link end
GetLootSlotType = function(slot) local s = (W.lootSlots or {})[slot]; return s and s.coin and 2 or 1 end
GetLootSlotInfo = function(slot) local s = (W.lootSlots or {})[slot]; return "icon", s and s.coin or "Item", 1 end
C_Map = C_Map or {}
C_Map.GetBestMapForUnit = function() return W.mapID end
C_Map.GetPlayerMapPosition = function() if W.pos then return { GetXY = function() return W.pos[1], W.pos[2] end } end end
UnitIsAFK = function() return W.afk end
-- guild: W.guild = "Guild Name" when in one; addon messages land in W.sent
IsInGuild = function() return W.guild ~= nil end
GetGuildInfo = function() return W.guild end
W.sent = {}
C_ChatInfo = { RegisterAddonMessagePrefix = function() return true end,
    SendAddonMessage = function(prefix, msg, chan) W.sent[#W.sent + 1] = { prefix = prefix, msg = msg, chan = chan } end }
UnitFactionGroup = function() return "Alliance" end
IsInInstance = function() return W.inInstance end
InCombatLockdown = function() return W.combat end
GetSubZoneText = function() return "Irontree Woods" end
GetZoneText = function() return "Felwood" end
GetRealZoneText = function() return W.realZone or "Felwood" end
GetNumTalentTabs = function() return 3 end
GetTalentTabInfo = function(i) return ({ "Arcane", "Fire", "Frost" })[i], "icon", ({ 11, 0, 40 })[i] end
GetMacroIndexByName = function(n) return W.macros[n] and W.macros[n].idx or 0 end
CreateMacro = function(name, icon, body, perChar) W.macros[name] = { idx = 121, body = body }; return 121 end
EditMacro = function(idx, name, icon, body) W.macros[name].body = body end
PickupMacro = function() W.pickedUp = true end
CursorHasItem = function() return false end
GetItemInfo = function() return nil end
-- Lua 5.3 has no `bit` library; WoW does.
bit = { band = function(a, b)
    local r, p = 0, 1
    while a > 0 and b > 0 do
        if a % 2 == 1 and b % 2 == 1 then r = r + p end
        a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2
    end
    return r
end }

-- Load addon files in .toc order into one namespace.
function W.LoadAddon(root, toc, skip)
    local ns = {}
    for line in toc:gmatch("[^\r\n]+") do
        local file = line:match("^([%w_]+%.lua)$")
        if file and not (skip and skip[file]) then
            local chunk, err = loadfile(root .. "/Shmoney/" .. file)
            assert(chunk, err)
            chunk("Shmoney", ns)
        end
    end
    for _, f in ipairs(W.frames) do
        if f.events.ADDON_LOADED then f.scripts.OnEvent(f, "ADDON_LOADED", "Shmoney") end
    end
    for _, f in ipairs(W.frames) do
        if f.events.PLAYER_LOGIN then f.scripts.OnEvent(f, "PLAYER_LOGIN") end
    end
    return ns
end

-- Fire an event at every registered frame.
function W.Fire(event, ...)
    for _, f in ipairs(W.frames) do
        if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
    end
end

-- Advance the one-second ticker n times.
function W.Tick(n)
    for _ = 1, n do
        W.now = W.now + 1; W.gametime = W.gametime + 1
        for _, f in ipairs(W.frames) do if f.scripts.OnUpdate then f.scripts.OnUpdate(f, 1) end end
    end
end

W.passed, W.failed = 0, 0
function W.check(name, cond, detail)
    if cond then W.passed = W.passed + 1; print("  PASS  " .. name)
    else W.failed = W.failed + 1; print("  FAIL  " .. name .. (detail ~= nil and ("   -> " .. tostring(detail)) or "")) end
end
function W.done()
    print(string.format("\n%d passed, %d failed", W.passed, W.failed))
    if W.failed > 0 then error("tests failed") end
end
return W
