// Downloads the vMaNGOS classic world database (SQLite build of the latest "db_latest" GitHub
// release) into data/vmangos/mangos.sqlite. It is the classic baseline for spawns, respawn timers,
// loot tables, skinning, coin and gathering nodes used by tools/gen_farms.js.
// Usage: node tools/fetch_vmangos.js
"use strict";
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");

const ROOT = path.resolve(__dirname, "..");
const DIR = path.join(ROOT, "data", "vmangos");
const TMP = path.join(DIR, "download");

async function main() {
  const rel = await (await fetch("https://api.github.com/repos/vmangos/core/releases/tags/db_latest",
    { headers: { "User-Agent": "shmoney-farmgen" } })).json();
  const asset = (rel.assets || []).find(a => /^db-sqlite-.*\.zip$/.test(a.name));
  if (!asset) throw new Error("no db-sqlite asset in the db_latest release");
  fs.mkdirSync(TMP, { recursive: true });
  const zip = path.join(TMP, asset.name);
  console.log(`downloading ${asset.name} (${(asset.size / 1e6).toFixed(1)} MB)...`);
  const res = await fetch(asset.browser_download_url, { headers: { "User-Agent": "shmoney-farmgen" } });
  fs.writeFileSync(zip, Buffer.from(await res.arrayBuffer()));
  // unzip with the system tool (tar on Windows 10+ handles .zip)
  execFileSync("tar", ["-xf", zip, "-C", TMP], { stdio: "inherit" });
  const found = [];
  (function walk(d) { for (const f of fs.readdirSync(d)) { const p = path.join(d, f); fs.statSync(p).isDirectory() ? walk(p) : f === "mangos.sqlite" && found.push(p); } })(TMP);
  if (!found.length) throw new Error("mangos.sqlite not found in the archive");
  fs.renameSync(found[0], path.join(DIR, "mangos.sqlite"));
  fs.rmSync(TMP, { recursive: true, force: true });
  console.log("saved data/vmangos/mangos.sqlite");
}
main().catch(e => { console.error(e.message); process.exit(1); });
