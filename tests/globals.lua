-- Fails if any addon file writes a global other than the expected ones (globals leak taint in WoW).
local ROOT, TOC = ...
local W = dofile(ROOT .. "/tests/stubs.lua")
local ALLOWED = { SLASH_SHMONEY1 = true, SLASH_SHMONEY2 = true, ShmoneyDB = true, ShmoneyCharDB = true }
local leaks = {}
setmetatable(_G, { __newindex = function(t, k, v)
    if not ALLOWED[k] and not (type(k) == "string" and k:match("^Shmoney")) then leaks[#leaks + 1] = tostring(k) end
    rawset(t, k, v)
end })
local ns = W.LoadAddon(ROOT, TOC)
ns.UI.Toggle(); ns.Session.Start(ns.FARMS[1]); W.Tick(3); ns.Session.Stop(true)
ns.UI.ShowExport(true)
W.check("no stray globals written by the addon", #leaks == 0, table.concat(leaks, ", "))
W.done()
