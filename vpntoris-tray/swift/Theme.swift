import SwiftUI
import AppKit

/// Colour carries state and nothing else: an idle profile is neutral, so anything
/// lit in the panel is a live tunnel or something that needs attention.
enum Theme {
    static let accent = dynamic(0x5328B8, 0xAC97FF)
    static let accentFill = dynamic(0x4B23A8, 0x6D4BE0)
    static let live = dynamic(0x0F8A54, 0x3DDB93)
    static let attention = dynamic(0xA85F00, 0xFFB547)
    static let failure = dynamic(0xCF2835, 0xFF747C)
    // Data series, validated for contrast and colour-vision separation on both surfaces.
    static let download = dynamic(0x5B34C4, 0x8E70F5)
    static let upload = dynamic(0x0E93AE, 0x1F9DB5)

    static let hairline = Color.primary.opacity(0.08)
    static let fill = Color.primary.opacity(0.05)
    static let fillHover = Color.primary.opacity(0.085)

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

enum Format {
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter
    }()
    static func bytes(_ value: UInt64) -> String { byteFormatter.string(fromByteCount: Int64(clamping: value)) }

    static func rate(_ bytesPerSecond: Double) -> String {
        let value = bytesPerSecond.isFinite ? max(0, bytesPerSecond) : 0
        if value < 1000 { return "\(Int(value)) B/s" }
        if value < 1_000_000 { return String(format: "%.0f KB/s", locale: .current, value / 1000) }
        if value < 1_000_000_000 { return String(format: value < 10_000_000 ? "%.1f MB/s" : "%.0f MB/s", locale: .current, value / 1_000_000) }
        return String(format: "%.1f GB/s", locale: .current, value / 1_000_000_000)
    }

    static func duration(_ seconds: Int64) -> String {
        let hours = seconds / 3600, minutes = (seconds % 3600) / 60, rest = seconds % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%02d:%02d", minutes, rest)
    }

    /// A single host reads better without the /32 that the controller stores.
    static func address(_ cidr: String) -> String { cidr.hasSuffix("/32") ? String(cidr.dropLast(3)) : cidr }

    static func relative(_ date: Date) -> String {
        if abs(date.timeIntervalSinceNow) < 60 { return String(localized: "just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.locale = appLocale
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = appLocale
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = Calendar.current.isDateInToday(date) || Calendar.current.isDateInYesterday(date)
        return formatter.string(from: date)
    }

    static func time(_ date: Date) -> String { date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: appLocale)) }

    static func date(_ iso: String) -> Date? { ISO8601DateFormatter().date(from: iso) }

    /// Dates follow the language the interface is actually shown in.
    static let appLocale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
}

enum VPNKind {
    static func name(_ type: String, protocol value: String = "") -> String {
        switch type {
        case "openfortivpn": return "FortiGate SSL VPN"
        case "ipsec": return "FortiGate IPsec"
        case "openvpn": return "OpenVPN"
        case "openconnect": return ["anyconnect": "Cisco AnyConnect", "gp": "Palo Alto GlobalProtect", "pulse": "Pulse / Ivanti", "nc": "Juniper Network Connect", "f5": "F5 BIG-IP", "fortinet": "Fortinet SSL VPN", "array": "Array Networks"][value] ?? "OpenConnect"
        default: return "VPN"
        }
    }
}

// MARK: - Orbit badge

/// The split orbit from the VPNToris mark, reused as the status of a tunnel:
/// open while idle, travelling while connecting, closed once the tunnel is up.
struct OrbitBadge: View {
    let name: String
    let phase: ConnectionPhase
    var size: CGFloat = 34

    private var line: CGFloat { max(2, size * 0.055) }
    private var monogram: String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        let letters = words.count > 1 ? words.prefix(2).compactMap(\.first).map(String.init).joined() : String(name.prefix(2))
        return letters.localizedUppercase
    }

    var body: some View {
        ZStack {
            Circle().fill(phase.isConnected ? Theme.live.opacity(0.14) : Theme.fill)
            ring
            Text(monogram)
                .font(.system(size: size * 0.34, weight: .semibold, design: .rounded))
                .foregroundStyle(phase.isConnected ? Theme.live : Color.primary.opacity(0.72))
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.25), value: phase)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var ring: some View {
        let inset = line / 2
        switch phase {
        case .offline: Circle().inset(by: inset).stroke(Color.primary.opacity(0.10), lineWidth: line)
        case .connected: Circle().inset(by: inset).stroke(Theme.live, lineWidth: line)
        case .connecting, .verifying, .disconnecting: TravellingArc(line: line, color: phase == .disconnecting ? .secondary : Theme.accent)
        case .needsCode: Circle().inset(by: inset).trim(from: 0, to: 0.72).stroke(Theme.attention, style: .init(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90))
        case .failed: Circle().inset(by: inset).trim(from: 0.06, to: 0.44).stroke(Theme.failure, style: .init(lineWidth: line, lineCap: .round)).overlay(Circle().inset(by: inset).trim(from: 0.56, to: 0.94).stroke(Theme.failure, style: .init(lineWidth: line, lineCap: .round)))
        }
    }
}

/// Exists only while a tunnel is changing state, so an idle panel never animates.
/// Core Animation turns it in the window server; a SwiftUI repeat would redraw every frame here.
private struct TravellingArc: View {
    let line: CGFloat
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle().inset(by: line / 2).stroke(Color.primary.opacity(0.10), lineWidth: line)
            .overlay { ArcLayer(line: line, color: NSColor(color), turning: !reduceMotion) }
    }
}

private struct ArcLayer: NSViewRepresentable {
    let line: CGFloat
    let color: NSColor
    let turning: Bool

    func makeNSView(context: Context) -> ArcView { ArcView() }
    func updateNSView(_ view: ArcView, context: Context) {
        view.line = line; view.color = color; view.turning = turning
        view.needsLayout = true; view.needsDisplay = true
    }

    final class ArcView: NSView {
        var line: CGFloat = 2
        var color = NSColor.controlAccentColor
        var turning = true
        private let arc = CAShapeLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            arc.fillColor = nil
            arc.lineCap = .round
            layer?.addSublayer(arc)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() { arc.strokeColor = color.cgColor }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); spin() }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // Bounds and position, not frame: the layer is already rotated by its animation.
            arc.bounds = CGRect(origin: .zero, size: bounds.size)
            arc.position = CGPoint(x: bounds.midX, y: bounds.midY)
            arc.lineWidth = line
            let path = CGMutablePath()
            path.addArc(center: CGPoint(x: bounds.width / 2, y: bounds.height / 2), radius: max(0, (min(bounds.width, bounds.height) - line) / 2), startAngle: .pi / 2, endAngle: .pi / 2 - .pi * 0.6, clockwise: true)
            arc.path = path
            CATransaction.commit()
            spin()
        }

        private func spin() {
            guard turning, window != nil else { arc.removeAnimation(forKey: "turn"); return }
            guard arc.animation(forKey: "turn") == nil else { return }
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * Double.pi
            turn.duration = 0.95
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false
            arc.add(turn, forKey: "turn")
        }
    }
}

// MARK: - Shared pieces

struct Card<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CardSurface(cornerRadius: 16))
    }
}

struct CardSurface: View {
    var cornerRadius: CGFloat = 16
    @Environment(\.colorScheme) private var scheme
    @Environment(\.surface) private var surface
    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(surface == .window ? Color.primary.opacity(0.04) : scheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.42))
    }
}

struct SectionLabel<Trailing: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            trailing
        }.padding(.horizontal, 6).frame(height: 20)
    }
}

extension SectionLabel where Trailing == EmptyView {
    init(title: LocalizedStringKey) { self.init(title: title) { EmptyView() } }
}

struct CopyButton: View {
    let value: String
    var help: LocalizedStringKey = "Copy"
    @State private var copied = false
    var body: some View {
        Button {
            Clipboard.copy(value)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.4)); copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11))
                .foregroundStyle(copied ? Theme.live : Color.secondary)
                .frame(width: 20, height: 20).contentShape(Rectangle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

enum Clipboard {
    static func copy(_ value: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string) }
}

struct EmptyHint: View {
    let icon: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 28, weight: .light)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Recent throughput. Decorative next to the printed rates, so it carries no axis.
struct TrafficSparkline: View {
    let values: [Double]
    var color: Color = Theme.live
    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let peak = max(values.max() ?? 0, 2048)
            let points = values.enumerated().map { index, value in
                CGPoint(x: size.width * CGFloat(index) / CGFloat(values.count - 1), y: 1 + (size.height - 2) * (1 - CGFloat(max(0, value) / peak)))
            }
            var line = Path()
            line.addLines(points)
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.26), color.opacity(0.02)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(color), style: .init(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }.accessibilityHidden(true)
    }
}
