// World position -> zone + map % (0-100), from the WoW: Forever client itself.
//   * Zone boxes: UiMap + UiMapAssignment for the Forever build (product "wowf"), CSV exports from
//     wago.tools (tools/fetch_maps.js -> data/wago/).
//   * Zone shapes: data/zonegrid.json, sampled in game by /shmoney calibrate with the client's own
//     C_Map.GetMapInfoAtPosition (tools/import_zonegrid.js). Exact, including Forever's new zones.
// No other addon's data is used.
//
// UiMapAssignment.Region = world box (minX, minY, minZ, maxX, maxY, maxZ). World X points north and
// world Y points west, so map x% = (maxY - y) / (maxY - minY) and map y% = (maxX - x) / (maxX - minX).
// Without a zone grid, a point in several zone boxes goes to the zone whose centre is nearest (scaled by
// box size). That's right for ~89% of spawns but wrong near some borders, so calibrate before release.
"use strict";
const fs = require("fs");
const path = require("path");

const DATA = path.join(__dirname, "..", "..", "data");
const CITIES = new Set(["Stormwind City", "Orgrimmar", "Undercity", "Thunder Bluff", "Ironforge", "Darnassus"]);
const CONTINENT = { 0: 1415, 1: 1414 }; // world map id -> continent uiMap
const ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!#$%&()*+-/:;<=>?@^_{|}~";

function parseCSV(text) {
  const rows = []; let row = [], cur = "", q = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (q) {
      if (ch === '"' && text[i + 1] === '"') { cur += '"'; i++; }
      else if (ch === '"') q = false;
      else cur += ch;
    } else if (ch === '"') q = true;
    else if (ch === ",") { row.push(cur); cur = ""; }
    else if (ch === "\n" || ch === "\r") {
      if (ch === "\r" && text[i + 1] === "\n") i++;
      row.push(cur); cur = ""; if (row.length > 1 || row[0] !== "") rows.push(row); row = [];
    } else cur += ch;
  }
  if (cur !== "" || row.length) { row.push(cur); rows.push(row); }
  const [head, ...body] = rows;
  return body.map(r => Object.fromEntries(head.map((h, i) => [h, r[i]])));
}

function load(opts = {}) {
  const dir = opts.dir || path.join(DATA, "wago");
  const uiMaps = parseCSV(fs.readFileSync(path.join(dir, "UiMap.csv"), "utf8"));
  const assigns = parseCSV(fs.readFileSync(path.join(dir, "UiMapAssignment.csv"), "utf8"));
  const info = {}; for (const u of uiMaps) info[+u.ID] = { name: u.Name_lang, type: +u.Type, parent: +u.ParentUiMapID };
  // the zone a uiMap belongs to (itself if a zone, else the nearest zone parent)
  const zoneOf = id => { for (let i = 0; i < 6 && info[id]; i++) { if (info[id].type === 3) return id; id = info[id].parent; } return null; };

  const box = {}, zoneBoxes = [];
  for (const a of assigns) {
    const id = +a.UiMapID; if (+a.OrderIndex !== 0 || !info[id]) continue;
    const map = +a.MapID; if (map !== 0 && map !== 1) continue;
    const b = { id, zone: info[id].name, map, minX: +a.Region_0, minY: +a.Region_1, maxX: +a.Region_3, maxY: +a.Region_4 };
    if (!(b.maxX > b.minX && b.maxY > b.minY)) continue;
    if (!box[id]) box[id] = b;
    if (info[id].type === 3 && !CITIES.has(b.zone)) zoneBoxes.push(b);
  }
  const uiMapID = {};
  for (const b of Object.values(box)) if (info[b.id].type === 3 && !(b.zone in uiMapID)) uiMapID[b.zone] = b.id;
  const pct = (b, x, y) => ({ u: (b.maxY - y) / (b.maxY - b.minY), v: (b.maxX - x) / (b.maxX - b.minX) });
  const result = (b, x, y) => { const { u, v } = pct(b, x, y); return { zone: b.zone, x: +(u * 100).toFixed(1), y: +(v * 100).toFixed(1), uiMapID: b.id }; };

  // zone grid from the client (optional)
  let grid = null;
  const gridFile = opts.grid === undefined ? path.join(DATA, "zonegrid.json") : opts.grid;
  if (gridFile && fs.existsSync(gridFile)) grid = JSON.parse(fs.readFileSync(gridFile, "utf8"));
  const cellZone = (m, row, col) => {
    const r = m.rows[row]; if (!r) return null;
    const ch = r[col]; if (!ch || ch === ".") return null;
    const id = m.ids[ALPHA.indexOf(ch)]; return id ? zoneOf(id) : null;
  };
  function gridLocate(map, x, y) {
    if (!grid) return undefined;
    const cont = CONTINENT[map], m = grid.maps[cont], cb = box[cont];
    if (!m || !cb) return undefined;
    const { u, v } = pct(cb, x, y), n = grid.steps;
    const col = Math.floor(u * n), row = Math.floor(v * n);
    if (col < 0 || row < 0 || col >= n || row >= n) return null;
    // the cell itself, else the nearest zone cell within ~12 cells (spawns on the coast or out at sea)
    for (let r = 0; r <= 12; r++) {
      let best = null, bd = Infinity;
      for (let dr = -r; dr <= r; dr++) for (let dc = -r; dc <= r; dc++) {
        if (Math.max(Math.abs(dr), Math.abs(dc)) !== r) continue;
        const z = cellZone(m, row + dr, col + dc); if (!z) continue;
        const d = dr * dr + dc * dc; if (d < bd) { bd = d; best = z; }
      }
      if (best && box[best]) return result(box[best], x, y);
    }
    return null;
  }

  function boxLocate(map, x, y) {
    let best = null, bestScore = Infinity;
    for (const b of zoneBoxes) {
      if (b.map !== map || x < b.minX || x > b.maxX || y < b.minY || y > b.maxY) continue;
      const score = Math.hypot(x - (b.minX + b.maxX) / 2, y - (b.minY + b.maxY) / 2) / Math.sqrt(Math.sqrt((b.maxX - b.minX) * (b.maxY - b.minY)));
      if (score < bestScore) { bestScore = score; best = b; }
    }
    return best ? result(best, x, y) : null;
  }

  function locate(map, x, y) {
    const g = gridLocate(map, x, y);
    return g === undefined ? boxLocate(map, x, y) : g;
  }
  return { locate, boxLocate, uiMapID, boxes: zoneBoxes, hasGrid: !!grid, gridBuilt: grid && grid.built };
}

module.exports = { load, parseCSV, ALPHA };
