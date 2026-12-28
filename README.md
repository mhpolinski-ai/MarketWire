# MarketWire

A personal market dashboard for iPhone and Mac: live prices, financial headlines, a synced watchlist, an economic calendar, alerts, and widgets. It costs $0 per month to run.

- [Install it](#install)
- [Add the widgets](#7-add-the-widgets)
- [Keep it working](#8-keep-it-working)
- [What is free and what is not](#what-is-free-and-what-is-not)
- [Troubleshooting](Docs/TROUBLESHOOTING.md), [data sources](Docs/DATA_SOURCES.md), [testing](Docs/TESTING.md), [push relay](Backend/README.md)

## Two things to know first

1. **Index prices are shown through funds.** Live levels for the S&P 500, Dow and Nasdaq are licensed data with no free authorized source. MarketWire shows the live price of a fund that tracks each index, marked "VIA SPY" and so on, with the official index close beside it. Percentage moves match closely. The price itself is the fund's, not the index's.
2. **A free Apple account signs apps for 7 days.** After that the app stops opening until you reinstall it. The included `refresh.command` does this for you. Your data is kept.

## Install

You need a Mac on a recent version of macOS, about 30 GB of free space, your iPhone and its cable. You do not need to write any code.

### 1. Install Xcode

1. Open the **App Store** on your Mac, search for **Xcode** and install it. It is free and large.
2. Open Xcode once. Accept the license. When it asks which platforms to install, select **iOS** as well as macOS.

### 2. Get your free data keys

Each takes about two minutes. None asks for a credit card. Keep the keys somewhere safe, such as a password manager.

| Service | What it powers | Sign up |
|---|---|---|
| Finnhub | Live prices, company news, earnings | https://finnhub.io/register |
| Twelve Data | Stock charts | https://twelvedata.com/register |
| FRED | Index closes, oil, yields, economic calendar | https://fredaccount.stlouisfed.org/apikeys |
| Alpha Vantage (optional) | U.S. gainers and losers | https://www.alphavantage.co/support/#api-key |

### 3. Open the project

Move the `MarketWire` folder somewhere permanent, such as Documents. Double-click **MarketWire.xcodeproj**. If Xcode asks, choose **Trust and Open**.

### 4. Set up signing

1. In Xcode, open **Settings > Accounts**, click **+**, choose **Apple Account** and sign in. Your normal Apple Account works.
2. In the left sidebar click the blue **MarketWire** icon at the top.
3. Under **Targets**, select **MarketWire**, then the **Signing & Capabilities** tab. Set **Team** to your name (Personal Team).
4. Select the **MarketWireWidgets** target and choose the same team.

That is all the configuration there is. Every identifier is built from your team, so nothing needs renaming. Red messages should clear within a few seconds.

### 5. Install on your Mac

1. In the bar at the top of the Xcode window, click the device name and choose **My Mac**.
2. Press **Command-R**. The first build takes a few minutes.
3. MarketWire opens. Go to **Settings** in its sidebar and paste each key, clicking **Save and Test**.
4. To put it in Applications, close it, open **Terminal**, type `bash ` with a space after it, drag `refresh.command` into the window, and press Return.

In MarketWire's Settings, turn on **Open at login**. The menu bar item then keeps prices current and finds alerts while your Mac is awake.

### 6. Install on your iPhone

1. Connect the iPhone by cable, unlock it, and tap **Trust**.
2. On the iPhone, open **Settings > Privacy & Security > Developer Mode**, turn it on, and restart when asked. This option appears after the phone has been connected to Xcode.
3. In Xcode, choose your iPhone at the top and press **Command-R**.
4. If the iPhone says the developer is not trusted, open **Settings > General > VPN & Device Management**, tap your Apple Account, and tap **Trust**. Then press Command-R again.
5. Enter the same keys in MarketWire's **Settings** tab. Copy each key on your Mac and paste it on the iPhone; Apple's shared clipboard makes this quick.

**Match your devices.** In MarketWire's Settings on the Mac, click **Choose iCloud Drive Folder**, make a folder named MarketWire in iCloud Drive, and select it. Do the same on the iPhone and select the same folder.

### 7. Add the widgets

Open MarketWire once on each device first.

**iPhone Home Screen:** touch and hold an empty spot, tap **Edit > Add Widget**, search for MarketWire, pick a size. Touch and hold the widget and choose **Edit Widget** to change its markets, news category or theme.

**iPhone Lock Screen:** touch and hold the Lock Screen, tap **Customize > Lock Screen**, tap the widget area, choose MarketWire. Tap the widget to choose the security.

**Mac desktop:** right-click the desktop and choose **Edit Widgets**, search for MarketWire, and drag a size out. Right-click it and choose **Edit** to configure it. Extra Large is available on Mac only.

**Mac Notification Center:** click the date and time in the menu bar, scroll down, click **Edit Widgets**, and drag MarketWire in.

| Size | Shows |
|---|---|
| Small | Three markets, one headline |
| Medium | Three markets, three headlines, update time |
| Large | Three markets, four watchlist names, oil, gold, 10-year yield, five headlines, market status |
| Extra Large (Mac) | Ten markets with charts, watchlist, headlines, movers, economic calendar |
| Lock Screen | One security with market status and a headline |

Three index charts fit on the Large size, and smaller sizes show moves without prices, so that text stays readable.

### 8. Keep it working

- **Every 7 days (free Apple account):** connect your iPhone and run `refresh.command` again, as in step 5. It rebuilds and reinstalls on both devices in a few minutes. Set a weekly reminder. If the app has already expired, the same step fixes it and nothing is lost.
- **After a major macOS or iOS update:** update Xcode from the App Store, then run `refresh.command`.
- **Each December:** the Fed's meeting dates are stored in `EconomicCalendar.swift` and run through January 2028. Add new ones there. Market holidays are calculated and need no update.
- **If something looks wrong:** Settings > Source status names any source with a problem.

## How often data updates

| Where | Prices | News |
|---|---|---|
| App open, Mac menu bar | Streaming during trading hours, plus a full refresh every 1 to 5 minutes | Every 5 minutes |
| Widgets | About every 15 minutes at best while the market is open | Same |
| iPhone app closed | When iOS allows, from 15 minutes to several hours | Same |

Widget timing is Apple's decision. Apple documents a typical budget of 40 to 70 refreshes a day for a widget you look at often. MarketWire asks for the next update; it cannot demand one.

## What is free and what is not

| Feature | Free Apple account | Paid membership ($99 a year) |
|---|---|---|
| App, all widgets, menu bar | Yes | Yes |
| Signing lasts | 7 days | 1 year |
| Sync | iCloud Drive folder you choose | Automatic iCloud |
| Daily briefings on time | Yes | Yes |
| Alerts from the Mac while awake | Yes | Yes |
| Alerts on iPhone with the app closed | When iOS allows a background refresh | Push within about 5 minutes, using the [relay](Backend/README.md) |
| Fast alerts without paying | Yes, through the free ntfy app and the relay | Yes |

To switch after joining the Apple Developer Program, open `Config/MarketWire.xcconfig`, change `MW_TIER = Free` to `MW_TIER = Paid`, and install again.

**Needs a paid data plan, so not included:** live index and futures levels, spot gold, the live VIX and 10-year yield, the ICE Dollar Index, consensus economic forecasts, and pre-market prices before the app has been opened that session. In their place are tracking funds, official daily closes, and prior readings.

## Layout of the project

| Folder | Contents |
|---|---|
| `App/` | iPhone and Mac app |
| `Widgets/` | Widgets and their settings |
| `Shared/` | Themes and code used by both |
| `Packages/MarketWireCore/` | Data sources, news rules, market calendar, alerts, sync, and tests |
| `Backend/` | Optional push relay |
| `Config/` | Build settings and entitlements |

MarketWire is a personal project, not affiliated with or endorsed by any company it names. It is not investment advice.
