// Import the zone grid that /shmoney calibrate saved in game into data/zonegrid.json.
// Usage: node tools/import_zonegrid.js [path to Shmoney SavedVariables]
//        (default: $WOW_PATH/WTF/Account/$WOW_ACCOUNT/SavedVariables/Shmoney.lua)
"use strict";
const fs = require("fs");
const path = require("path");
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require(path.join(__dirname, "..", "tests", "node_modules", "fengari"));

const WOW = process.env.WOW_PATH || "E:/World of Warcraft/_forever_";
const account = require("./farmgen/model.js").account("Shmoney.lua");
const file = process.argv[2] || (account && `${WOW}/WTF/Account/${account}/SavedVariables/Shmoney.lua`);
if (!file) { console.error("pass the SavedVariables path, or set WOW_ACCOUNT"); process.exit(1); }

const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);
if (lauxlib.luaL_dofile(L, to_luastring(file)) !== lua.LUA_OK) throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
// serialize ShmoneyDB.zoneGrid to JSON inside Lua (small, fixed shape)
const SER = `
local g = ShmoneyDB and ShmoneyDB.zoneGrid
if not g then return nil end
local out = { '{"version":', tostring(g.version or 1), ',"steps":', tostring(g.steps), ',"built":', tostring(g.built or 0), ',"maps":{' }
local first = true
for cont, m in pairs(g.maps) do
  if not first then out[#out + 1] = ',' end; first = false
  out[#out + 1] = '"' .. cont .. '":{"ids":['
  for i, id in ipairs(m.ids) do out[#out + 1] = (i > 1 and ',' or '') .. id end
  out[#out + 1] = '],"rows":['
  for i, r in ipairs(m.rows) do out[#out + 1] = (i > 1 and ',' or '') .. '"' .. r:gsub('\\\\', '\\\\\\\\'):gsub('"', '\\\\"') .. '"' end
  out[#out + 1] = ']}'
end
out[#out + 1] = '}}'
return table.concat(out)`;
if (lauxlib.luaL_dostring(L, to_luastring(SER)) !== lua.LUA_OK) throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
if (lua.lua_isnil(L, -1)) { console.error("no zoneGrid in " + file + " - run /shmoney calibrate in game, then /reload"); process.exit(1); }
const grid = JSON.parse(to_jsstring(lua.lua_tostring(L, -1)));
for (const [cont, m] of Object.entries(grid.maps)) {
  if (m.rows.length !== grid.steps || m.rows.some(r => r.length !== grid.steps)) throw new Error("grid " + cont + " has the wrong shape");
}
const out = path.join(__dirname, "..", "data", "zonegrid.json");
fs.writeFileSync(out, JSON.stringify(grid));
console.log(`zone grid: ${Object.keys(grid.maps).length} continents, ${grid.steps}x${grid.steps}, ` +
  Object.values(grid.maps).reduce((n, m) => n + m.ids.length, 0) + " zones -> " + out);
