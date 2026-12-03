// Download the WoW: Forever client's map tables (UiMap, UiMapAssignment, AreaTable) as CSV from
// wago.tools into data/wago/. wago.tools allows these CSV exports (robots.txt: /db2/*/csv).
// Usage: node tools/fetch_maps.js [build]   (default: the newest "wowf" build)
"use strict";
const fs = require("fs");
const path = require("path");
const UA = { "User-Agent": "shmoney-farmgen" };

(async () => {
  let build = process.argv[2];
  if (!build) {
    const builds = await (await fetch("https://wago.tools/api/builds", { headers: UA })).json();
    build = builds.wowf && builds.wowf[0] && builds.wowf[0].version;
    if (!build) throw new Error("no wowf (WoW: Forever) build listed on wago.tools");
  }
  const dir = path.join(__dirname, "..", "data", "wago");
  fs.mkdirSync(dir, { recursive: true });
  for (const t of ["UiMap", "UiMapAssignment", "AreaTable"]) {
    const res = await fetch(`https://wago.tools/db2/${t}/csv?build=${build}`, { headers: UA });
    if (!res.ok) throw new Error(t + ": HTTP " + res.status);
    const text = await res.text();
    fs.writeFileSync(path.join(dir, t + ".csv"), text);
    console.log(`${t}: ${text.split("\n").length - 1} rows (build ${build})`);
  }
  fs.writeFileSync(path.join(dir, "BUILD"), build + "\n");
})().catch(e => { console.error(e.message); process.exit(1); });
