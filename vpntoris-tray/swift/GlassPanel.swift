import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Takes the keyboard without activating VPNToris, so closing it returns to exactly
/// where the person was working.
final class GlassPanel: NSPanel {
    static let radius: CGFloat = 26
    /// Previews draw as if focused, without ever taking focus.
    var drawsAsKey = false

    init(root: some View) {
        super.init(contentRect: NSRect(origin: .zero, size: PanelLayout.size(on: nil)), styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // Above ordinary windows, below the system's own file and permission dialogs.
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        title = "VPNToris"

        let hosting = NSHostingView(rootView: root)
        // The panel sets its own size; do not probe SwiftUI for one.
        hosting.sizingOptions = []
        let bounds = NSRect(origin: .zero, size: frame.size)
        hosting.frame = bounds
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.style = .regular
            glass.cornerRadius = Self.radius
            // The content lies on the glass, not inside it: glass nested in a glass view is drawn
            // flat, while glass above one bends light and shows what passes underneath.
            let root = NSView(frame: bounds)
            for view in [glass, hosting] { view.autoresizingMask = [.width, .height]; root.addSubview(view) }
            contentView = root
        } else {
            let material = NSVisualEffectView(frame: bounds)
            material.material = .popover
            material.state = .active
            material.maskImage = Self.mask
            hosting.autoresizingMask = [.width, .height]
            material.addSubview(hosting)
            contentView = material
        }
        // AppKit dims the whole window behind a confirmation; keep that inside the rounded shape.
        if let shape = contentView?.superview {
            shape.wantsLayer = true
            shape.layer?.cornerRadius = Self.radius
            shape.layer?.cornerCurve = .continuous
            shape.layer?.masksToBounds = true
        }
    }

    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { drawsAsKey || super.isKeyWindow }

    /// VPNToris is usually not the active app here, so the Edit menu cannot be relied on.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        let action: Selector?
        switch (key, flags) {
        case ("x", .command): action = #selector(NSText.cut(_:))
        case ("c", .command): action = #selector(NSText.copy(_:))
        case ("v", .command): action = #selector(NSText.paste(_:))
        case ("a", .command): action = #selector(NSText.selectAll(_:))
        case ("z", .command): action = Selector(("undo:"))
        case ("z", [.command, .shift]): action = Selector(("redo:"))
        default: action = nil
        }
        guard let action, let responder = firstResponder else { return false }
        return responder.tryToPerform(action, with: self)
    }

    private static let mask: NSImage = {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }()
}

/// File dialogs opened from the panel must not count as clicking away from it.
@MainActor enum FileDialog {
    private(set) static var isOpen = false
    static var finished: () -> Void = {}

    static func run(_ dialog: NSSavePanel) -> URL? {
        isOpen = true
        defer { isOpen = false; finished() }
        NSApp.activate(ignoringOtherApps: true)
        return dialog.runModal() == .OK ? dialog.url : nil
    }

    static func open(_ types: [UTType]) -> URL? {
        let dialog = NSOpenPanel()
        dialog.allowedContentTypes = types
        dialog.allowsMultipleSelection = false
        return run(dialog)
    }
}

/// Opens the panel under the status item and closes it on any click elsewhere.
@MainActor final class GlassPanelController {
    private let panel: GlassPanel
    private weak var anchor: NSStatusBarButton?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private(set) var isShown = false
    /// Off in tests and previews, which must never take the keyboard.
    var takesKeyboard = true
    var isVisible: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }
    var onShow: () -> Void = {}
    var onClose: () -> Void = {}

    init(root: some View) {
        panel = GlassPanel(root: root)
        FileDialog.finished = { [weak self] in if self?.isShown == true { self?.panel.makeKeyAndOrderFront(nil) } }
    }

    func show(under button: NSStatusBarButton) {
        guard !isShown, let window = button.window else { return }
        let screen = window.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let icon = window.convertToScreen(button.convert(button.bounds, to: nil))
        let size = PanelLayout.size(on: screen)
        let x = min(max(icon.midX - size.width / 2, visible.minX + 10), visible.maxX - size.width - 10)
        let frame = NSRect(x: x.rounded(), y: (min(icon.minY, visible.maxY) - 6 - size.height).rounded(), width: size.width, height: size.height)
        anchor = button
        isShown = true
        onShow()

        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = 0
        panel.setFrame(still ? frame : frame.offsetBy(dx: 0, dy: 10), display: true)
        if takesKeyboard { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = still ? 0 : 0.2
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(frame, display: true)
        }
        // After the click that opened it has finished drawing the button.
        DispatchQueue.main.async { [weak self] in if self?.isShown == true { button.highlight(true) } }
        watch()
    }

    func close() {
        guard isShown else { return }
        isShown = false
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        anchor?.highlight(false)
        onClose()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.13
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { if let self, !self.isShown { self.panel.orderOut(nil) } }
        }
    }

    /// A confirmation or a file dialog belongs to the panel and keeps it open.
    private var isHeld: Bool { panel.attachedSheet != nil || FileDialog.isOpen || NSApp.modalWindow != nil }

    private func watch() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedOutside() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated {
                if let self, let window = event.window, window !== self.panel, window.sheetParent == nil, window.parent !== self.panel, window.level < .popUpMenu { self.clickedOutside() }
            }
            return event
        }) { monitors.append(local) }
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                MainActor.assumeIsolated { if let self, !self.isHeld { self.close() } }
            },
            center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self, !self.isHeld { self.close() } }
            }
        ]
    }

    private func clickedOutside() {
        guard !isHeld else { return }
        // The status item handles its own click; closing here too would reopen the panel.
        if let button = anchor, let window = button.window, window.convertToScreen(button.convert(button.bounds, to: nil)).insetBy(dx: -2, dy: -4).contains(NSEvent.mouseLocation) { return }
        close()
    }
}
