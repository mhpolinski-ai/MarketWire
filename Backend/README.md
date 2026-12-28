# Push relay (optional)

iPhones do not let an app check the market around the clock. The relay does it for you: a small program on Cloudflare's free plan that runs every 5 minutes and sends alerts and briefings even when your Mac is asleep.

It can deliver two ways:

- **ntfy, free.** Alerts arrive through the free ntfy app.
- **Apple push notifications.** Alerts arrive as MarketWire notifications. This needs the $99 a year Apple Developer Program.

Skip this if your Mac is usually awake, since the menu bar app already finds alerts.

## Set it up

You need a free Cloudflare account and Node.js from https://nodejs.org. In Terminal, go to this folder first: type `cd `, drag the `Backend` folder in, press Return.

1. Sign in.

```bash
npx wrangler@4 login
```

2. Create storage. Copy the `id` it prints into `wrangler.toml`, replacing `PASTE_KV_ID_HERE`.

```bash
npx wrangler@4 kv namespace create STORE
```

3. Deploy. Note the https address it prints.

```bash
npx wrangler@4 deploy
```

4. Make a long random secret and keep a copy.

```bash
openssl rand -hex 24
```

5. Save it in the relay. Paste the secret when asked.

```bash
npx wrangler@4 secret put RELAY_SECRET
```

6. Save your Finnhub key the same way.

```bash
npx wrangler@4 secret put FINNHUB_KEY
```

### For ntfy

Install **ntfy** on your iPhone and subscribe to a topic with a long random name, for example `mw-` followed by another `openssl rand -hex 12` result. Anyone who knows the name can read the alerts, so keep it private. Then save the name:

```bash
npx wrangler@4 secret put NTFY_TOPIC
```

### For Apple push notifications

1. Set `MW_TIER = Paid` in `Config/MarketWire.xcconfig` and install the app again.
2. At developer.apple.com, open **Certificates, Identifiers & Profiles > Keys**, create a key with Apple Push Notifications service enabled, and download the `.p8` file. Apple lets you download it once.
3. Save the three values: the full text of the `.p8` file, the key's ID, and your Team ID.

```bash
npx wrangler@4 secret put APNS_KEY < path/to/AuthKey.p8
```

```bash
npx wrangler@4 secret put APNS_KEY_ID
```

```bash
npx wrangler@4 secret put APNS_TEAM_ID
```

Apps installed from Xcode use Apple's test push service, which the relay assumes. For TestFlight builds, add a secret `APNS_ENV` with the value `production`.

### Connect the app

In MarketWire, open **Settings > Push relay**, enter the https address and the secret, and tap **Connect**. Your watchlist, price alerts and briefing times are sent to your relay and kept up to date. That device then leaves those alerts to the relay so nothing arrives twice.

Send a test, with your own address and secret:

```bash
curl -X POST -H "Authorization: Bearer YOUR_SECRET" https://YOUR-RELAY.workers.dev/test
```

## Limits

- It checks every 5 minutes. Watchlists over 12 names take turns, so 26 names are each checked about every 15 minutes. Index and oil checks happen every time.
- Prices are checked from 9:25 AM to 6:10 PM ET on trading days. News is checked all day.
- It covers price moves, price alerts, breaking news, Fed statements, mergers and briefings. Earnings results, CPI and jobs figures, watchlist news and 52-week levels are found by the app.
- Cloudflare's free plan allows 10 ms of processing per run. The relay is written to be small, but a feed that grows could exceed it. `npx wrangler@4 tail` shows what each run did.
- Apple push delivery and ntfy delivery have been tested against simulated servers, not the real ones.
