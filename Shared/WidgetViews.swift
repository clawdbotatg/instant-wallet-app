// How the widgets look. Plain views with no WidgetKit timeline in them, so the app can draw
// the same thing (the -widgetShots run in App.swift makes pictures of every size).
import SwiftUI
import WidgetKit
import CoreImage.CIFilterBuiltins

enum WidgetSize { case small, medium, large, lockLine, lockBox }

/// The site's colors (globals.css): paper, ink, mint for up, coral for down.
struct Tone {
    let dark: Bool
    var ink: Color { dark ? Color(red: 0.95, green: 0.94, blue: 0.93) : Color(red: 0.10, green: 0.11, blue: 0.10) }
    var muted: Color { dark ? Color(red: 0.60, green: 0.60, blue: 0.58) : Color(red: 0.42, green: 0.43, blue: 0.42) }
    var up: Color { dark ? Color(red: 0.20, green: 0.82, blue: 0.38) : Color(red: 0.09, green: 0.62, blue: 0.24) }
    var down: Color { dark ? Color(red: 0.96, green: 0.36, blue: 0.33) : Color(red: 0.89, green: 0.19, blue: 0.17) }
    var top: Color { dark ? Color(red: 0.14, green: 0.14, blue: 0.14) : .white }
    var bottom: Color { dark ? Color(red: 0.07, green: 0.07, blue: 0.07) : Color(red: 0.93, green: 0.93, blue: 0.92) }
    func move(_ change: Double?) -> Color { (change ?? 0) < 0 ? down : up }
}

struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = Tone(dark: scheme == .dark)
        LinearGradient(colors: [t.top, t.bottom], startPoint: .top, endPoint: .bottom)
    }
}

/// The graph: a line, a soft fill under it, a dashed line at where it started, a dot at now.
struct Spark: View {
    let points: [Double]
    let color: Color
    var width: CGFloat = 2
    var extras = true

    var body: some View {
        GeometryReader { g in
            let lo = points.min() ?? 0, hi = points.max() ?? 1
            let span = hi - lo > 0 ? hi - lo : 1
            let pad = width + 2
            let w = max(g.size.width - pad * 2, 1), h = max(g.size.height - pad * 2, 1)
            let pts: [CGPoint] = points.enumerated().map { i, v in
                CGPoint(x: pad + w * CGFloat(i) / CGFloat(max(points.count - 1, 1)),
                        y: pad + h * (hi - lo > 0 ? CGFloat(1 - (v - lo) / span) : 0.5))
            }
            if pts.count > 1 {
                let line = Path { p in p.addLines(pts) }
                if extras {
                    Path { p in
                        p.addLines(pts)
                        p.addLine(to: CGPoint(x: pts.last!.x, y: g.size.height))
                        p.addLine(to: CGPoint(x: pts[0].x, y: g.size.height))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.26), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: pts[0].y))
                        p.addLine(to: CGPoint(x: g.size.width, y: pts[0].y))
                    }
                    .stroke(color.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
                line.stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                    .widgetAccentable()
                if extras {
                    Circle().fill(color).frame(width: width * 3, height: width * 3).position(pts.last!)
                        .widgetAccentable()
                }
            }
        }
    }
}

struct Change: View {
    let change: Double?
    let tone: Tone
    var size: CGFloat = 13

    var body: some View {
        if let change {
            HStack(spacing: 2) {
                Image(systemName: change < 0 ? "arrowtriangle.down.fill" : "arrowtriangle.up.fill").font(.system(size: size * 0.6))
                Text(Money.percent(change)).font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            .foregroundStyle(tone.move(change))
            .lineLimit(1)
        }
    }
}

struct CoinDot: View {
    let logo: Data?
    let symbol: String
    let tone: Tone
    var side: CGFloat = 20

    var body: some View {
        if let logo, let img = UIImage(data: logo) {
            Image(uiImage: img).resizable().frame(width: side, height: side).clipShape(Circle())
        } else {
            Circle().fill(tone.muted.opacity(0.25)).frame(width: side, height: side)
                .overlay(Text(symbol.prefix(1)).font(.system(size: side * 0.55, weight: .bold, design: .rounded)).foregroundStyle(tone.ink))
        }
    }
}

/// The balance widget: the whole wallet or one coin, in every size.
struct CardView: View {
    let card: Card
    let size: WidgetSize
    @Environment(\.colorScheme) private var scheme
    private var tone: Tone { Tone(dark: scheme == .dark) }
    private var color: Color { tone.move(card.change) }

    var body: some View {
        switch card.state {
        case .noWallet: note("Open Instant Wallet", "Your balance shows here once you have a wallet.")
        case .noData: note("No connection", "Your balance shows here when it's back.")
        case .ok:
            switch size {
            case .small: small
            case .medium: medium
            case .large: large
            case .lockLine: Text("\(card.title == "Instant Wallet" ? "" : card.title + " ")\(card.value) \((card.change ?? 0) < 0 ? "▼" : "▲")\(Money.percent(card.change ?? 0))")
            case .lockBox: lockBox
            }
        }
    }

    private func note(_ title: String, _ words: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if size != .lockLine && size != .lockBox { Image("Mark").resizable().scaledToFit().frame(height: 34) }
            Text(title).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(tone.ink)
            if size != .lockLine { Text(words).font(.system(size: 12, design: .rounded)).foregroundStyle(tone.muted) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var head: some View {
        HStack(spacing: 5) {
            if card.title == "Instant Wallet" {
                Image("Mark").resizable().scaledToFit().frame(height: 16)
                Text("Wallet")
            } else {
                CoinDot(logo: card.logo, symbol: card.title, tone: tone, side: 16)
                Text(card.title)
            }
            Spacer(minLength: 4)
            Text(card.span.label).foregroundStyle(tone.muted.opacity(0.8))
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .foregroundStyle(tone.muted)
        .lineLimit(1)
    }

    private func value(_ big: CGFloat) -> some View {
        Text(card.value)
            .font(.system(size: big, weight: .bold, design: .rounded)).monospacedDigit()
            .foregroundStyle(tone.ink)
            .minimumScaleFactor(0.5).lineLimit(1)
            .privacySensitive(card.title == "Instant Wallet")
    }

    private var sub: some View {
        Group {
            if let s = card.sub {
                Text(s).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(tone.muted)
                    .minimumScaleFactor(0.7).lineLimit(1).privacySensitive()
            }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 2) {
            head
            value(26).padding(.top, 2)
            Change(change: card.change, tone: tone)
            Spark(points: card.points, color: color).padding(.top, 2).padding(.horizontal, -4)
            sub
        }
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                head
                value(28).padding(.top, 2)
                Change(change: card.change, tone: tone)
                if card.rows.isEmpty {
                    Spacer(minLength: 0)
                    sub
                } else {
                    Spark(points: card.points, color: color).padding(.top, 2).padding(.horizontal, -4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if card.rows.isEmpty {
                graph.frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 0) {
                    ForEach(card.rows.prefix(3)) { r in
                        row(r, graph: false)
                        if r.id != card.rows.prefix(3).last?.id { Divider().opacity(0.5) }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// The graph with its high and low written beside it.
    private var graph: some View {
        HStack(spacing: 4) {
            Spark(points: card.points, color: color, width: 2.5)
            if card.high != nil || card.low != nil {
                VStack(alignment: .trailing) {
                    edge(card.high)
                    Spacer(minLength: 0)
                    edge(card.low)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    private func edge(_ s: String?) -> some View {
        Group {
            if let s {
                Text(s).font(.system(size: 9, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(tone.muted)
                    .privacySensitive(card.title == "Instant Wallet")
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 4) {
            head
            HStack(alignment: .firstTextBaseline) {
                value(36)
                Spacer(minLength: 6)
                Change(change: card.change, tone: tone, size: 16)
            }
            sub
            graph.frame(minHeight: 90).padding(.vertical, 4)
            if card.rows.isEmpty {
                HStack {
                    stat("High", card.high)
                    Spacer()
                    stat("Low", card.low)
                    Spacer()
                    stat("Graph", card.span.words)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(card.rows.prefix(4)) { r in
                        row(r, graph: true).frame(height: 34)
                        if r.id != card.rows.prefix(4).last?.id { Divider().opacity(0.5) }
                    }
                }
            }
        }
    }

    private func stat(_ name: String, _ v: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(tone.muted)
            Text(v ?? "–").font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(tone.ink)
        }
    }

    private func row(_ r: CardRow, graph: Bool) -> some View {
        HStack(spacing: 7) {
            CoinDot(logo: r.logo, symbol: r.symbol, tone: tone)
            Text(r.symbol).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(tone.ink).lineLimit(1)
            if graph {
                Spark(points: r.points, color: tone.move(r.change), width: 1.5, extras: false).frame(width: 64, height: 22)
                    .frame(maxWidth: .infinity)
            } else {
                Spacer(minLength: 2)
            }
            VStack(alignment: .trailing, spacing: 0) {
                Text(r.value).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(tone.ink)
                    .privacySensitive()
                Change(change: r.change, tone: tone, size: 10)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxHeight: .infinity)
    }

    private var lockBox: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text(card.title == "Instant Wallet" ? "Wallet" : card.title).font(.system(size: 11, weight: .semibold, design: .rounded)).opacity(0.7)
                Text(card.value).font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.6)
                    .privacySensitive(card.title == "Instant Wallet")
                Text("\((card.change ?? 0) < 0 ? "▼" : "▲") \(Money.percent(card.change ?? 0))").font(.system(size: 11, weight: .semibold, design: .rounded))
            }
            .lineLimit(1)
            Spark(points: card.points, color: .primary, width: 1.5, extras: false)
        }
    }
}

// ---- receive

enum QR {
    /// The address as a QR code, one pixel per module. Drawn with no smoothing.
    static func image(_ text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage, let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Your address as a QR, so someone can pay you off your home screen. Always black on white: it has to scan.
struct ReceiveView: View {
    let wallet: WidgetWallet?
    let size: WidgetSize
    @Environment(\.colorScheme) private var scheme
    private var tone: Tone { Tone(dark: scheme == .dark) }

    var body: some View {
        if let wallet, let img = QR.image(wallet.address) {
            switch size {
            case .medium:
                HStack(spacing: 14) {
                    code(img)
                    VStack(alignment: .leading, spacing: 4) {
                        Image("Mark").resizable().scaledToFit().frame(height: 26)
                        Spacer(minLength: 0)
                        Text("Pay me").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(tone.ink)
                        who(wallet)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            case .large:
                VStack(spacing: 8) {
                    code(img)
                    HStack(spacing: 6) {
                        Image("Mark").resizable().scaledToFit().frame(height: 18)
                        who(wallet)
                    }
                }
            default:
                code(img)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Image("Mark").resizable().scaledToFit().frame(height: 34)
                Text("Open Instant Wallet").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(tone.ink)
                Text("Your QR code shows here once you have a wallet.").font(.system(size: 12, design: .rounded)).foregroundStyle(tone.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func who(_ w: WidgetWallet) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if let n = w.name, !n.isEmpty {
                Text(n).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(tone.ink)
            }
            Text(w.short).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(tone.muted)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }

    private func code(_ img: UIImage) -> some View {
        fullColor(Image(uiImage: img).interpolation(.none).resizable())
            .aspectRatio(1, contentMode: .fit)
            .padding(7)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// A tinted home screen must not tint the code.
    private func fullColor(_ i: Image) -> some View {
        Group {
            if #available(iOS 18.0, *) { i.widgetAccentedRenderingMode(.fullColor) } else { i }
        }
    }
}

// ---- buttons

/// What a tap on a widget opens: the app hands the name to the wallet page (WebView.swift).
func openURL(_ screen: String) -> URL { URL(string: "instantwallet://open/\(screen)")! }

/// Send, Receive, Swap. Small is Send alone: a small widget is one button, whatever is drawn on it.
struct ButtonsView: View {
    let size: WidgetSize
    @Environment(\.colorScheme) private var scheme
    private var tone: Tone { Tone(dark: scheme == .dark) }

    var body: some View {
        if size == .small {
            VStack(alignment: .leading, spacing: 0) {
                Image("Mark").resizable().scaledToFit().frame(height: 30)
                Spacer(minLength: 0)
                Image(systemName: "qrcode.viewfinder").font(.system(size: 40, weight: .semibold)).foregroundStyle(tone.up)
                    .widgetAccentable()
                Text("Send or scan").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(tone.ink).padding(.top, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 10) {
                tile("send", "Send", "qrcode.viewfinder", main: true)
                tile("receive", "Receive", "arrow.down", main: false)
                tile("swap", "Swap", "arrow.left.arrow.right", main: false)
            }
        }
    }

    private func tile(_ screen: String, _ name: String, _ icon: String, main: Bool) -> some View {
        Link(destination: openURL(screen)) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 30, weight: .semibold)).frame(height: 36)
                Text(name).font(.system(size: 15, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(main ? Color.white : tone.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(main ? AnyShapeStyle(tone.up) : AnyShapeStyle(tone.muted.opacity(0.16)), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}
