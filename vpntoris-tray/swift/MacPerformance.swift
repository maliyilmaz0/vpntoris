import SwiftUI
import AppKit

/// Use AppKit's own labels rather than SwiftUI-hosted segment labels. The latter
/// repeatedly re-enter sizeThatFits on macOS 26 in this fixed-size popover.
struct NativeSegmentedPicker<Value: Hashable>: NSViewRepresentable {
    let label: String
    let choices: [(String, Value)]
    @Binding var selection: Value
    let width: CGFloat
    var small = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: choices.map(\.0), trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.select(_:)))
        control.segmentDistribution = .fillEqually
        control.controlSize = small ? .small : .regular
        control.setAccessibilityLabel(label)
        control.selectedSegmentBezelColor = NSColor(Theme.accentFill)
        if #available(macOS 26.0, *) { control.borderShape = .capsule }
        return control
    }
    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        if control.segmentCount != choices.count { control.segmentCount = choices.count }
        for (index, choice) in choices.enumerated() where control.label(forSegment: index) != choice.0 {
            control.setLabel(choice.0, forSegment: index)
        }
        let selected = choices.firstIndex { $0.1 == selection } ?? -1
        if control.selectedSegment != selected { control.selectedSegment = selected }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        CGSize(width: width, height: small ? 22 : 28)
    }
    final class Coordinator: NSObject {
        var parent: NativeSegmentedPicker
        init(_ parent: NativeSegmentedPicker) { self.parent = parent }
        @objc func select(_ control: NSSegmentedControl) {
            guard parent.choices.indices.contains(control.selectedSegment) else { return }
            let value = parent.choices[control.selectedSegment].1
            if parent.selection != value { parent.selection = value }
        }
    }
}

struct VPNPollingPolicy: Equatable {
    var panelVisible: Bool
    var popoverTraffic: Bool
    var menuBarTraffic: Bool
    var fetchTraffic: Bool { menuBarTraffic || (panelVisible && popoverTraffic) }
    var interval: Duration { panelVisible ? .seconds(1) : .seconds(5) }
}

struct TrafficSnapshot: Equatable {
    var items: [String: TrafficStatus] = [:]
    var history: [String: [Double]] = [:]
}

/// Traffic changes invalidate only traffic rows, never the profile list, controls,
/// search field or an in-progress note editor.
@MainActor final class TrafficModel: ObservableObject {
    @Published private(set) var snapshot = TrafficSnapshot()

    func apply(_ items: [TrafficStatus]) {
        var next = TrafficSnapshot()
        for item in items {
            next.items[item.name] = item
            var history = snapshot.history[item.name] ?? []
            history.append(item.receiveBps + item.sendBps)
            next.history[item.name] = Array(history.suffix(30))
        }
        if snapshot != next { snapshot = next }
    }
}
