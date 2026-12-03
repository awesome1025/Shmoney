// Compile-checks every addon Lua file (syntax only) + basic Lua 5.1 compatibility.
// Usage: node tests/compile.js
const fs = require("fs"), path = require("path");
const { lua, lauxlib, to_luastring } = require("fengari");
const dir = path.resolve(__dirname, "..", "Shmoney");
const files = fs.readdirSync(dir).filter(f => f.endsWith(".lua"));
let bad = 0;
for (const f of files) {
  const L = lauxlib.luaL_newstate();
  const p = path.join(dir, f).split(path.sep).join("/");
  const ok = lauxlib.luaL_loadfile(L, to_luastring(p)) === lua.LUA_OK;
  console.log((ok ? "OK   " : "FAIL ") + f + (ok ? "" : "  " + lua.lua_tojsstring(L, -1)));
  if (!ok) bad++;
}
// WoW runs Lua 5.1: no goto, no // integer division, no bitwise operators.
const checks = [[/\bgoto\b/, "goto"], [/[^/]\/\/[^/]/, "//"], [/[^~]~[^=]/, "~ (bitwise)"], [/<<|>>/, "bit shift"]];
for (const f of files.filter(f => f !== "Data_API.lua")) {
  const src = fs.readFileSync(path.join(dir, f), "utf8")
    .replace(/--.*$/gm, "")
    .replace(/"(?:[^"\\\n]|\\.)*"/g, '""');
  for (const [re, what] of checks) {
    if (re.test(src)) { console.log("5.1? " + f + ": uses " + what); bad++; }
  }
}
process.exit(bad ? 1 : 0);
