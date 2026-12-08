// Reads Shmoney drop-data codes (SHD1:...) from text files people sent you, and merges them into
// data/drops_community.json. Each install has a random id; when the same install sends again, its
// newer code replaces the older one, so nothing is counted twice.
//
//   node tools/ingest_drops.js pasted.txt [more.txt ...]
//
// The raw codes are kept per install in data/drops/<id>.json (data/ is not committed).
const fs = require("fs");
const path = require("path");

const ROOT = path.join(__dirname, "..");
const RAW = path.join(ROOT, "data", "drops");
const OUT = path.join(ROOT, "data", "drops_community.json");

function decode(code) {
  const json = Buffer.from(code.slice(5).replace(/[^A-Za-z0-9+/=]/g, ""), "base64").toString("utf8");
  return JSON.parse(json);
}

fs.mkdirSync(RAW, { recursive: true });
let added = 0, skipped = 0;
for (const file of process.argv.slice(2)) {
  const text = fs.readFileSync(file, "utf8");
  for (const m of text.matchAll(/SHD1:[A-Za-z0-9+/=\s]+?(?=SHD1:|SHM1:|$)/g)) {
    let d;
    try { d = decode(m[0]); } catch (e) { console.warn("bad code in " + file + ": " + e.message); continue; }
    if (!d.id || d.v !== 1) { skipped++; continue; }
    const p = path.join(RAW, d.id.replace(/[^0-9a-f]/g, "") + ".json");
    const old = fs.existsSync(p) && JSON.parse(fs.readFileSync(p, "utf8"));
    if (old && (old.at || 0) >= (d.at || 0)) { skipped++; continue; }
    fs.writeFileSync(p, JSON.stringify(d));
    added++;
  }
}

// merge every install
const npc = {}, obj = {};
let installs = 0;
function add(into, id, e) {
  const t = into[id] = into[id] || { name: e.n, kills: 0, looted: 0, coin: 0, items: {}, corpses: {}, maps: {}, spots: {}, skinned: 0, skin: {}, type: e.t };
  if (e.n) t.name = e.n;
  t.kills += e.k || 0; t.looted += e.l || 0; t.coin += e.c || 0; t.skinned += e.s || 0;
  for (const [k, v] of Object.entries(e.i || {})) t.items[k] = (t.items[k] || 0) + v;
  for (const [k, v] of Object.entries(e.p || {})) t.corpses[k] = (t.corpses[k] || 0) + v;
  for (const [k, v] of Object.entries(e.m || {})) t.maps[k] = (t.maps[k] || 0) + v;
  for (const [k, v] of Object.entries(e.g || {})) t.spots[k] = (t.spots[k] || 0) + v;
  for (const [k, v] of Object.entries(e.si || {})) t.skin[k] = (t.skin[k] || 0) + v;
}
for (const f of fs.readdirSync(RAW)) {
  const d = JSON.parse(fs.readFileSync(path.join(RAW, f), "utf8"));
  installs++;
  for (const [id, e] of Object.entries(d.npc || {})) add(npc, id, e);
  for (const [id, e] of Object.entries(d.obj || {})) add(obj, id, e);
}
// per looted corpse: chance to drop (corpses with it / looted) and average count
for (const t of [...Object.values(npc), ...Object.values(obj)]) {
  t.rates = {};
  for (const [k, n] of Object.entries(t.items)) {
    t.rates[k] = { chance: +((t.corpses[k] || 0) / Math.max(t.looted, 1)).toFixed(4), perCorpse: +(n / Math.max(t.looted, 1)).toFixed(4) };
  }
}
// recorded routes, per farm: every install's loop (pick the best by hand, then put it in the farm data)
const routes = {};
for (const f of fs.readdirSync(RAW)) {
  const d = JSON.parse(fs.readFileSync(path.join(RAW, f), "utf8"));
  for (const [farm, r] of Object.entries(d.routes || {})) (routes[farm] = routes[farm] || []).push({ install: d.id, ...r });
}
fs.writeFileSync(OUT, JSON.stringify({ installs, updated: new Date().toISOString(), npc, obj, routes }, null, 1));

for (const [farm, list] of Object.entries(routes)) console.log(`  route: ${farm} - ${list.length} recorded (${list.map(r => r.pts.length + " pts, " + Math.round((r.secs || 0) / 60) + " min").join("; ")})`);
console.log(`${added} new code(s), ${skipped} skipped (older or repeated). ${installs} install(s) in total.`);
const top = Object.entries(npc).sort((a, b) => b[1].looted - a[1].looted).slice(0, 15);
for (const [id, t] of top) {
  console.log(`  ${String(t.looted).padStart(5)} looted  ${(t.name || "npc " + id).padEnd(28)} ${(t.coin / Math.max(t.looted, 1) / 100).toFixed(1)}s coin/corpse`);
}
