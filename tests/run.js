// Runs a Lua test file with fengari (Lua VM in JS).
// Usage: node tests/run.js            (acceptance tests, tests/test.lua)
//        node tests/run.js smoke.lua  (UI/scanner/capture smoke test)
const path = require("path");
const { lua, lauxlib, lualib, to_luastring } = require("fengari");

const root = path.resolve(__dirname, "..").split(path.sep).join("/");
const file = process.argv[2] || "test.lua";
const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);
if (lauxlib.luaL_loadfile(L, to_luastring(root + "/tests/" + file)) !== lua.LUA_OK) {
  console.error(lua.lua_tojsstring(L, -1));
  process.exit(2);
}
lua.lua_pushstring(L, to_luastring(root));
// Second arg: the addon's .toc load order (fengari has no io.lines).
const toc = require("fs").readFileSync(path.join(root, "Shmoney", "Shmoney.toc"), "utf8");
lua.lua_pushstring(L, to_luastring(toc));
if (lua.lua_pcall(L, 2, 0, 0) !== lua.LUA_OK) {
  console.error(lua.lua_tojsstring(L, -1));
  process.exit(1);
}
