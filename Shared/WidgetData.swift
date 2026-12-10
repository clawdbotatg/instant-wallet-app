// What the home screen widgets know, and where they get it. Used by the widgets and by the app.
//   - which wallet: the site tells the app (WebView.swift, `wallet`), kept in a keychain item both can read
//   - coins and dollars: the site's /api/portfolio, the same read the wallet page makes
//   - the graph: the site's /api/price/history (past prices; no wallet address is sent)
// The total's graph is today's coins at past prices. It is not a record of past balances.
import Foundation
import Security
import UIKit

let WIDGET_GROUP = "XX7QP5899Z.io.instantwallet.shared"     // team id + a name; change the team, change this
let WIDGET_SITE = "https://instantwallet.io"

struct WidgetWallet: Codable, Equatable {
    var address: String
    var name: String?

    var short: String { address.count > 12 ? "\(address.prefix(6))…\(address.suffix(4))" : address }
}

/// One coin, summed over every network it is held on.
struct Coin: Codable, Hashable, Identifiable {
    var id: String            // the symbol, upper case
    var symbol: String
    var name: String
    var amount: Double
    var price: Double?
    var usd: Double
    var logo: String?
    var key: String           // "<chain>:<token|eth>" of the biggest holding, for /api/price/history
    var stable: Bool
}

struct Snapshot: Codable {
    var address: String
    var at: Date
    var total: Double
    var coins: [Coin]
}

enum Span: String, Codable, CaseIterable {
    case day = "1d", week = "7d", month = "30d"
    var label: String { self == .day ? "1D" : self == .week ? "1W" : "1M" }
    var words: String { self == .day ? "today" : self == .week ? "this week" : "this month" }
}

typealias History = [String: [[Double]]]      // coin key -> [[seconds, dollars]], oldest first

enum WidgetStore {
    // each side's own cache (the last read, the last graph): only the widgets need theirs
    static var box: UserDefaults { .standard }

    static func get<T: Decodable>(_ key: String, _ type: T.Type) -> T? {
        box.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    static func set<T: Encodable>(_ key: String, _ value: T?) {
        if let value, let d = try? JSONEncoder().encode(value) { box.set(d, forKey: key) } else { box.removeObject(forKey: key) }
    }

    // The one thing the app hands the widgets: whose wallet this is. It rides in a keychain item both can read
    // (keychain-access-groups in both entitlements files). Not an app group: that needs a click on Apple's site,
    // a keychain group doesn't. Readable while the phone is locked (a widget draws then too), never synced.
    private static func item(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "io.instantwallet.widgets",
         kSecAttrAccount as String: account, kSecAttrAccessGroup as String: WIDGET_GROUP]
    }

    private static func shared<T: Decodable>(_ account: String, _ type: T.Type) -> T? {
        var q = item(account)
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    private static func share<T: Encodable>(_ account: String, _ value: T?) {
        SecItemDelete(item(account) as CFDictionary)
        guard let value, let d = try? JSONEncoder().encode(value) else { return }
        var q = item(account)
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static var wallet: WidgetWallet? {
        get { shared("wallet", WidgetWallet.self) }
        set { share("wallet", newValue) }
    }

    /// When the app was last left. A read older than this is asked again (you may have just sent money);
    /// a newer one is good for FRESH, so several widgets share one read.
    static var left: Date {
        get { shared("left", Date.self) ?? .distantPast }
        set { share("left", newValue) }
    }

    /// The last good read of this wallet, shown when a new one fails.
    static func snapshot(_ address: String) -> Snapshot? {
        get("snapshot", Snapshot.self).flatMap { $0.address.lowercased() == address.lowercased() ? $0 : nil }
    }
}

/// How long a read is good for. Every widget on the home screen asks at about the same time: one read serves them all.
let FRESH: TimeInterval = 10 * 60

/// One ask at a time per thing: widgets that want the same read while it is in the air wait for it.
actor OneAsk {
    static let shared = OneAsk()
    private var flying: [String: Task<Data?, Never>] = [:]

    func run(_ key: String, _ work: @escaping @Sendable () async -> Data?) async -> Data? {
        if let t = flying[key] { return await t.value }
        let t = Task { await work() }
        flying[key] = t
        let v = await t.value
        flying[key] = nil
        return v
    }
}

enum WidgetData {
    private struct Portfolio: Decodable {
        struct Asset: Decodable {
            var chainId: Int
            var asset: String
            var symbol: String
            var name: String
            var formatted: String
            var price: Double?
            var usd: Double?
            var logo: String?
        }
        var assets: [Asset]
        var late: [Int]?
        var totalUsd: Double?
    }

    private static let net: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 12
        return URLSession(configuration: c)
    }()

    private static func json<T: Decodable>(_ path: String, _ query: [String: String], _ type: T.Type) async -> T? {
        var u = URLComponents(string: WIDGET_SITE + path)!
        u.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = u.url, let (d, r) = try? await net.data(from: url), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    /// The wallet's coins now: the 40 biggest (the widgets draw 5), and the total of all of them.
    /// A read younger than FRESH, made since the app was last left, is used again with no ask.
    /// A network that didn't answer only matters when the total fell by a tenth (or there is no read yet):
    /// then it is asked once more, and if it still doesn't answer the last good read is kept.
    static func snapshot(_ address: String) async -> Snapshot? {
        let old = WidgetStore.snapshot(address)
        if let old, Date().timeIntervalSince(old.at) < FRESH, old.at > WidgetStore.left { return old }
        let d = await OneAsk.shared.run("snapshot:\(address)") {
            let q = ["address": address, "top": "40"]
            // the total of a read, and whether it fell by a tenth with a network missing (that drop is the network)
            func total(_ p: Portfolio) -> Double { p.totalUsd ?? p.assets.reduce(0) { $0 + ($1.usd ?? 0) } }
            func short(_ p: Portfolio) -> Bool {
                guard p.late?.isEmpty == false else { return false }
                guard let old, Date().timeIntervalSince(old.at) < 6 * 3600 else { return old == nil }
                return total(p) < old.total * 0.9
            }
            guard var p = await json("/api/portfolio", q, Portfolio.self) else { return nil }
            if short(p) {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                p = await json("/api/portfolio", q, Portfolio.self) ?? p
                if short(p), old != nil { return nil }
            }
            let coins = merge(p.assets)
            let total = total(p)
            return try? JSONEncoder().encode(Snapshot(address: address, at: Date(), total: total, coins: coins))
        }
        guard let d, let snap = try? JSONDecoder().decode(Snapshot.self, from: d) else { return old }
        WidgetStore.set("snapshot", snap)
        return snap
    }

    /// One row per coin: the same symbol at the same price (2%) on several networks is one coin.
    /// A same-named coin at another price is a different coin (often a fake) and keeps its own row.
    private static func merge(_ assets: [Portfolio.Asset]) -> [Coin] {
        var out: [Coin] = []
        for a in assets.sorted(by: { ($0.usd ?? 0) > ($1.usd ?? 0) }) {
            guard let usd = a.usd, usd >= 0.01, let amount = Double(a.formatted) else { continue }
            let sym = a.symbol.uppercased()
            if let i = out.firstIndex(where: { $0.symbol.uppercased() == sym && near($0.price, a.price) }) {
                out[i].amount += amount
                out[i].usd += usd
                continue
            }
            let native = a.asset.lowercased() == "0x0000000000000000000000000000000000000000"
            let taken = out.contains { $0.id == sym }
            out.append(Coin(id: taken ? "\(sym)@\(a.chainId):\(a.asset.lowercased())" : sym, symbol: a.symbol, name: a.name, amount: amount,
                            price: a.price, usd: usd, logo: a.logo, key: "\(a.chainId):\(native ? "eth" : a.asset.lowercased())",
                            stable: sym.range(of: "^(USDC|USDT|DAI|USDBC|USDS|PYUSD|XDAI)$", options: .regularExpression) != nil))
        }
        return out.sorted { $0.usd > $1.usd }
    }

    private static func near(_ a: Double?, _ b: Double?) -> Bool {
        guard let a, let b, a > 0, b > 0 else { return false }
        return abs(a - b) / max(a, b) < 0.02
    }

    private struct Past: Codable {
        var coins: History
        var at: Date?
        var keys: [String]?
    }

    /// Past prices of these coins (12 at most; a stable coin is a flat line and isn't asked).
    /// The last answer for this span is used again while it is younger than FRESH and for the same coins,
    /// and when a new ask fails.
    static func history(_ coins: [Coin], _ span: Span) async -> History {
        let keys = Array(Set(coins.filter { !$0.stable }.prefix(12).map(\.key))).sorted()
        guard !keys.isEmpty else { return [:] }
        let name = "history.\(span.rawValue)"
        let saved = WidgetStore.get(name, Past.self)
        if let saved, saved.keys == keys, let at = saved.at, Date().timeIntervalSince(at) < FRESH { return saved.coins }
        let d = await OneAsk.shared.run("\(name):\(keys.joined(separator: ","))") {
            guard let p = await json("/api/price/history", ["range": span.rawValue, "coins": keys.joined(separator: ",")], Past.self), !p.coins.isEmpty else { return nil }
            return try? JSONEncoder().encode(Past(coins: p.coins, at: Date(), keys: keys))
        }
        guard let d, let p = try? JSONDecoder().decode(Past.self, from: d) else { return saved?.coins ?? [:] }
        WidgetStore.set(name, p)
        return p.coins
    }

    /// A coin's picture, small. Kept on the phone for 30 days, so a refresh downloads none.
    /// nil when there is none or it can't be read (the row draws a letter).
    static func logo(_ path: String?) async -> Data? {
        guard let path, let url = URL(string: path.hasPrefix("/") ? WIDGET_SITE + path : path), url.scheme == "https" else { return nil }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("coin-pictures")
        let name = url.absoluteString.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }    // FNV-1a
        let file = dir.appendingPathComponent("\(name).png")
        if let made = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
           Date().timeIntervalSince(made) < 30 * 86_400, let d = try? Data(contentsOf: file) { return d }
        return await OneAsk.shared.run("logo:\(name)") {
            guard let (d, _) = try? await net.data(from: url), let img = UIImage(data: d) else { return nil }
            let side: CGFloat = 72
            let f = UIGraphicsImageRendererFormat()
            f.scale = 1
            let png = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).image { _ in
                img.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
            }.pngData()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? png?.write(to: file)
            return png
        }
    }
}

// ---- what a widget draws

struct CardRow: Identifiable {
    var id: String
    var symbol: String
    var value: String
    var change: Double?
    var points: [Double]
    var logo: Data?
}

struct Card {
    enum State { case ok, noWallet, noData }
    var state = State.ok
    var title = "Instant Wallet"
    var value = ""
    var sub: String?              // one coin: how much of it is yours
    var change: Double?           // over the span, 0.012 = +1.2%
    var span = Span.day
    var points: [Double] = []
    var low: String?
    var high: String?
    var rows: [CardRow] = []
    var logo: Data?
    var at = Date()

    /// What the widget gallery shows before there is a wallet.
    static let sample: Card = {
        var wave: [Double] = []
        for i in 0..<40 {
            let x = Double(i)
            let slow: Double = 60 * sin(x / 5)
            let fast: Double = 25 * sin(x * 1.7)
            wave.append(1200 + slow + x * 3 + fast)
        }
        let flat = [Double](repeating: 1, count: 12)
        return Card(value: "$1,335.20", change: 0.0312, points: wave, low: "$1,192", high: "$1,352", rows: [
            CardRow(id: "ETH", symbol: "ETH", value: "$812.40", change: 0.041, points: wave),
            CardRow(id: "USDC", symbol: "USDC", value: "$400.00", change: 0, points: flat),
            CardRow(id: "DEGEN", symbol: "DEGEN", value: "$122.80", change: -0.023, points: wave.reversed()),
        ])
    }()
}

enum Money {
    static func usd(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.currencySymbol = "$"
        f.locale = Locale(identifier: "en_US")
        let a = abs(v)
        if a >= 100_000 { f.maximumFractionDigits = 0 }
        else if a >= 1 || a == 0 { f.minimumFractionDigits = 2; f.maximumFractionDigits = 2 }
        else { f.usesSignificantDigits = true; f.maximumSignificantDigits = 4; f.minimumSignificantDigits = 2 }
        return f.string(from: NSNumber(value: v)) ?? "$\(v)"
    }

    static func amount(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.usesSignificantDigits = true
        f.maximumSignificantDigits = v >= 1000 ? 6 : 4
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }

    static func percent(_ v: Double) -> String {
        let p = abs(v * 100)
        return String(format: p >= 100 ? "%.0f%%" : p >= 10 ? "%.1f%%" : "%.2f%%", p)
    }
}

enum Cards {
    static let hidden = "••••"

    /// A coin's past prices, ending at its price now.
    private static func prices(_ c: Coin, _ h: History) -> [[Double]] {
        guard let now = c.price else { return [] }
        if c.stable { return [] }
        return (h[c.key] ?? []).filter { $0.count == 2 } + [[Date().timeIntervalSince1970, now]]
    }

    /// The price at `t`: the last point at or before it.
    private static func at(_ s: [[Double]], _ t: Double) -> Double? {
        var v = s.first?[1]
        for p in s { if p[0] <= t { v = p[1] } else { break } }
        return v
    }

    private static func change(_ pts: [Double]) -> Double? {
        guard let a = pts.first, let b = pts.last, a > 0, pts.count > 1 else { return nil }
        return b / a - 1
    }

    /// `coin` nil: the whole wallet. `hide`: no amounts of yours (prices, the graph and percents stay).
    static func make(_ wallet: WidgetWallet?, coin: String?, span: Span, hide: Bool, logos: Bool) async -> Card {
        guard let wallet else { return Card(state: .noWallet) }
        guard let snap = await WidgetData.snapshot(wallet.address) else { return Card(state: .noData) }
        let h = await WidgetData.history(snap.coins, span)
        var card = Card(span: span, at: snap.at)

        if let coin, let c = snap.coins.first(where: { $0.id == coin }) {
            let pts = prices(c, h).map { $0[1] }
            card.title = c.symbol
            card.value = c.price.map(Money.usd) ?? "–"
            card.sub = hide ? nil : "\(Money.amount(c.amount)) \(c.symbol) · \(Money.usd(c.usd))"
            card.points = pts
            card.change = c.stable ? 0 : change(pts)
            card.logo = logos ? await WidgetData.logo(c.logo) : nil
            if let lo = pts.min(), let hi = pts.max() { card.low = Money.usd(lo); card.high = Money.usd(hi) }
            return card
        }

        // the whole wallet: each coin's amount now, at its price then; a coin with no history counts at today's dollars
        let series = snap.coins.map { prices($0, h) }
        let grid = (series.max { $0.count < $1.count } ?? []).map { $0[0] }
        let rest = max(snap.total - snap.coins.reduce(0) { $0 + $1.usd }, 0)     // the small coins not in the list
        var totals: [Double] = []
        for t in grid {
            var sum = rest
            for (c, s) in zip(snap.coins, series) {
                if let p = at(s, t) { sum += p * c.amount } else { sum += c.usd }
            }
            totals.append(sum)
        }
        card.value = hide ? hidden : Money.usd(snap.total)
        card.points = totals
        card.change = change(totals)
        if !hide, let lo = totals.min(), let hi = totals.max() { card.low = Money.usd(lo); card.high = Money.usd(hi) }
        for (c, s) in zip(snap.coins, series).prefix(5) {
            let pts = s.map { $0[1] }
            card.rows.append(CardRow(id: c.id, symbol: c.symbol, value: hide ? (c.price.map(Money.usd) ?? "") : Money.usd(c.usd),
                                     change: c.stable ? 0 : change(pts), points: pts, logo: logos ? await WidgetData.logo(c.logo) : nil))
        }
        return card
    }
}
