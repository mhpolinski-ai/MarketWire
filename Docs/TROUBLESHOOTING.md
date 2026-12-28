# Troubleshooting

## Building and installing

**"Signing requires a development team."** Choose your team for both targets, MarketWire and MarketWireWidgets.

**"Failed to register bundle identifier" or "maximum App IDs."** Free accounts can create a limited number of app identifiers per week. Wait a few days, and avoid switching teams.

**"Communication with Apple failed" or "no devices."** Connect and unlock the iPhone, select it at the top of Xcode, and build again. Apple needs one registered device to sign for it.

**"Developer Mode disabled."** Turn it on in Settings > Privacy & Security on the iPhone, then restart it.

**"iPhone is not available" or "unsupported OS version."** Your iPhone runs a newer iOS than Xcode supports. Update Xcode.

**The app opens and closes at once, or says it is no longer available.** The 7-day signature expired. Run `refresh.command`.

**"refresh.command cannot be opened."** Run it from Terminal: type `bash `, drag the file in, press Return.

**A red compile error.** Copy the exact text of the first error. It names a file and line, which is what anyone helping you will need.

## Data

**Open Settings > Source status first.** It lists each source that has a problem and why.

| You see | Meaning |
|---|---|
| "Add your free ... key" | That key is missing on this device. Keys do not sync. |
| "rejected the API key" | Paste the key again. A new Finnhub account must confirm its email first. |
| "free limit reached" | Normal at times. It retries on its own. Twelve Data allows 8 chart requests a minute. |
| "does not include this data in its free plan" | The provider moved it to a paid plan. Other data keeps working. |
| OFFLINE | No connection. You are seeing the last real data with its original time. |
| "--" | No real value has been received. MarketWire never fills gaps with estimates. |

**A price differs from my broker.** Cards marked VIA show a fund. Check the time shown under the price.

**Small charts are missing at first.** They fill in six at a time, about once a minute, to stay within the free limit. A full watchlist takes around six minutes the first time.

**A stock chart does not load.** Some symbols are outside Twelve Data's free plan.

**No SEC news.** Add a contact email in Settings. The SEC requires one.

**A publisher "declined the request for its public feed".** That site refused the app. CNBC did this in testing. The app does not work around it. Other sources still load, and you can switch that publisher off in Settings.

**No Reuters.** Reuters closed its public feeds. Its headlines appear only when Finnhub carries them.

**An article hits a paywall.** MarketWire links to the publisher's page and does not go around subscriptions. Your library may offer free access to the Journal and the FT.

## Widgets

**MarketWire is not in the widget list.** Open the app once, then restart the device.

**The widget says "Open app to set up."** Open the app and let it refresh once. If it stays, look for a signing problem at the top of Settings.

**The widget is behind.** Tap its refresh button on Large or Extra Large, or open the app. Low Power Mode slows widget updates.

**Colors are missing.** Tinted and clear widget styles remove color. Direction is still shown by plus and minus signs.

## Sync and alerts

**Devices do not match.** Choose the same iCloud Drive folder on each, and confirm iCloud Drive is on. Keep both apps open for a minute. The newest change to the watchlist or to preferences wins.

**No alerts on iPhone.** Allow notifications for MarketWire, and turn on Background App Refresh in Settings > General. Swiping the app away in the app switcher stops background refreshes. For dependable alerts use the Mac or the relay.

**Alerts arrive twice.** Both devices have notifications on. Turn one off in the Alerts tab.
