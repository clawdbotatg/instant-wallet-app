// Pictures of every widget in every size, with a real wallet's numbers, without a home screen:
//   xcrun simctl launch booted io.instantwallet -widgetShots 0x<address>
// writes PNGs to the app's Documents/shots, then a file named done. Debug builds only.
#if DEBUG
import SwiftUI

struct WidgetShots: View {
    let address: String
    @State private var said = "Drawing…"

    // an iPhone 17 Pro's widget sizes, in points
    private static let sizes: [(String, WidgetSize, CGSize)] = [
        ("small", .small, CGSize(width: 170, height: 170)),
        ("medium", .medium, CGSize(width: 364, height: 170)),
        ("large", .large, CGSize(width: 364, height: 382)),
    ]

    // the smallest phone iOS 17 runs on (iPhone SE): everything must still fit
    private static let smallPhone: [(String, WidgetSize, CGSize)] = [
        ("se-small", .small, CGSize(width: 148, height: 148)),
        ("se-medium", .medium, CGSize(width: 321, height: 148)),
        ("se-large", .large, CGSize(width: 321, height: 324)),
    ]

    var body: some View {
        Text(said).task { await run() }
    }

    @MainActor
    private func save<V: View>(_ name: String, _ size: CGSize, dark: Bool, pad: CGFloat = 16, _ view: V) {
        let v = view
            .padding(pad)
            .frame(width: size.width, height: size.height)
            .background(Backdrop())
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .environment(\.colorScheme, dark ? .dark : .light)
        let r = ImageRenderer(content: v)
        r.scale = 3
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? r.uiImage?.pngData()?.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    @MainActor
    private func run() async {
        let wallet = WidgetWallet(address: address, name: CommandLine.arguments.last.flatMap { $0.contains(".") ? $0 : nil })
        // timed: the first read asks the site, the second (another widget, a moment later) must not
        WidgetStore.left = Date()
        let t0 = Date()
        let first = await Cards.make(wallet, coin: nil, span: .day, hide: false, logos: true)
        let t1 = Date()
        _ = await Cards.make(wallet, coin: nil, span: .day, hide: false, logos: true)
        let times = String(format: "first %.2fs, again %.3fs", t1.timeIntervalSince(t0), Date().timeIntervalSince(t1))
        let coin = first.rows.first { $0.id != "USDC" }?.id
        var cards: [(String, Card)] = [("total-1d", first)]
        cards.append(("total-1w", await Cards.make(wallet, coin: nil, span: .week, hide: false, logos: true)))
        cards.append(("total-1m-hidden", await Cards.make(wallet, coin: nil, span: .month, hide: true, logos: true)))
        if let coin {
            cards.append(("coin-1d", await Cards.make(wallet, coin: coin, span: .day, hide: false, logos: true)))
            cards.append(("coin-1m", await Cards.make(wallet, coin: coin, span: .month, hide: false, logos: true)))
        }
        cards.append(("none", Card(state: .noWallet)))
        for dark in [false, true] {
            for (name, card) in cards {
                for (s, size, box) in Self.sizes { save("balance-\(name)-\(s)", box, dark: dark, CardView(card: card, size: size)) }
            }
            for (s, size, box) in Self.sizes { save("receive-\(s)", box, dark: dark, ReceiveView(wallet: wallet, size: size)) }
            for (s, size, box) in Self.sizes.prefix(2) { save("buttons-\(s)", box, dark: dark, ButtonsView(size: size)) }
            for (name, card) in cards.prefix(4) where name != "total-1w" {
                for (s, size, box) in Self.smallPhone { save("balance-\(name)-\(s)", box, dark: dark, CardView(card: card, size: size)) }
            }
            for (s, size, box) in Self.smallPhone { save("receive-\(s)", box, dark: dark, ReceiveView(wallet: wallet, size: size)) }
            for (s, size, box) in Self.smallPhone.prefix(2) { save("buttons-\(s)", box, dark: dark, ButtonsView(size: size)) }
            save("lock-box", CGSize(width: 172, height: 76), dark: true, pad: 8, CardView(card: first, size: .lockBox).foregroundStyle(.white))
        }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("shots")
        // the hand-off the real widgets depend on: written here, read back (on a simulator they then show this wallet)
        WidgetStore.wallet = wallet
        let kept = WidgetStore.wallet == wallet ? "keychain ok" : "KEYCHAIN FAILED"
        try? Data("\(first.value) \(kept), \(times)".utf8).write(to: dir.appendingPathComponent("done"))
        said = "Done"
    }
}
#endif
