# Shmoney

A farm finder and gold-per-hour tracker for **WoW Forever**.

- **Find a farm.** Browse mob grinds, herb and ore routes, fishing spots and solo dungeon runs, ranked by what they should earn you per hour at today's prices.
- **Track what you actually earn.** Just start playing. The tracker starts by itself on your first kill, loot or gather, and shows your gold per hour live, with every corpse, catch and box listed with its value.
- **See what's worth crafting**, and look back at every session you've run.

Shmoney only shows information. It never moves, targets, loots, buys or sells for you.

Questions, bugs and farm reports: [Shmoney Discord](https://discord.gg/gGTABbGSVj)

## Install

**Easiest:** install it from [CurseForge](https://www.curseforge.com/wow/addons/shmoney-gold-farm-finder-tracker) (or search "Shmoney" in the CurseForge app or WowUp).

By hand:

1. Download `Shmoney-<version>.zip` from the [Releases](../../releases) page (or the zip you were sent).
2. Unzip it into `World of Warcraft\_forever_\Interface\AddOns\`, so you end up with `...\AddOns\Shmoney\Shmoney.toc`.
3. Restart the game (not just `/reload`), then type `/shmoney` or `/shm`.

The setup window opens the first time. Set your **legacy perk ranks** there, because Forever has no way for addons to read them. Bountiful Harvest and Luremaster change what gathering and fishing are worth.

**Recommended:** [TSM](https://tradeskillmaster.com) with the TSM desktop app, or **Auctionator**. Without one of them, items are valued at vendor price. **TomTom** is optional and is used for waypoints.

## Using it

| You want to | Do this |
|---|---|
| Find a farm | `/shmoney` → **Farms** tab. Filter by Mobs / Herbs / Ore / Fishing / Dungeons, tick **Fits me** for your level and skills, and click a farm to see where the money comes from |
| Track a session | Just play: the clock starts on your first kill, loot or gather. Or pick a farm and press **Start** |
| Resize the tracker | The arrow switches tiny → detailed → the main window. The **-** shrinks it again |
| Take a break | Go AFK and the clock stops until you're back. **Pause** works too |
| Come back another day | Logged off for more than 30 minutes? Your last session is saved to History and a new one starts at your first kill. A `/reload` carries on the same session |
| Run Zul'Farrak | Walk in and the run guide for your class opens: one step at a time, moving on when each boss dies (**Next** / **Back** or a keybind for the rest), your run time against your best, and your instance entries this hour (Forever allows 5). Outside, the arrow points to the entrance. `/shmoney guide` picks another class's route, **X** closes it |
| See past sessions | **History** tab: every session with time, earnings and gold per hour, plus your best and average on each farm |
| Check crafts | **Crafting** tab: profit per craft at current prices |
| Share results | `/shmoney export`, then paste the code in #export-codes on the [Shmoney Discord](https://discord.gg/gGTABbGSVj). Codes contain no character, realm or account names. The last code is Shmoney's drop counts (see below) |

**Other commands:** `/shmoney setup`, `pause`, `stop`, `hud`, `minimap`, `autostart on|off`, `price auto|tsm|auctionator|vendor`, `patience quick|normal|patient`, `legacy <perk> <rank>`, `remove [item]`, `guide [name] | next | back | off`, `status`. Type `/shmoney help` for the full list.

### How values work

- **Prices** come from TSM's region sale average, then Auctionator, then the vendor price. Each AH price is after the 5% cut and never below the vendor price.
- **Slow sellers are discounted.** An item that sells about once a week is worth less than its listed price, because you'll undercut or wait to move it. `/shmoney patience` sets how hard the discount is.
- **Gear and soulbound items** count at vendor price, because random-suffix gear has no reliable AH price.
- **Containers** (trunks, clams, lockboxes) are counted as what's inside them once you open them, if you looted them during the session. Weekly caches and quest rewards don't count.
- **The tracker warns you** when your bags are almost full.

### How the farm list is predicted

The predictions are a model, not measurements.

- **Spawns, respawn timers and drop rates** come from the classic world database (vMaNGOS). Forever has changed some of these.
- **Kill speed** is a deliberately cautious guess for a level 60.
- **Solo dungeon values** assume a full clear, and not every class can solo elites.
- **Forever's new zones** (Riverglades, Zephras Isle, Mount Hyjal) aren't in the classic data yet. You can still track sessions there.

The more sessions people share, the more accurate it gets.

## Credits and licence

- **[vMaNGOS](https://github.com/vmangos/core)** (GPL-2.0): the classic world database that the farm data is generated from.
- **[wago.tools](https://wago.tools)**: WoW Forever client map tables used to place farms in the right zone.
- Prices come from your own TSM and Auctionator installs.

Shmoney is free software under the **GNU General Public License v2.0**. See [LICENSE](LICENSE).

Shmoney is not endorsed by or affiliated with Blizzard Entertainment. World of Warcraft is a trademark of Blizzard Entertainment.

---

## Development

Requirements: Node.js. Run `npm install` in `tests/` once.

```
node tests/compile.js            # syntax and Lua 5.1 checks
node tests/run.js                # acceptance tests
node tests/run.js smoke.lua      # builds the UI against stub frames and clicks through it
node tests/roundtrip.js          # an export code decodes in the Node ingest tool
```

**Install locally:** run `powershell -ExecutionPolicy Bypass -File install.ps1 -WowPath "<WoW folder>"`.

**Build a release zip:** run `powershell -ExecutionPolicy Bypass -File build_zip.ps1`. It writes `dist\Shmoney-<version>.zip`, taking the version from `Shmoney.toc`.

### Rebuilding the farm list

```
node tools/fetch_vmangos.js      # once: classic world DB -> data/vmangos/mangos.sqlite (~140 MB)
node tools/fetch_maps.js         # once: Forever map tables from wago.tools -> data/wago/
node tools/gen_farms.js          # writes Shmoney/Data_Farms.lua
```

- **Your local prices.** The generator reads your Auctionator and TSM SavedVariables if they exist. Set `WOW_PATH` (default `E:/World of Warcraft/_forever_`) and `WOW_ACCOUNT` if they're somewhere else.
- **Hand corrections** live in `data/overrides.json`.
- **Zone placement** uses `data/zonegrid.json`, which is built in game with `/shmoney calibrate` and imported with `node tools/import_zonegrid.js`.

### Feeding shared sessions back in

1. Paste the codes into a text file. A whole Discord thread export works.
2. Run `node tools/ingest_sessions.js codes.txt`. Measured rates go to `data/measured.json`.
3. Run `node tools/gen_farms.js` again. Farms with real data show a **Community** line.

### Drop data

Shmoney counts what every mob you kill or loot drops: corpses looted, items, coin, skinning, and a rough map spot. Herb, ore and fishing nodes are counted the same way. It runs in the background whether or not you're tracking a session, and it stays on your PC. It only leaves if you export it. The code (`SHD1:`) holds mob and item ids, counts and map cells, plus a random install id so a repeat send replaces the earlier one.

To use it, run `node tools/ingest_drops.js codes.txt`. Merged drop rates go to `data/drops_community.json`. This is how farms in new zones get built from real play.

### Note for addon authors

WoW Forever forbids addons from registering `COMBAT_LOG_EVENT_UNFILTERED`; doing so triggers a "blocked" popup at login. Shmoney counts kills from dead targets and looted corpses instead.
