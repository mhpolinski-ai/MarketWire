# Testing

## Automated tests

In Xcode, press **Command-U**. From Terminal, in the project folder:

```bash
swift test --package-path Packages/MarketWireCore
```

```bash
cd Backend && node --test
```

They cover market hours and holidays from 2024 to 2027, daylight saving, provider formats, retries and rate limits, offline behavior, news sorting and merging, alerts, quiet hours, briefings, and sync. Numbers in test files are test inputs and are never shipped in the app.

On GitHub, `.github/workflows/build.yml` runs these after every push. It also builds the iPhone and Mac apps, opens every screen in the iPhone simulator and on a Mac, and saves screenshots with the run.

## Check the real sources

```bash
MW_LIVE=1 swift test --package-path Packages/MarketWireCore --filter LiveTests
```

To include the keyed services, put `FINNHUB_KEY=... TWELVE_KEY=... FRED_KEY=...` before the command.

## Check by hand after installing

1. Each key reports "Working." in Settings.
2. Markets shows eleven cards, each with a price and a label such as VIA SPY or DAILY CLOSE.
3. A stock opens, and each chart range from 1D to MAX draws. Drag across the chart to read a value.
4. News filters by category, and a headline opens the publisher's site.
5. Add, reorder, favorite and remove a security. The change reaches the other device within a minute or two.
6. In Alerts, turn on notifications and send a test.
7. Add a price alert just below a stock's current price while the market is open. It should fire at the next refresh.
8. Turn on Airplane Mode and pull to refresh. OFFLINE appears and the last prices stay.
9. Add each widget size. Try the three themes, and the tinted and clear Home Screen styles.
