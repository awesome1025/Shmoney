// Adds the general gold-making side of the Discord on top of tools/discord_setup.js.
// Only adds or renames; nothing is deleted. Safe to run again.
//
//   node tools/discord_expand.js <server id> [--dry]
"use strict";
const fs = require("fs");
const path = require("path");

const GUILD = process.argv[2];
const DRY = process.argv.includes("--dry");
if (!/^\d{15,22}$/.test(GUILD || "")) { console.error("usage: node tools/discord_expand.js <server id> [--dry]"); process.exit(1); }
const TOKEN = (process.env.DISCORD_TOKEN || fs.readFileSync(path.join(__dirname, "..", "secret", "discord_token.txt"), "utf8")).trim();
const API = "https://discord.com/api/v10";

async function api(method, route, body) {
  for (let attempt = 0; attempt < 5; attempt++) {
    const res = await fetch(API + route, {
      method, headers: { Authorization: "Bot " + TOKEN, "Content-Type": "application/json", "User-Agent": "DiscordBot (setup-script, 1.0)" },
      body: body ? JSON.stringify(body) : undefined,
    });
    if (res.status === 429) { const j = await res.json(); await new Promise(r => setTimeout(r, (j.retry_after || 1) * 1000 + 100)); continue; }
    const text = await res.text();
    if (!res.ok) throw new Error(`${method} ${route} -> ${res.status} ${text}`);
    return text ? JSON.parse(text) : null;
  }
  throw new Error("rate limited too many times: " + route);
}
const say = s => console.log((DRY ? "[dry] " : "") + s);

const tags = names => names.map(name => ({ name }));
// category -> channels. type: 0 text, 2 voice, 15 forum
const LAYOUT = [
  { cat: "INFO", rename: null, channels: [] },
  { cat: "SHMONEY ADDON", rename: "SHMONEY", channels: [] },
  { cat: "GOLD MAKING", channels: [
    { name: "gold-chat", type: 0, topic: "General gold making talk. What's working, what isn't." },
    { name: "farm-spots", type: 0, topic: "Mob, herb, ore and fishing spots. Say the zone, your level and class, and roughly what it made." },
    { name: "farm-reports", type: 0, topic: "Where you farmed, for how long, and what you made per hour. Screenshots of the Shmoney tracker welcome." },
    { name: "dungeon-farming", type: 0, topic: "Solo clears, pickpocket routes, boss runs, Undermine Reals." },
    { name: "guides", type: 15, topic: "One method per post: what you do, what you need, and what it makes. Update it when it changes.",
      tags: tags(["Mob farm", "Herbs/Ore", "Fishing", "Dungeon", "Crafting", "Auction House", "Leveling gold", "Max level"]) },
  ] },
  { cat: "MARKET", channels: [
    { name: "market-watch", type: 0, topic: "Price spikes, crashes and what's selling. Say which item and roughly when." },
    { name: "crafting-and-cooldowns", type: 0, topic: "Profitable crafts, transmutes, Mooncloth, Salt Shaker and other cooldowns." },
    { name: "raid-economy", type: 0, topic: "Raid consumables, enchants and mats. What raiders are buying and what it costs." },
    { name: "flips", type: 0, topic: "Auction house and vendor flips. No price fixing or market manipulation groups." },
  ] },
  { cat: "COMMUNITY", channels: [
    { name: "wins", type: 0, topic: "Bought your epic mount? Hit a gold goal? Post it." },
    { name: "group-farming", type: 0, topic: "Looking for people to farm or run dungeons with. Include your realm, faction and level." },
    { name: "Farming", type: 2 },
  ] },
];
// existing channels that belong elsewhere now
const MOVES = { "farm-reports": "GOLD MAKING", general: "COMMUNITY" };

const RULE6 = "6. No exploits, botting, or methods that get people banned. If you're not sure, ask first.";

(async () => {
  const guild = await api("GET", `/guilds/${GUILD}`);
  console.log(`server: ${guild.name}`);
  const channels = await api("GET", `/guilds/${GUILD}/channels`);
  const find = (name, type) => channels.find(c => c.name.toLowerCase() === name.toLowerCase() && (type == null || c.type === type));

  // categories (rename SHMONEY -> SHMONEY ADDON), in order
  const cats = {};
  for (let i = 0; i < LAYOUT.length; i++) {
    const L = LAYOUT[i];
    let c = find(L.cat, 4) || (L.rename && find(L.rename, 4));
    if (c && c.name !== L.cat) { say(`rename category ${c.name} -> ${L.cat}`); if (!DRY) c = await api("PATCH", `/channels/${c.id}`, { name: L.cat }); }
    if (!c) { say(`category ${L.cat}`); c = DRY ? { id: "dry-" + L.cat, name: L.cat, type: 4 } : await api("POST", `/guilds/${GUILD}/channels`, { name: L.cat, type: 4 }); channels.push(c); }
    cats[L.cat] = c;
  }
  if (!DRY) await api("PATCH", `/guilds/${GUILD}/channels`, LAYOUT.map((L, i) => ({ id: cats[L.cat].id, position: i })));

  // channels
  for (const L of LAYOUT) for (const ch of L.channels) {
    const have = find(ch.name, ch.type);
    const parent = cats[L.cat].id;
    if (have) {
      if (have.parent_id !== parent) { say(`move #${ch.name} -> ${L.cat}`); if (!DRY) await api("PATCH", `/channels/${have.id}`, { parent_id: parent }); }
      continue;
    }
    say(`${ch.type === 15 ? "forum" : ch.type === 2 ? "voice" : "channel"} #${ch.name} in ${L.cat}`);
    if (!DRY) {
      const body = { name: ch.name, type: ch.type, parent_id: parent };
      if (ch.topic) body.topic = ch.topic;
      if (ch.tags) body.available_tags = ch.tags;
      channels.push(await api("POST", `/guilds/${GUILD}/channels`, body));
    }
  }
  for (const [name, cat] of Object.entries(MOVES)) {
    const have = find(name, 0);
    if (have && have.parent_id !== cats[cat].id) { say(`move #${name} -> ${cat}`); if (!DRY) await api("PATCH", `/channels/${have.id}`, { parent_id: cats[cat].id }); }
  }

  // rules: add the exploits rule to the bot's rules post
  const rules = find("rules", 0);
  if (rules) {
    const me = await api("GET", "/users/@me");
    const msgs = await api("GET", `/channels/${rules.id}/messages?limit=20`);
    const mine = msgs.find(m => m.author.id === me.id && m.content.startsWith("**Rules**"));
    if (mine && !mine.content.includes("6. ")) {
      say("add rule 6 (no exploits/botting) to #rules");
      if (!DRY) await api("PATCH", `/channels/${rules.id}/messages/${mine.id}`, { content: mine.content + "\n" + RULE6 });
    }
  }
  console.log("\ndone.");
})().catch(e => { console.error(e.message); process.exit(1); });
