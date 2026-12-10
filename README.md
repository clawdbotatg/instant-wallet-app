# Instant Wallet app

The iOS app for [Instant Wallet](https://instantwallet.io). It's the website in a native web view, nothing more.
The website lives in [clawdbotatg/instant-wallet](https://github.com/clawdbotatg/instant-wallet). Ship changes there.

- **Passkeys** work because the site serves `/.well-known/apple-app-site-association` naming
  `XX7QP5899Z.io.instantwallet` (`web/app/.well-known/…/route.ts` in the site repo), and
  `InstantWallet.entitlements` names the site. Both are required.
- **Site links** (claim cards, camera QR) open in the app (applinks).
- **Camera** for the QR scanner is granted to the site once.
- Not shared with Safari: localStorage. The passkey is shared (iCloud Keychain).

## Build

```
brew install xcodegen
xcodegen generate
open InstantWallet.xcodeproj      # pick your iPhone, Run
```

Team XX7QP5899Z, bundle id `io.instantwallet`. If you change either, change the site's AASA too.

If passkeys say "Cancelled" (NotAllowedError) on an Xcode build: the phone hasn't approved the app for the site.
The `?mode=developer` entries make Xcode builds check the site directly. Turn on Settings → Developer →
Associated Domains Development, then delete and reinstall the app. TestFlight/App Store builds ignore those entries.

## Wedgie

A wedgie plugs into the iPhone over USB-C as a drive (WEDGIE). `Drive.swift` reads and writes it,
`DrivePanel.swift` is the screen (pick the drive once, let this phone in), and `window.wedgieDrive` gives the
site access (`WebView.swift`). The why and the gotchas: instant-wallet `docs/WEDGIE-PHONE.md`.

## NFC

`window.wedgieNfc.write(url)` writes a claim link to an NFC card (`Nfc.swift`); the site's Settings → Share to a card
uses it. Needs the NFC Tag Reading capability on `io.instantwallet` in the Apple developer portal, or signing fails.
Never locks a tag.

## Pull to refresh

Pulling down sends the page an `instantwallet:refresh` event. The site reloads the balance and shows a spinner beside it.

## Widgets

Two home screen widgets (`Widgets/Widgets.swift`; what they draw and where the numbers come from: `Shared/`).

- **Balance**: your whole wallet or one coin, with a graph. Small, medium, large, and the lock screen.
  Long-press → Edit: which coin, 1 day / 1 week / 1 month, hide my amounts.
- **Receive**: your address as a QR code. Small, medium, large. A tap opens Receive.
- **Buttons**: Send, Receive, Swap. Medium; small is Send alone.

A tap on a widget opens the app at `instantwallet://open/<receive|send|swap>` (no URL scheme is registered: only our
own widgets can send it). The app hands the name to the page as an `instantwallet:open` event once the wallet is up.

The site tells the app which wallet is this phone's (`window.webkit.messageHandlers.wallet`); it's kept in a
keychain item both can read (`keychain-access-groups` in both entitlements files; not an app group, which needs a click on Apple's site). Numbers come from the site's `/api/portfolio`
and `/api/price/history`. A widget asks every 30 minutes at most (each read costs us about 30 node calls). It asks for the 40 biggest
coins only, every widget on the screen shares one read for 10 minutes, and coin pictures are kept on the phone.
Leaving the app makes them read again. A widget can't sign and holds no key.
The whole wallet's graph is today's coins at past prices, not a record of past balances.

An Xcode build on a phone may sign the widget with the team's wildcard profile, whose id prefix isn't the team id:
the widget then can't read the keychain item and says "Open Instant Wallet". TestFlight and App Store builds are fine.

Pictures of every size without a home screen (Debug build, simulator):

```
xcrun simctl launch booted io.instantwallet -widgetShots 0x<address>     # PNGs in the app's Documents/shots
```
