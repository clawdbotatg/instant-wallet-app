// Instant Wallet — the iOS app that IS the website. Same page, same passkeys:
// the passkey's RP ID is the page's hostname, so the app and Safari share them
// (iCloud Keychain). That needs the site's apple-app-site-association naming
// this app AND InstantWallet.entitlements naming the site.
//
// Not shared with Safari: localStorage. A wallet made in Safari shows up here
// only through its passkey.
import SwiftUI
import WidgetKit

let SITE = URL(string: "https://instantwallet.io/")!

final class Nav: ObservableObject {
    // loading: the page isn't up · waiting: it is, the balance isn't · ready: the wallet shows
    enum Phase { case loading, waiting, ready, offline }
    @Published var url = SITE
    @Published var phase = Phase.loading
    @Published var retries = 0               // bumped by Try again; WebView reloads on change
    @Published var open: String?             // a widget was tapped: the screen to show (WebView hands it to the page)

    #if DEBUG
    // a widget's tap without a home screen: -startPath /atg.eth -widgetOpen receive (the tap comes 8 s after launch)
    init() {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "-startPath"), a.count > i + 1, let u = URL(string: a[i + 1], relativeTo: SITE) { url = u.absoluteURL }
        if let i = a.firstIndex(of: "-widgetOpen"), a.count > i + 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { self.open = a[i + 1] }
        }
    }
    #endif
}

@main
struct InstantWalletApp: App {
    @StateObject private var nav = Nav()
    @StateObject private var drive = Drive.shared        // the wedgie, through its WEDGIE drive (Drive.swift)
    @Environment(\.scenePhase) private var phase

    private func driveOn() {
        if phase == .active && nav.phase == .ready { drive.start() } else { drive.stop() }
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let i = CommandLine.arguments.firstIndex(of: "-widgetShots"), CommandLine.arguments.count > i + 1 {
                WidgetShots(address: CommandLine.arguments[i + 1])
            } else { wallet }
            #else
            wallet
            #endif
        }
    }

    private var wallet: some View {
            ZStack {
                WebView(nav: nav)
                    .ignoresSafeArea()           // viewport-fit=cover: the page owns the notch + home bar
                if nav.phase != .ready { Splash(nav: nav).transition(.opacity) }
            }
                .animation(.easeOut(duration: 0.2), value: nav.phase)
                .sheet(isPresented: $drive.showPanel) { DrivePanel().environmentObject(drive) }
                // iOS has no plug-in notice: look at the drive every second while the app is in front
                // only once the wallet shows: the app's start never waits on the drive
                .onChange(of: phase, initial: true) { _, _ in
                    driveOn()
                    // leaving the app: the widgets read the balance again (a send just changed it)
                    if phase == .background {
                        WidgetStore.left = Date()
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                }
                .onChange(of: nav.phase) { _, _ in driveOn() }
                .background(Color("Background"))
                .preferredColorScheme(.light)
                // a site link (claim card, camera QR) opens here instead of Safari
                // and a tap on a widget opens its screen: instantwallet://open/receive (send, swap)
                .onOpenURL { u in
                    if u.scheme == "instantwallet", u.host == "open", ["receive", "send", "swap"].contains(u.lastPathComponent) {
                        nav.open = u.lastPathComponent
                    } else if u.host == SITE.host { nav.url = u }
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { a in
                    if let u = a.webpageURL, u.host == SITE.host { nav.url = u }
                }
    }
}

// The logo until the wallet has its balance, so the page never shows "…".
// Faded and breathing while the page loads (the launch screen is the same faded
// logo), solid and pulsing while the balance loads. No minimum time: it goes the
// moment the site says ready. No connection → Try again instead of a blank screen.
struct Splash: View {
    @ObservedObject var nav: Nav

    var body: some View {
        ZStack {
            Color("Background")
            TimelineView(.animation(paused: nav.phase == .offline)) { t in
                let wave = (1 - cos(t.date.timeIntervalSinceReferenceDate * .pi)) / 2   // 0…1, every 2 s
                Image("Mark")
                    .opacity(nav.phase == .loading ? 0.3 + 0.3 * wave : 1)
                    .scaleEffect(nav.phase == .waiting ? 1 + 0.05 * wave : 1)
            }
            if nav.phase == .offline {
                VStack(spacing: 14) {
                    Text("No connection").font(.headline).foregroundStyle(.black)
                    Button("Try again") { nav.phase = .loading; nav.retries += 1 }
                        .buttonStyle(.borderedProminent).tint(.black)
                }
                    .offset(y: 150)              // under the logo, so the logo never moves
            }
        }
            .ignoresSafeArea()
    }
}
