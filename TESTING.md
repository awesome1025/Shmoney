# Shmoney 1.0 test checklist

## Automated (no game needed)
```
node tests/compile.js         # syntax + Lua 5.1 compatibility for every addon file
node tests/run.js             # 65 acceptance tests
node tests/run.js smoke.lua   # UI build + click-through against stub frames
node tests/roundtrip.js       # export code written in Lua decodes in the Node ingest tool
node tests/run.js globals.lua # the addon writes no stray globals (taint)
```

## In game (first run)
1. [ ] Run `install.ps1`, `/reload`, then `/shmoney`. The browser opens, can be dragged, and Esc closes it.
2. [ ] Click each type filter (Mobs, Herbs, Ore, Fishing, Dungeons). **Fits me** hides farms above your level and gathering routes you lack the skill for. Search "gizzard" to find the Blasted Lands farms.
3. [ ] Click a farm. Item prices in the details show their source (TSM, Auctionator or vendor). `/shmoney status` shows TSM and Auctionator as loaded.
4. [ ] **Target macro** on a mob farm puts `SHM Target` on your cursor. Pressing it near the mobs targets one, and pressing it on a corpse picks a new live one.
5. [ ] **Waypoint** sets a TomTom arrow, or a map pin without TomTom.
6. [ ] **Start farm**: the tracker appears. Kill 3 mobs. The kill count should be 3. Kills come from your dead target and from corpses you loot (WoW Forever forbids addons from reading the combat log). An AoE pack counts as you loot it. A mob someone else tagged doesn't count.
7. [ ] Loot: coin and item values go up. Buying something from a vendor does **not** add loot.
8. [ ] Skin a corpse (if you have Skinning). The leather counts as loot, and the skin is recorded in the code's `by.skin`.
9. [ ] Pause: the timer stops, and loot while paused isn't counted. Going AFK stops the timer.
10. [ ] `/reload` mid-session: the session comes back paused. Resume, then Stop. Chat prints the summary with g/h.
11. [ ] **Export sessions** shows a `SHM1:` code. A second export says there's nothing new; `/shmoney export all` shows everything again.
12. [ ] Herb or ore route: each gather counts as a node. Fishing: each catch counts.
13. [ ] Dungeon farm: entering the instance counts a run, and resetting and re-entering counts another.

## Report back if
- Kill counts are off (for example, group kills or a pet's kills not counted).
- Some loot isn't counted (for example, rolls won in a group, or "Your share of the loot").
- The target macro errors, or targets a corpse.
