import SwiftUI
import AppKit
import ScreenCaptureKit

/// Isolated UI fixture. Never starts a daemon, accesses Keychain, connects a VPN or takes the keyboard.
///
///     preview-ui.sh [--dark] [--empty] [--offline] [--idle] [--trouble] [--query TEXT]
///                   [--detail NAME] [--edit NAME] [--tab routes|advanced] [--logs NAME]
///                   [--page traffic|usage|history|settings|notifications|backup|terminal|about|installed]
///                   [--window SECTION]    the large window instead of the panel
///                   [--backdrop 0|1|2]    white document, dark terminal or colourful wallpaper behind the glass
///                   [--shot FILE]         render behind every other window, save a picture and quit
///                   [--live]              show the profiles of the running service, read-only
///
/// Add `-AppleLanguages "(tr)"` to preview another language.
@main struct PreviewApp {
    static let arguments = ProcessInfo.processInfo.arguments
    static func flag(_ name: String) -> Bool { arguments.contains(name) }
    static func value(_ name: String) -> String? { arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } }

    struct Fixture { let name, type, host, routes: String; var note = ""; var code = false; var uses = 0 }
    static let fixtures = [
        Fixture(name: "Merkez Ofis", type: "openfortivpn", host: "vpn.merkez.example", routes: "10.20.0.0/16, 10.20.4.15/32", note: "Üretim veritabanı", uses: 151),
        Fixture(name: "Liman", type: "openfortivpn", host: "198.51.100.24", routes: "192.0.2.12/32", note: "Kamera sunucusu", code: true, uses: 22),
        Fixture(name: "Atölye", type: "openvpn", host: "vpn.atolye.example", routes: "198.51.100.0/24, 192.0.2.20/32, 192.0.2.21/32, 192.0.2.22/32", note: "Geliştirme sunucuları", uses: 11),
        Fixture(name: "Kuzey Lojistik", type: "openfortivpn", host: "203.0.113.88", routes: "172.16.40.0/24", uses: 4),
        Fixture(name: "Belediye", type: "openconnect", host: "gp.belediye.example", routes: "172.18.0.0/16", code: true, uses: 3),
        Fixture(name: "Ege Tekstil", type: "openfortivpn", host: "203.0.113.9", routes: "10.44.8.0/24", uses: 3),
        Fixture(name: "Hastane", type: "ipsec", host: "ipsec.hastane.example", routes: "10.90.0.0/16", uses: 2),
        Fixture(name: "Okul", type: "openfortivpn", host: "203.0.113.140", routes: "192.168.77.0/24", uses: 1),
        Fixture(name: "Test Ortamı", type: "openvpn", host: "vpn.test.example", routes: "10.99.0.0/24"),
        Fixture(name: "Yedek Hat", type: "openfortivpn", host: "203.0.113.200", routes: "10.20.0.0/16"),
        Fixture(name: "Depo", type: "openfortivpn", host: "203.0.113.31", routes: "172.16.9.0/24"),
        Fixture(name: "Ev", type: "openconnect", host: "vpn.ev.example", routes: "192.168.1.0/24")
    ]

    @MainActor static func main() throws {
        let app = NSApplication.shared
        // Launching must not take the keyboard either.
        app.setActivationPolicy(flag("--shot") || flag("--selftest") ? .prohibited : .accessory)
        app.appearance = NSAppearance(named: flag("--dark") ? .darkAqua : .aqua)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vpntoris-preview-\(ProcessInfo.processInfo.processIdentifier)")
        let store = VPNStore(directory: directory, preview: true, controller: flag("--live") ? readOnlyAPI : fixtureAPI())
        let defaults = UserDefaults(suiteName: "com.vpntoris.interface-preview.state")!
        defaults.removePersistentDomain(forName: "com.vpntoris.interface-preview.state")
        let model = AppModel(store: store, defaults: defaults)
        if flag("--live") {
            Task { if let profiles = try? await readOnlyAPI.get([ProfileStatus].self, "api/profiles") { store.applyProfiles(profiles); model.panelOpened() } }
        } else if !flag("--empty") {
            for item in fixtures {
                var profile = VPNProfile()
                profile.name = item.name; profile.type = item.type; profile.host = item.host; profile.user = "deniz"; profile.twoFactor = item.code
                profile.routes = item.routes
                if item.type == "ipsec" { profile.ipsec = IPSecSettings() }
                if !item.note.isEmpty { profile.routeNotes = [try RouteEntry.canonicalAddress(RouteEntry.entries(routes: item.routes).last!.address): item.note] }
                try store.save(profile, replacing: nil)
            }
            let live = flag("--idle") ? [] : flag("--trouble") ? ["Atölye"] : ["Merkez Ofis", "Atölye"]
            let state = flag("--trouble")
            store.applyProfiles(fixtures.map { item in
                ProfileStatus(name: item.name, description: "", type: item.type, protocol: item.type == "openconnect" ? "gp" : "", host: item.host, activeGateway: item.host, gatewayCount: 1,
                              routes: item.routes, connected: live.contains(item.name), twoFactor: item.code, autoReconnect: item.uses > 10, needsOtp: state && item.name == "Liman",
                              routeStatus: live.contains(item.name) ? "ready" : state && item.name == "Kuzey Lojistik" ? "adding" : "")
            })
            if state { model.flow.previewFailure("Merkez Ofis", "openfortivpn: could not authenticate to gateway. Please check the password, client certificate, etc.") }
            for step in 0..<30 {
                let wave = 1 + sin(Double(step) / 2.6) * 0.6 + (step % 7 == 0 ? 0.9 : 0)
                store.trafficModel.apply(live.enumerated().map { index, name in
                    TrafficStatus(name: name, received: 1_340_000_000 / UInt64(index * 9 + 1), sent: 88_200_000 / UInt64(index * 3 + 1), receiveBps: wave * 1_240_000 / Double(index * 11 + 1), sendBps: wave * 86_000 / Double(index * 4 + 1), duration: Int64(5050 / (index * 5 + 1)))
                })
            }
        }
        store.controllerAvailable = !flag("--offline")
        if flag("--tick") {
            // Live numbers every second, as with real tunnels.
            var total: UInt64 = 1_340_000_000
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated {
                    total += 900_000
                    store.trafficModel.apply(["Merkez Ofis", "Atölye"].map { TrafficStatus(name: $0, received: total, sent: total / 9, receiveBps: .random(in: 2e5...3e6), sendBps: .random(in: 1e4...2e5), duration: Int64(total / 900_000)) })
                }
            }
        }
        if flag("--selftest") { selfTest(model); app.run(); return }
        if flag("--outdated") { model.flow.markOutdated("Merkez Ofis") }
        var windows: [NSWindow] = []
        let shot = value("--shot")
        if let section = value("--window") {
            let management = ManagementWindowController(app: model)
            model.presentWindow = { management.show() }
            objc_setAssociatedObject(app, "preview-window", management, .OBJC_ASSOCIATION_RETAIN)
            model.management.logProfile = "Merkez Ofis"
            model.open(ManagementSection(rawValue: section) ?? .connections)
            if let name = value("--edit") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.edit(name, tab: editorTab, on: .window) } }
            windows = app.windows.filter { $0.isVisible && $0.styleMask.contains(.titled) }
        } else {
            windows = showPanel(model)
        }
        if let shot {
            // Just above the desktop: nobody sees it, and the capture contains only these windows.
            for (index, window) in windows.enumerated() { window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1 + index); window.orderFrontRegardless() }
            if let offset = Double(value("--scroll") ?? "") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    func scrollView(_ view: NSView) -> NSScrollView? { (view as? NSScrollView) ?? view.subviews.lazy.compactMap(scrollView).first }
                    guard let content = windows.last?.contentView, let found = scrollView(content) else { return print("nothing to scroll") }
                    found.contentView.scroll(to: NSPoint(x: 0, y: found.contentView.bounds.minY + offset)); found.reflectScrolledClipView(found.contentView)
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(Double(value("--wait") ?? "") ?? 2))
                if app.isActive { print("warning: the preview became active") }
                do { try await capture(windows, to: URL(fileURLWithPath: shot)) } catch { print("capture failed: \(error)") }
                exit(0)
            }
        }
        app.run()
    }

    private static var editorTab: ProfileEditorTab { value("--tab") == "routes" ? .routes : value("--tab") == "advanced" ? .advanced : .connection }

    @MainActor private static func showPanel(_ model: AppModel) -> [NSWindow] {
        PanelTabBar.previewDrag = value("--drag").flatMap(Double.init).map { CGFloat($0) }
        let panel = GlassPanel(root: PanelView(app: model, initialQuery: value("--query") ?? ""))
        panel.drawsAsKey = true
        let size = CGSize(width: 400, height: 680)
        panel.setFrame(NSRect(x: 80, y: 80, width: size.width, height: size.height), display: true)
        let backdrop = NSWindow(contentRect: panel.frame.insetBy(dx: -26, dy: -26), styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.contentView = NSHostingView(rootView: Backdrop(kind: Int(value("--backdrop") ?? "") ?? 2))
        backdrop.collectionBehavior = .canJoinAllSpaces
        backdrop.orderFrontRegardless()
        panel.orderFrontRegardless()
        model.panelOpened()
        if let name = value("--detail") { model.path = [.detail(name)] }
        if let name = value("--delete") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { model.deleting = store(model, name) } }
        if let name = value("--logs") { model.path = [.detail(name), .logs(name)] }
        if let name = value("--edit") { model.edit(name, tab: editorTab, on: .panel) }
        switch value("--page") {
        case "traffic": model.tab = .traffic
        case "usage": model.tab = .traffic; model.showsUsage = true
        case "history": model.tab = .history
        case "settings": model.tab = .settings
        case "notifications": model.path = [.notifications]
        case "backup": model.path = [.backup]
        case "terminal": model.path = [.terminal]
        case "about": model.path = [.about]
        case "installed": model.path = [.installed]
        default: break
        }
        objc_setAssociatedObject(NSApp!, "preview-panel", panel, .OBJC_ASSOCIATION_RETAIN)
        objc_setAssociatedObject(NSApp!, "preview-backdrop", backdrop, .OBJC_ASSOCIATION_RETAIN)
        return [backdrop, panel]
    }

    @MainActor private static func store(_ model: AppModel, _ name: String) -> ProfileStatus? { model.store.profiles.first { $0.name == name } }

    /// Mouse events on the tab bar, delivered straight to one preview window. The real pointer never moves.
    @MainActor private static func mouse(_ types: [NSEvent.EventType], from: Double, to: Double, in window: NSWindow) {
        for (step, type) in types.enumerated() {
            let x = step == 0 ? from : from + (to - from) * Double(step) / Double(types.count - 1)
            if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 40), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(event) }
        }
    }

    /// Opens and closes the real panel under a real status item, without the keyboard.
    @MainActor private static func selfTest(_ model: AppModel) {
        let menuBar = MenuBarController(app: model)
        let panel = menuBar.panel
        objc_setAssociatedObject(NSApp!, "preview-menubar", menuBar, .OBJC_ASSOCIATION_RETAIN)
        let other = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 120, height: 80), styleMask: .borderless, backing: .buffered, defer: false)
        other.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        other.orderFrontRegardless()
        var expectsPanel = false
        func check(_ condition: Bool, _ message: String) {
            // Clicking elsewhere or switching spaces closes the panel, as it should. That says nothing about the checks.
            if expectsPanel && !panel.isShown { print("disturbed: the panel was closed from outside during the run; run it again"); exit(3) }
            print(condition ? "ok   " : "FAIL ", message)
        }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func click(_ window: NSWindow) {
            guard let event = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 5, y: 5), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            NSApp.postEvent(event, atStart: false)
        }
        Task {
            await pause(0.8)
            let wasActive = NSApp.isActive
            menuBar.showPanelWhenReady(attempts: 10) { print("note  the status item is hidden on this screen") }
            await pause(1.4)
            if !panel.isShown { print("skipped: no visible status item"); exit(2) }
            expectsPanel = true
            let screen = NSScreen.screens.first { $0.frame.intersects(panel.frame) }!
            check(screen.visibleFrame.contains(panel.frame), "the panel is entirely on screen: \(panel.frame) in \(screen.visibleFrame)")
            check(screen.visibleFrame.maxY - panel.frame.maxY < 14, "it hangs from the menu bar")
            check(NSApp.isActive == wasActive, "opening it does not activate the app (before: \(wasActive), after: \(NSApp.isActive))")
            check(model.store.pollingPolicy.fetchTraffic, "traffic is read while it is open")
            let window = NSApp.windows.first { $0 is GlassPanel }!
            mouse([.leftMouseDown, .leftMouseUp], from: 153, to: 153, in: window); await pause(0.4)
            check(model.tab == .traffic, "a click on the bar switches tabs")
            mouse([.leftMouseDown, .leftMouseDragged, .leftMouseDragged, .leftMouseUp], from: 153, to: 350, in: window); await pause(0.4)
            check(model.tab == .settings, "dragging the lens switches tabs")
            mouse([.leftMouseDown, .leftMouseDragged, .leftMouseDragged, .leftMouseUp], from: 350, to: -40, in: window); await pause(0.4)
            check(model.tab == .connections, "a drag past the edge stops at the first tab")
            // Typed into the preview's own event queue; the real keyboard stays with its owner.
            @MainActor func press(_ text: String, _ code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) async {
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) { NSApp.postEvent(event, atStart: false) }
                }
                await pause(0.12)
            }
            await press("f", 3, .command); await pause(0.3)
            for character in "10.20.7.9" { await press(String(character)) }
            await press("\r", 36); await pause(0.4)
            check(model.path == [.detail("Merkez Ofis")], "typing an address and pressing Return opens the VPN that carries it: \(model.path)")
            check(!(window.firstResponder is NSTextView), "the hidden search field lets go of the keyboard")
            await press("\u{1b}", 53); await pause(0.4)
            check(model.path.isEmpty && panel.isShown, "Escape goes back one page")
            await press("4", 21, .command); await pause(0.4)
            check(model.tab == .settings, "⌘4 opens Settings")
            await press("f", 3, .command); await pause(0.3)
            check(model.tab == .connections && window.firstResponder is NSTextView, "⌘F returns to the search field")
            await press("n", 45, .command); await pause(0.5)
            check(model.path.last == .editor, "⌘N opens a new connection in the panel")
            await press("1", 18, .command); await pause(0.3)
            check(model.path.last == .editor, "tab shortcuts leave an open editor alone")
            await press("\u{1b}", 53); await pause(0.5)
            check(model.panelEditor == nil && panel.isShown, "Escape cancels the editor and keeps the panel")
            model.showConnections(); await pause(0.3)
            model.deleting = store(model, "Depo")
            await pause(0.8)
            click(other); await pause(0.4)
            check(panel.isShown, "a confirmation keeps it open")
            model.deleting = nil
            await pause(0.8)
            expectsPanel = false
            click(other); await pause(0.5)
            check(!panel.isShown && !panel.isVisible, "a click elsewhere closes it")
            check(!model.store.pollingPolicy.fetchTraffic, "a closed panel stops reading traffic")
            model.path = [.detail("Liman")]
            model.presentPanel(); await pause(0.6)
            check(panel.isShown && model.path == [.detail("Liman")], "reopening soon after returns to the same page")
            model.edit("Liman", on: .panel); await pause(0.4)
            model.dismissPanel(); await pause(0.4)
            model.presentPanel(); await pause(0.4)
            check(model.path.last == .editor && model.panelEditor != nil, "an unsaved edit survives closing")
            model.closePanelEditor(); model.dismissPanel(); await pause(0.4)
            check(!panel.isVisible, "it closes again")
            exit(0)
        }
    }

    private struct Backdrop: View {
        let kind: Int
        var body: some View {
            switch kind {
            case 0: ZStack(alignment: .top) { Color.white; Text(String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 90)).font(.system(size: 13)).foregroundStyle(.black).padding(8) }
            case 1: ZStack(alignment: .top) { Color.black; Text(String(repeating: "$ kubectl get pods --all 200 OK ", count: 130)).font(.system(size: 12, design: .monospaced)).foregroundStyle(.green).padding(8) }
            default: LinearGradient(colors: [.orange, .pink, .purple, .blue, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }

    @MainActor private static func capture(_ windows: [NSWindow], to url: URL) async throws {
        guard #available(macOS 14.4, *) else { return }
        let sheets = windows.compactMap(\.attachedSheet)
        let content = try await SCShareableContent.currentProcess // only this preview's windows; needs no screen recording permission
        let ids = (windows + sheets).map { CGWindowID($0.windowNumber) }
        let frame = windows.map(\.frame).reduce(windows[0].frame) { $0.union($1) }
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { return }
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CGRect(x: frame.minX, y: CGFloat(display.height) - frame.maxY, width: frame.width, height: frame.height)
        configuration.width = Int(frame.width * 2)
        configuration.height = Int(frame.height * 2)
        configuration.showsCursor = false
        let filter = SCContentFilter(display: display, including: ids.compactMap { id in content.windows.first { $0.windowID == id } })
        // A capture waits for the next change on screen, and a covered, idle window makes none.
        let nudge = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated { windows[0].alphaValue = windows[0].alphaValue == 1 ? 0.999 : 1 }
        }
        defer { nudge.invalidate() }
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    private static let readOnlyAPI = ControllerAPI { method, path, query in
        guard method == "GET" else { throw URLError(.noPermissionsToReadFile) }
        return try await ControllerAPI.live.send(method, path, query)
    }

    private static func fixtureAPI() -> ControllerAPI {
        let iso = ISO8601DateFormatter()
        let day = DateFormatter(); day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyy-MM-dd"
        let now = Date()
        return ControllerAPI { method, path, query in
            guard method == "GET" else { return Data() }
            switch path {
            case "api/history":
                var items: [[String: Any]] = []
                for (index, item) in fixtures.enumerated() { for use in 0..<item.uses {
                    let start = now.addingTimeInterval(-Double(use) * 31_000 - Double(index) * 9_500 - 1800)
                    items.append(["id": "\(index)-\(use)", "profile": item.name, "event": "connected", "time": iso.string(from: start), "received": 0, "sent": 0])
                    if use % 3 == 0 { items.append(["id": "\(index)-\(use)-d", "profile": item.name, "event": "disconnected", "time": iso.string(from: start.addingTimeInterval(1500)), "received": 48_200_000 / (use + 1), "sent": 3_100_000]) }
                } }
                return try JSONSerialization.data(withJSONObject: items)
            case "api/analytics":
                let shape: [Double] = [3, 8, 6, 0, 0, 9, 14, 11, 7, 12, 0, 0, 5, 16, 22, 9, 13, 0, 0, 8, 19, 12, 10, 15, 0, 0, 11, 24, 17, 13]
                func traffic(_ value: Double) -> [String: Any] { ["received": Int(value * 41_000_000), "sent": Int(value * 9_600_000)] }
                return try JSONSerialization.data(withJSONObject: fixtures.prefix(3).enumerated().map { index, item -> [String: Any] in
                    ["name": item.name, "received": 6_340_000_000 / (index * 4 + 1), "sent": 912_000_000 / (index * 3 + 1), "reconnects": 14 - index * 5,
                     "daily": Dictionary(uniqueKeysWithValues: shape.enumerated().map { (day.string(from: now.addingTimeInterval(Double($0 - 29) * 86_400)), traffic($1)) }),
                     "hourly": Dictionary(uniqueKeysWithValues: shape.prefix(23).enumerated().map { (iso.string(from: Calendar.current.dateInterval(of: .hour, for: now.addingTimeInterval(Double($0 - 22) * 3600))!.start), traffic($1 / 9)) }),
                     "destinations": ["10.20.4.15": 412, "10.20.4.20": 205, "10.20.9.3": 77, "10.20.1.1": 18], "processes": ["ssh": 390, "TablePlus": 214, "Brave Browser Helper": 96, "Code Helper": 31]]
                })
            case "api/analytics-settings": return Data(#"{"hourlyDays":7,"dailyDays":90}"#.utf8)
            case "api/flows":
                return try JSONSerialization.data(withJSONObject: [("ssh", 4121, "10.20.4.15:22", "Merkez Ofis"), ("TablePlus", 5520, "10.20.4.15:5432", "Merkez Ofis"), ("Brave Browser Helper", 731, "198.51.100.14:443", "Atölye")].map { ["id": "\($0.1)", "profile": $0.3, "process": $0.0, "pid": $0.1, "local": "", "remote": $0.2, "remoteIp": "", "port": 0, "protocol": "tcp"] as [String: Any] })
            case "api/routes": return try JSONSerialization.data(withJSONObject: [("Merkez Ofis", "10.20.0.0/16"), ("Merkez Ofis", "10.20.4.15/32"), ("Atölye", "198.51.100.0/24")].map { ["profile": $0.0, "cidr": $0.1, "port": ""] })
            case "api/route-check": return try JSONSerialization.data(withJSONObject: ["target": query["target"] ?? "", "conflict": false, "matches": [["profile": "Merkez Ofis", "cidr": "10.20.0.0/16", "prefix": 16, "connected": true] as [String: Any]]] as [String: Any])
            case "api/logs": return Data((0..<40).map { "2026-12-25 11:0\($0 / 10):\(String(format: "%02d", $0)) INFO   Tunnel is up and running, keepalive \($0) acknowledged." }.joined(separator: "\n").utf8)
            default: throw URLError(.badURL)
            }
        }
    }
}
