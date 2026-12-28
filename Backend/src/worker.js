// MarketWire push relay: a Cloudflare Worker that runs every 5 minutes on the free plan.
// It checks prices and headlines while your devices sleep and sends alerts through
// Apple Push Notification service (paid Apple membership) or ntfy (free).

// ---------- Eastern Time and the NYSE calendar ----------

const partsFmt = new Intl.DateTimeFormat("en-US", {
  timeZone: "America/New_York", hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit",
});
export function eastern(ms) {
  const p = Object.fromEntries(partsFmt.formatToParts(new Date(ms)).map((x) => [x.type, x.value]));
  return { day: `${p.year}-${p.month}-${p.day}`, year: +p.year, minutes: +p.hour * 60 + +p.minute };
}

const iso = (d) => d.toISOString().slice(0, 10);
const utc = (y, m, d) => new Date(Date.UTC(y, m - 1, d));
const add = (d, n) => new Date(d.getTime() + n * 864e5);
const nth = (y, m, weekday, n) => { const f = utc(y, m, 1); return add(f, ((weekday - f.getUTCDay() + 7) % 7) + 7 * (n - 1)); };

export function holidays(y) {
  const a = y % 19, b = Math.floor(y / 100), c = y % 100, h = (19 * a + b - Math.floor(b / 4) - Math.floor((b - Math.floor((b + 8) / 25) + 1) / 3) + 15) % 30;
  const l = (32 + 2 * (b % 4) + 2 * Math.floor(c / 4) - h - (c % 4)) % 7, m = Math.floor((a + 11 * h + 22 * l) / 451), n = h + l - 7 * m + 114;
  const easter = utc(y, Math.floor(n / 31), (n % 31) + 1);
  const observed = (d) => (d.getUTCDay() === 0 ? add(d, 1) : d.getUTCDay() === 6 ? add(d, -1) : d);
  const ny = utc(y, 1, 1);
  return new Set([
    ...(ny.getUTCDay() === 6 ? [] : [observed(ny)]), nth(y, 1, 1, 3), nth(y, 2, 1, 3), add(easter, -2), add(nth(y, 6, 1, 1), -7),
    observed(utc(y, 6, 19)), observed(utc(y, 7, 4)), nth(y, 9, 1, 1), nth(y, 11, 4, 4), observed(utc(y, 12, 25)),
  ].map(iso));
}
export function isTradingDay(day) {
  const w = new Date(day + "T00:00:00Z").getUTCDay();
  return w !== 0 && w !== 6 && !holidays(+day.slice(0, 4)).has(day);
}

// ---------- News ----------

const decode = (s) => s.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1").replace(/<[^>]+>/g, " ")
  .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16))).replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(+n))
  .replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&(apos|rsquo|lsquo);/g, "'").replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/\s+/g, " ").trim();

export function parseFeed(xml, publisher, limit = 20) {
  const out = [];
  for (const m of xml.matchAll(/<item[\s>][\s\S]*?<\/item>/g)) {
    const pick = (t) => { const r = m[0].match(new RegExp(`<${t}(?:\\s[^>]*)?>([\\s\\S]*?)</${t}>`)); return r ? decode(r[1]) : ""; };
    const title = pick("title"), url = pick("link") || pick("guid"), time = Date.parse(pick("pubDate"));
    if (title && /^https?:\/\//.test(url) && Number.isFinite(time)) out.push({ title, url, time, publisher });
    if (out.length >= limit) break;
  }
  return out;
}

const RULES = [
  [40, /^(breaking|urgent|flash)\b|\bbreaking news\b/i],
  [40, /\b(fomc statement|fed (cuts|hikes|raises|holds|keeps|leaves) (interest )?rates|emergency (rate|meeting)|rate decision)\b/i],
  [35, /\b(market crash|circuit breaker|bank (failure|collapse)|declares war|invades?)\b/i],
  [30, /\b(cpi|inflation (rises|falls|cools|slows|accelerates|jumps|eases)|jobs report|payrolls|pce)\b/i],
  [25, /\$\d+(\.\d+)?[- ]?(billion|bn|b)\b.*\b(deal|merger|acquisition|takeover|buyout)\b|\b(acquires?|to buy|takeover|merger|acquisition)\b.*\$\d+(\.\d+)?[- ]?(billion|bn|b)\b/i],
  [20, /\b(plunges?|soars?|crash(es)?|surges?|tumbles?|sell-?off|record (high|low)|bankruptcy)\b/i],
  [-25, /\b(how to|why you|best (stocks|credit|savings)|should you|opinion|podcast|here's (what|how|why)|things to know)\b/i],
];
export const impact = (t) => RULES.reduce((s, [w, r]) => (r.test(t) ? s + w : s), 10);
const DEAL = /\b(acquires?|to buy|takeover|merger|acquisition|buyout)\b/i;

const STOP = new Set("the a an to of in on for and as at is its it by with from after over says say that are be s new will".split(" "));
export const tokens = (s) => new Set(s.toLowerCase().replace(/\u2019/g, "'").replace(/'s/g, "").split(/[^\p{L}\p{N}.%]+/u).map((w) => w.replace(/^\.+|\.+$/g, "")).filter((w) => w && !STOP.has(w)));
export function similar(a, b) {
  const common = [...a].filter((x) => b.has(x)).length;
  if (Math.min(a.size, b.size) < 4) return a.size > 0 && common === a.size && a.size === b.size;
  const num = (s) => [...s].filter((x) => /^\d/.test(x)), na = num(a), nb = num(b);
  if (na.length && nb.length && !na.some((x) => b.has(x))) return false;
  return common / (a.size + b.size - common) >= 0.55;
}

// ---------- Decisions (no network, so tests can cover them) ----------

const pct = (v) => `${v > 0 ? "+" : v < 0 ? "-" : ""}${Math.abs(v).toFixed(2)}%`;
export function isQuiet(cfg, minutes) {
  if (!cfg.quiet || cfg.quiet[0] === cfg.quiet[1]) return false;
  const [a, b] = cfg.quiet;
  return a < b ? minutes >= a && minutes < b : minutes >= a || minutes < b;
}

/** Returns the messages to send and the updated state. */
export function decide({ cfg, quotes, news, state, now }) {
  const t = eastern(now), out = [], fired = {}, on = (k) => cfg.alerts.includes(k);
  for (const [k, v] of Object.entries(state.fired ?? {})) if (now - v < 14 * 864e5) fired[k] = v;
  const titles = (state.titles ?? []).filter((x) => now - x.at < 36 * 36e5);
  const quiet = isQuiet(cfg, t.minutes);
  const push = (key, title, body, extra = {}) => {
    if (fired[key] || out.some((m) => m.key === key)) return;
    if (quiet && !(cfg.criticalDuringQuiet && extra.critical)) return;
    out.push({ key, title, body, ...extra });
    fired[key] = now;
    const m = key.match(/^(.*-)(\d+)$/);
    if (extra.level && m) for (let i = 1; i < +m[2]; i++) fired[m[1] + i] = now;
  };
  // Only prices struck today count.
  const live = Object.fromEntries(Object.entries(quotes).filter(([, q]) => q.c > 0 && q.pc > 0 && eastern(q.t * 1000).day === t.day).map(([s, q]) => [s, { price: q.c, pct: ((q.c - q.pc) / q.pc) * 100 }]));
  const step = (s, size) => (live[s] && size > 0 ? Math.floor(Math.abs(live[s].pct) / size) : 0);
  const dir = (s) => (live[s].pct > 0 ? "up" : "down");

  if (on("marketMove") && step("SPY", cfg.marketMove) >= 1)
    push(`market-${t.day}-${dir("SPY")}-${step("SPY", cfg.marketMove)}`, live.SPY.pct > 0 ? "Market rally" : "Market selloff", `S&P 500 (via SPY) ${pct(live.SPY.pct)} today`, { level: true, critical: Math.abs(live.SPY.pct) >= 5, symbol: "SPX" });
  if (on("oilMove") && step("USO", cfg.oilMove) >= 1)
    push(`oil-${t.day}-${dir("USO")}-${step("USO", cfg.oilMove)}`, `Oil ${live.USO.pct > 0 ? "higher" : "lower"}`, `WTI crude (via USO) ${pct(live.USO.pct)} today`, { level: true, symbol: "WTI" });
  if (on("priceMove")) for (const s of cfg.watchlist) if (step(s, cfg.priceMove) >= 1)
    push(`move-${s}-${t.day}-${dir(s)}-${step(s, cfg.priceMove)}`, `${s} ${pct(live[s].pct)}`, `${s} at ${live[s].price.toFixed(2)}`, { level: true, symbol: s });
  for (const r of cfg.rules) {
    const q = live[r.symbol];
    if (q && (r.condition === "above" ? q.price >= r.value : r.condition === "below" ? q.price <= r.value : r.value > 0 && Math.abs(q.pct) >= r.value))
      push(`rule-${r.id}-${r.value}-${t.day}`, `${r.symbol} price alert`, `${r.symbol} at ${q.price.toFixed(2)} (${pct(q.pct)})`, { critical: true, symbol: r.symbol });
  }
  const seen = titles.map((x) => tokens(x.t));
  for (const a of [...news].sort((x, y) => impact(y.title) - impact(x.title))) {
    if (now - a.time > 2 * 36e5 || a.time > now + 6e5) continue;
    const fed = a.publisher === "Federal Reserve" && /FOMC statement/i.test(a.title), score = impact(a.title);
    if (!((fed && on("fedDecision")) || (DEAL.test(a.title) && score >= 35 && on("mergers")) || (score >= 40 && on("breaking")))) continue;
    const tk = tokens(a.title);
    if (seen.some((x) => similar(x, tk))) continue;
    const before = out.length;
    push(`news-${a.url}`, fed ? "Fed decision" : a.publisher, a.title, { critical: fed, url: a.url });
    if (out.length > before) { seen.push(tk); titles.push({ t: a.title, at: now }); }
  }
  // Briefings are scheduled by the reader, so quiet hours do not hold them.
  const messages = out.sort((a, b) => (b.critical ? 1 : 0) - (a.critical ? 1 : 0)).slice(0, 5);
  if (isTradingDay(t.day)) for (const b of cfg.briefings) {
    const key = `brief-${b.kind}-${t.day}`;
    if (t.minutes < b.minutes || t.minutes >= b.minutes + 10 || fired[key]) continue;
    const lines = [];
    if (live.SPY) lines.push(`S&P 500 (via SPY) ${pct(live.SPY.pct)}`);
    if (live.USO) lines.push(`WTI (via USO) ${pct(live.USO.pct)}`);
    const top = news.filter((a) => now - a.time < 12 * 36e5).sort((x, y) => impact(y.title) - impact(x.title))[0];
    if (top) lines.push(top.title);
    fired[key] = now;
    messages.push({ key, title: b.title, body: lines.join(". ") || "Open MarketWire for the latest prices and headlines.", url: top?.url });
  }
  return { messages, state: { fired, titles } };
}

export function validateConfig(c) {
  const num = (v, d) => (Number.isFinite(v) && v > 0 ? v : d), sym = (s) => typeof s === "string" && /^[A-Z0-9.\-]{1,12}$/.test(s);
  if (!c || typeof c !== "object" || !Array.isArray(c.watchlist)) return null;
  const clock = (v) => Number.isInteger(v) && v >= 0 && v < 1440;
  return {
    watchlist: c.watchlist.filter(sym).slice(0, 60), alerts: (c.alerts ?? []).filter((x) => typeof x === "string").slice(0, 30),
    priceMove: num(c.priceMove, 4), marketMove: num(c.marketMove, 1.5), oilMove: num(c.oilMove, 3),
    rules: (c.rules ?? []).filter((r) => r && sym(r.symbol) && ["above", "below", "percentMove"].includes(r.condition) && Number.isFinite(r.value)).slice(0, 50).map(({ id, symbol, condition, value }) => ({ id: String(id).slice(0, 64), symbol, condition, value })),
    briefings: (c.briefings ?? []).filter((b) => b && clock(b.minutes)).slice(0, 5).map((b) => ({ kind: String(b.kind).slice(0, 20), title: String(b.title).slice(0, 60), minutes: b.minutes })),
    quiet: Array.isArray(c.quiet) && c.quiet.length === 2 && c.quiet.every(clock) ? c.quiet : null, criticalDuringQuiet: c.criticalDuringQuiet === true,
  };
}

// ---------- Delivery ----------

const b64u = (d) => btoa(typeof d === "string" ? d : String.fromCharCode(...new Uint8Array(d))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
let jwt = { at: 0, value: "" };
export async function apnsToken(env, now = Date.now()) {
  // Apple asks for a token to be reused for at least 20 minutes and at most 60.
  if (now - jwt.at < 45 * 6e4) return jwt.value;
  const der = Uint8Array.from(atob(env.APNS_KEY.replace(/-----[^-]+-----|\s/g, "")), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const head = `${b64u(JSON.stringify({ alg: "ES256", kid: env.APNS_KEY_ID }))}.${b64u(JSON.stringify({ iss: env.APNS_TEAM_ID, iat: Math.floor(now / 1000) }))}`;
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(head));
  jwt = { at: now, value: `${head}.${b64u(sig)}` };
  return jwt.value;
}
const link = (m) => (m.url ? `marketwire://article?url=${encodeURIComponent(m.url)}` : m.symbol ? `marketwire://symbol?id=${encodeURIComponent(m.symbol)}` : undefined);

/** Sends one message everywhere it is configured. Returns device tokens Apple reports as gone. */
export async function send(env, devices, m) {
  const gone = [], jobs = [];
  if (env.APNS_KEY && env.APNS_KEY_ID && env.APNS_TEAM_ID) {
    const auth = await apnsToken(env), host = env.APNS_ENV === "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com";
    for (const d of devices) jobs.push((async () => {
      const r = await fetch(`https://${host}/3/device/${d.token}`, {
        method: "POST",
        headers: { authorization: `bearer ${auth}`, "apns-topic": d.topic, "apns-push-type": "alert", "apns-priority": "10", "apns-expiration": String(Math.floor(Date.now() / 1000) + 3600) },
        body: JSON.stringify({ aps: { alert: { title: m.title, body: m.body }, sound: "default", "interruption-level": m.critical ? "time-sensitive" : "active" }, link: link(m) }),
      });
      if (r.status === 410) gone.push(d.token); else if (!r.ok) console.log("APNs", r.status, await r.text());
    })());
  }
  if (env.NTFY_TOPIC) jobs.push(fetch("https://ntfy.sh", {
    method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ topic: env.NTFY_TOPIC, title: m.title, message: m.body, priority: m.critical ? 5 : 3, ...(m.url ? { click: m.url } : {}) }),
  }).then((r) => { if (!r.ok) console.log("ntfy", r.status); }));
  for (const r of await Promise.allSettled(jobs)) if (r.status === "rejected") console.log("send failed", String(r.reason));
  return gone;
}

// ---------- Worker ----------

const FEEDS = [
  ["Federal Reserve", "https://www.federalreserve.gov/feeds/press_monetary.xml"],
  ["The Wall Street Journal", "https://feeds.content.dowjones.io/public/rss/RSSMarketsMain"],
  ["CNBC", "https://www.cnbc.com/id/100003114/device/rss/rss.html"],
  ["Bloomberg", "https://feeds.bloomberg.com/markets/news.rss"],
];
const BATCH = 12;   // Leaves most of the Finnhub free quota for the app, which uses the same key.

export async function run(env, now) {
  const saved = await env.STORE.get("config", "json");
  if (!saved) return { skipped: "no config" };
  const { cfg, devices = [] } = saved, t = eastern(now), quotes = {};
  const market = isTradingDay(t.day) && t.minutes >= 9 * 60 + 25 && t.minutes <= 18 * 60 + 10;
  if (market && env.FINNHUB_KEY) {
    const all = [...new Set([...cfg.rules.map((r) => r.symbol), ...cfg.watchlist])].filter((s) => s !== "SPY" && s !== "USO");
    const turn = Math.floor(now / 3e5), pages = Math.max(1, Math.ceil(all.length / BATCH)), pick = all.slice((turn % pages) * BATCH, ((turn % pages) + 1) * BATCH);
    await Promise.all(["SPY", "USO", ...pick].map(async (s) => {
      try {
        const r = await fetch(`https://finnhub.io/api/v1/quote?symbol=${encodeURIComponent(s)}`, { headers: { "X-Finnhub-Token": env.FINNHUB_KEY } });
        if (r.ok) quotes[s] = await r.json();
      } catch { /* The next run tries again. */ }
    }));
  }
  const news = (await Promise.all(FEEDS.map(async ([p, u]) => {
    try { const r = await fetch(u, { headers: { "User-Agent": "MarketWire/1.0 (personal use)" } }); return r.ok ? parseFeed(await r.text(), p) : []; } catch { return []; }
  }))).flat();
  const old = (await env.STORE.get("state", "json")) ?? {};
  const { messages, state } = decide({ cfg, quotes, news, state: old, now });
  if (messages.length) {
    // Saved before sending, so a crash can lose an alert but never repeat one.
    await env.STORE.put("state", JSON.stringify(state));
    const gone = new Set();
    for (const m of messages) for (const x of await send(env, devices, m)) gone.add(x);
    if (gone.size) await env.STORE.put("config", JSON.stringify({ cfg, devices: devices.filter((d) => !gone.has(d.token)) }));
  }
  return { sent: messages.length, quotes: Object.keys(quotes).length, news: news.length };
}

async function sameSecret(a, b) {
  const h = async (s) => new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)));
  const [x, y] = await Promise.all([h(a), h(b)]);
  return x.reduce((d, v, i) => d | (v ^ y[i]), 0) === 0;
}

export default {
  async scheduled(event, env, ctx) { ctx.waitUntil(run(env, event.scheduledTime).then((r) => console.log(JSON.stringify(r)))); },
  async fetch(req, env) {
    const path = new URL(req.url).pathname, given = (req.headers.get("authorization") ?? "").replace(/^Bearer /, "");
    if (!env.RELAY_SECRET || !(await sameSecret(given, env.RELAY_SECRET))) return new Response("Unauthorized", { status: 401 });
    if (path === "/config" && req.method === "PUT") {
      const text = await req.text();
      if (text.length > 50_000) return new Response("Too large", { status: 413 });
      let body; try { body = JSON.parse(text); } catch { return new Response("Bad JSON", { status: 400 }); }
      const cfg = validateConfig(body);
      if (!cfg) return new Response("Bad config", { status: 400 });
      const old = (await env.STORE.get("config", "json")) ?? {};
      let devices = old.devices ?? [];
      if (/^[0-9a-f]{64,200}$/.test(body.deviceToken ?? "") && /^[A-Za-z0-9.\-]{3,155}$/.test(body.topic ?? ""))
        devices = [...devices.filter((d) => d.token !== body.deviceToken), { token: body.deviceToken, topic: body.topic, platform: body.platform === "macos" ? "macos" : "ios" }].slice(-6);
      const next = JSON.stringify({ cfg, devices });
      if (next !== JSON.stringify(old)) await env.STORE.put("config", next);
      return Response.json({ ok: true, devices: devices.length });
    }
    if (path === "/test" && req.method === "POST") {
      const saved = (await env.STORE.get("config", "json")) ?? {};
      await send(env, saved.devices ?? [], { title: "MarketWire", body: "The push relay is working." });
      return Response.json({ ok: true });
    }
    return new Response("Not found", { status: 404 });
  },
};
