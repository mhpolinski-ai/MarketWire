# Data sources

Checked in December 2026. Providers change free plans, so confirm on their sites if something stops working.

| Source | Used for | Free limit | Age of data |
|---|---|---|---|
| Finnhub | Stock and fund prices, trade stream, company and market news, earnings, profiles, 52-week range | 60 requests a minute, 50 streamed symbols | Real time (U.S.) |
| Twelve Data (Basic) | Stock and fund charts | 8 a minute, 800 a day | Real time (U.S.) |
| FRED | S&P 500, Dow, Nasdaq, VIX, WTI, Brent and 10-year closes; release calendar; economic series | 120 a minute | Daily; oil can lag several days |
| Coinbase Exchange | Bitcoin price and charts | Public, no key | Real time |
| U.S. Treasury | 10-year yield when no FRED key is set | Public, no key | Daily |
| Alpha Vantage (optional) | U.S. gainers and losers | 25 a day | End of day |
| Publisher RSS | Bloomberg, CNBC, WSJ, FT, MarketWatch, Yahoo Finance, PR Newswire, Federal Reserve | Public | As published |
| SEC EDGAR | SEC news, Form 8-K filings | Public, contact address required | As filed |

MarketWire keeps each app below these limits, with separate shares for the app and its widgets.

## Which fund stands in for which market

| Market | Fund | Official close beside it |
|---|---|---|
| S&P 500 | SPY | FRED |
| Dow Jones | DIA | FRED |
| Nasdaq Composite | ONEQ | FRED |
| Russell 2000 | IWM | None free |
| Gold | GLD | None free |
| WTI | USO | FRED |
| Brent | BNO | FRED |
| U.S. Dollar | UUP | None free |

USO and BNO hold futures, so over weeks they can drift from the oil price. VIX and the 10-year yield have no faithful fund and show official daily values. Settings can switch the indices to official closes.

## Considered and left out

- **Yahoo Finance prices.** The endpoints other apps use are unofficial, with no published permission for this use. Only Yahoo's public RSS feeds are read.
- **Financial Modeling Prep.** The free plan is end-of-day data without company news, which adds nothing here.
- **Reuters feed.** No public one exists.

## What answered when tested

On December 28, 2026 the app's own code was run against the live sources from a cloud server, not from an Apple device.

| Result | Sources |
|---|---|
| Worked | Coinbase, U.S. Treasury, WSJ, MarketWatch, Yahoo Finance headlines, Federal Reserve news, PR Newswire |
| Refused the request (error 403) | CNBC, all six feeds. The cause is unknown. It may or may not work from your devices. |
| Not tested, blocked by the test server's network | Bloomberg, Financial Times |
| Not tested, needs your key or email | Finnhub, Twelve Data, FRED, Alpha Vantage, SEC |

A source that fails is skipped and the others still load. Settings can switch any publisher off.

## Terms

The free plans are for personal use. Do not publish this app or share its data. The FRED API requires this notice: this product uses the FRED API but is not endorsed or certified by the Federal Reserve Bank of St. Louis.

## Your privacy

Your devices contact these sources directly. There is no MarketWire server or tracking. Keys stay in the Keychain. The contact email you enter goes only to sec.gov.

## How news is sorted

Fixed keyword rules in `News.swift` set each story's categories and importance. The publisher's words are never rewritten. Stories with matching links or very similar headlines are merged, and the row lists who else carried them. Keyword rules sometimes misfile a story.
