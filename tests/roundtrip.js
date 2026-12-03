// Cross-language check: a session code written by the addon (Lua) decodes in the ingest tool (Node).
// Usage: node tests/roundtrip.js
const { execFileSync } = require("child_process");
const path = require("path");
const out = execFileSync("node", [path.join(__dirname, "run.js"), "smoke.lua"], { encoding: "utf8" });
const code = (out.match(/CODE:(SHM1:[A-Za-z0-9+/=]+)/) || [])[1];
if (!code) { console.error("FAIL no code from smoke test"); process.exit(1); }
const s = JSON.parse(Buffer.from(code.slice(5), "base64").toString("utf8"));
const checks = [
  ["version 1", s.v === 1],
  ["farm id", typeof s.farm === "string" && s.farm.length > 0],
  ["active seconds", s.secs >= 60],
  ["looted items keyed by id", s.items && s.items["7080"] === 5],
  ["class/spec", s.class === "MAGE" && s.spec === "Frost"],
  ["gathers object", s.gathers && typeof s.gathers.herb === "number"],
];
let bad = 0;
for (const [name, ok] of checks) { console.log((ok ? "  PASS  " : "  FAIL  ") + name); if (!ok) bad++; }
process.exit(bad ? 1 : 0);
