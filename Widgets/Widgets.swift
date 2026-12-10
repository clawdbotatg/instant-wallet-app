// The home screen widgets. Two of them:
//   Balance — the whole wallet or one coin, with a graph. Small, medium, large, and the lock screen.
//             Long-press → Edit: which coin, how far back the graph goes, hide my amounts.
//   Receive — your address as a QR code. Small, medium, large. A tap opens Receive.
//   Buttons — Send, Receive, Swap: each opens that screen. Small is Send alone (a small widget is one button).
// A widget only shows things and opens the app. It can't sign, and it holds no key.
// What they draw and where the numbers come from: Shared/.
import AppIntents
import SwiftUI
import WidgetKit

@main
struct InstantWidgets: WidgetBundle {
    var body: some Widget {
        BalanceWidget()
        ReceiveWidget()
        ButtonsWidget()
    }
}

// ---- Balance: what you can set

struct CoinChoice: AppEntity {
    static let all = CoinChoice(id: "all", name: "My whole wallet")
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Coin"
    static var defaultQuery = CoinChoices()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

/// The whole wallet, then the coins it held at the last read.
struct CoinChoices: EntityQuery {
    private func held() -> [CoinChoice] {
        guard let w = WidgetStore.wallet, let s = WidgetStore.snapshot(w.address) else { return [] }
        return s.coins.prefix(30).map { CoinChoice(id: $0.id, name: $0.symbol) }
    }
    func entities(for ids: [String]) async throws -> [CoinChoice] {
        let known = [CoinChoice.all] + held()
        return ids.map { id in known.first { $0.id == id } ?? CoinChoice(id: id, name: id) }
    }
    func suggestedEntities() async throws -> [CoinChoice] { [CoinChoice.all] + held() }
    func defaultResult() async -> CoinChoice? { CoinChoice.all }
}

enum SpanChoice: String, AppEnum {
    case day, week, month
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Graph"
    static var caseDisplayRepresentations: [SpanChoice: DisplayRepresentation] = [.day: "1 day", .week: "1 week", .month: "1 month"]
    var span: Span { self == .day ? .day : self == .week ? .week : .month }
}

struct BalanceSettings: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Balance"
    static var description = IntentDescription("Your wallet or one coin, with a graph.")
    @Parameter(title: "Show") var coin: CoinChoice?
    @Parameter(title: "Graph", default: .day) var span: SpanChoice
    @Parameter(title: "Hide my amounts", default: false) var hide: Bool
}

struct BalanceEntry: TimelineEntry {
    let date: Date
    let card: Card
}

struct BalanceTimeline: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> BalanceEntry { BalanceEntry(date: Date(), card: .sample) }

    private func card(_ s: BalanceSettings, _ context: Context) async -> Card {
        let coin = s.coin.flatMap { $0.id == "all" ? nil : $0.id }
        // coin pictures only where they are drawn
        let logos = context.family == .systemMedium || context.family == .systemLarge || coin != nil
        return await Cards.make(WidgetStore.wallet, coin: coin, span: s.span.span, hide: s.hide, logos: logos)
    }

    func snapshot(for s: BalanceSettings, in context: Context) async -> BalanceEntry {
        if context.isPreview && WidgetStore.wallet == nil { return placeholder(in: context) }
        return BalanceEntry(date: Date(), card: await card(s, context))
    }

    func timeline(for s: BalanceSettings, in context: Context) async -> Timeline<BalanceEntry> {
        // Every 30 minutes at most (iOS gives less to a widget you rarely see). Each read costs us about 30 node
        // calls, for every person with a widget, all day: 15 minutes was twice the bill for a graph that looks the same.
        Timeline(entries: [BalanceEntry(date: Date(), card: await card(s, context))], policy: .after(Date().addingTimeInterval(30 * 60)))
    }
}

extension WidgetFamily {
    var size: WidgetSize {
        switch self {
        case .systemMedium: return .medium
        case .systemLarge, .systemExtraLarge: return .large
        case .accessoryInline: return .lockLine
        case .accessoryRectangular, .accessoryCircular: return .lockBox
        default: return .small
        }
    }
}

struct BalanceWidgetView: View {
    let entry: BalanceEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        CardView(card: entry.card, size: family.size)
            .containerBackground(for: .widget) { Backdrop() }
            .widgetURL(URL(string: WIDGET_SITE + "/"))
    }
}

struct BalanceWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "balance", intent: BalanceSettings.self, provider: BalanceTimeline()) { BalanceWidgetView(entry: $0) }
            .configurationDisplayName("Balance")
            .description("Your wallet or one coin, with a graph.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
    }
}

// ---- Receive

struct ReceiveEntry: TimelineEntry {
    let date: Date
    let wallet: WidgetWallet?
}

struct ReceiveTimeline: TimelineProvider {
    // the gallery's example code is the site's address, never a wallet's
    private let example = WidgetWallet(address: WIDGET_SITE, name: nil)
    func placeholder(in context: Context) -> ReceiveEntry { ReceiveEntry(date: Date(), wallet: example) }
    func getSnapshot(in context: Context, completion: @escaping (ReceiveEntry) -> Void) {
        completion(ReceiveEntry(date: Date(), wallet: WidgetStore.wallet ?? (context.isPreview ? example : nil)))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ReceiveEntry>) -> Void) {
        // the app reloads this when the wallet changes (WebView.swift); nothing else moves it
        completion(Timeline(entries: [ReceiveEntry(date: Date(), wallet: WidgetStore.wallet)], policy: .never))
    }
}

struct ReceiveWidgetView: View {
    let entry: ReceiveEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        ReceiveView(wallet: entry.wallet, size: family.size)
            .containerBackground(for: .widget) { Backdrop() }
            .widgetURL(openURL("receive"))
    }
}

struct ReceiveWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "receive", provider: ReceiveTimeline()) { ReceiveWidgetView(entry: $0) }
            .configurationDisplayName("Receive")
            .description("Your address as a QR code. Someone scans your phone to pay you.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// ---- Buttons

struct ButtonsEntry: TimelineEntry { let date: Date }

struct ButtonsTimeline: TimelineProvider {
    func placeholder(in context: Context) -> ButtonsEntry { ButtonsEntry(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (ButtonsEntry) -> Void) { completion(ButtonsEntry(date: Date())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ButtonsEntry>) -> Void) {
        completion(Timeline(entries: [ButtonsEntry(date: Date())], policy: .never))     // nothing on it changes
    }
}

struct ButtonsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        ButtonsView(size: family.size)
            .containerBackground(for: .widget) { Backdrop() }
            .widgetURL(openURL("send"))
    }
}

struct ButtonsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "buttons", provider: ButtonsTimeline()) { _ in ButtonsWidgetView() }
            .configurationDisplayName("Buttons")
            .description("Send, Receive and Swap, one tap from your home screen.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
