import test from "node:test";
import assert from "node:assert/strict";
import worker, { holidays, isTradingDay, parseFeed, decide, validateConfig, isQuiet, eastern, run, apnsToken } from "../src/worker.js";

const now = Date.parse("2026-12-28T17:00:00Z"); // Noon Eastern
const base = { watchlist: ["JPM"], alerts: ["breaking", "fedDecision", "mergers", "priceMove", "marketMove", "oilMove"], priceMove: 4, marketMove: 1.5, oilMove: 3, rules: [], briefings: [], quiet: null };
const q = (c, pc, t = now) => ({ c, pc, t: t / 1000 });

test("holidays match the exchange", () => {
  assert.deepEqual([...holidays(2026)].sort(), ["2026-01-01", "2026-01-19", "2026-02-16", "2026-04-03", "2026-05-25", "2026-06-19", "2026-07-03", "2026-09-07", "2026-11-26", "2026-12-25"]);
  assert.deepEqual([...holidays(2027)].sort(), ["2027-01-01", "2027-01-18", "2027-02-15", "2027-03-26", "2027-05-31", "2027-06-18", "2027-07-05", "2027-09-06", "2027-11-25", "2027-12-24"]);
  assert.ok(isTradingDay("2021-12-31")); assert.ok(!isTradingDay("2026-12-27"));
});
test("eastern time follows daylight saving", () => {
  assert.equal(eastern(Date.parse("2026-07-01T13:30:00Z")).minutes, 570); assert.equal(eastern(Date.parse("2026-12-28T14:30:00Z")).minutes, 570);
  assert.equal(eastern(Date.parse("2026-12-28T05:00:00Z")).minutes, 0);
});
test("feed parsing", () => {
  const x = parseFeed('<rss><item><title><![CDATA[Fed&#8217;s <b>move</b> &amp; more]]></title><link>https://a.com/1</link><pubDate>Mon, 28 Dec 2026 16:00:00 GMT</pubDate></item><item><title>No date</title><link>https://a.com/2</link></item></rss>', "CNBC");
  assert.equal(x.length, 1); assert.equal(x[0].title, "Fed\u2019s move & more");
});
test("moves alert once per level, and old prices never alert", () => {
  let r = decide({ cfg: base, quotes: { JPM: q(109, 100) }, news: [], state: {}, now });
  assert.deepEqual(r.messages.map((m) => m.title), ["JPM +9.00%"]);
  r = decide({ cfg: base, quotes: { JPM: q(105, 100) }, news: [], state: r.state, now }); assert.equal(r.messages.length, 0);
  assert.equal(decide({ cfg: base, quotes: { JPM: q(150, 100, now - 864e5 * 3) }, news: [], state: {}, now }).messages.length, 0);
});
test("one alert per story", () => {
  const a = { title: "Fed cuts interest rates by quarter point in split vote", url: "https://a/1", time: now - 6e5, publisher: "CNBC" };
  const r = decide({ cfg: base, quotes: {}, news: [a, { ...a, title: "Fed cuts interest rates by a quarter point in split vote", url: "https://b/2", publisher: "Bloomberg" }], state: {}, now });
  assert.equal(r.messages.length, 1); assert.equal(decide({ cfg: base, quotes: {}, news: [a], state: r.state, now }).messages.length, 0);
});
test("quiet hours hold alerts but not briefings", () => {
  const cfg = { ...base, quiet: [660, 780], briefings: [{ kind: "midday", title: "Midday Market Update", minutes: 720 }] };
  assert.ok(isQuiet({ quiet: [1320, 390] }, 1400)); assert.ok(!isQuiet({ quiet: [1320, 390] }, 390));
  const r = decide({ cfg, quotes: { JPM: q(110, 100) }, news: [], state: {}, now });
  assert.deepEqual(r.messages.map((m) => m.title), ["Midday Market Update"]);
  assert.equal(decide({ cfg: { ...cfg, quiet: null }, quotes: { JPM: q(110, 100) }, news: [], state: r.state, now }).messages.length, 1);
});
test("config is validated", () => {
  assert.equal(validateConfig({}), null);
  const c = validateConfig({ watchlist: ["JPM", "../x", 5], priceMove: -1, rules: [{ id: 1, symbol: "JPM", condition: "evil", value: 1 }], quiet: [1, 9999] });
  assert.deepEqual(c.watchlist, ["JPM"]); assert.equal(c.priceMove, 4); assert.deepEqual(c.rules, []); assert.equal(c.quiet, null);
});

function fakeEnv(extra = {}) { const m = new Map(); return { m, RELAY_SECRET: "s3cret", FINNHUB_KEY: "k", ...extra, STORE: { get: async (k) => (m.has(k) ? JSON.parse(m.get(k)) : null), put: async (k, v) => void m.set(k, v) } }; }
const put = (env, body, key = "s3cret") => worker.fetch(new Request("https://r/config", { method: "PUT", headers: { authorization: `Bearer ${key}` }, body: JSON.stringify(body) }), env);

test("secret is required", async () => {
  assert.equal((await put(fakeEnv(), base, "wrong")).status, 401);
  assert.equal((await put(fakeEnv({ RELAY_SECRET: undefined }), base, "")).status, 401);
});
test("full run signs and sends through APNs and ntfy", async () => {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const pem = `-----BEGIN PRIVATE KEY-----\n${Buffer.from(await crypto.subtle.exportKey("pkcs8", pair.privateKey)).toString("base64")}\n-----END PRIVATE KEY-----`;
  const env = fakeEnv({ APNS_KEY: pem, APNS_KEY_ID: "KID", APNS_TEAM_ID: "TEAM", NTFY_TOPIC: "topic" });
  assert.equal((await put(env, { ...base, deviceToken: "ab".repeat(32), topic: "com.marketwire.TEAM", platform: "ios" })).status, 200);
  const calls = [], real = globalThis.fetch;
  globalThis.fetch = async (u, o) => { calls.push([String(u), o]); if (String(u).includes("finnhub")) return Response.json(q(110, 100)); if (String(u).includes("apple")) return new Response("", { status: 410 }); return new Response("ok"); };
  try { await run(env, now); const n = calls.length; const again = await run(env, now); assert.equal(again.sent, 0); assert.ok(n > 5); } finally { globalThis.fetch = real; }
  const apns = calls.find((c) => c[0].includes("apple"));
  assert.ok(apns[0].startsWith("https://api.sandbox.push.apple.com/3/device/abab"));
  const [h, p, s] = apns[1].headers.authorization.slice(7).split(".");
  assert.ok(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, pair.publicKey, Buffer.from(s, "base64url"), new TextEncoder().encode(`${h}.${p}`)));
  assert.equal(await apnsToken(env, Date.now()), apns[1].headers.authorization.slice(7));
  assert.ok(calls.some((c) => c[0] === "https://ntfy.sh"));
  assert.equal(JSON.parse(env.m.get("config")).devices.length, 0, "tokens Apple rejects as gone are removed");
});
