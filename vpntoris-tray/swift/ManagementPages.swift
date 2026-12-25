import SwiftUI
import AppKit
import Charts

private struct PageToolbar<Item: View>: ViewModifier {
    @ViewBuilder let item: Item
    @Environment(\.surface) private var surface
    func body(content: Content) -> some View { if surface == .window { content.toolbar { ToolbarItem { item } } } else { content } }
}

private struct PageForm: ViewModifier {
    @Environment(\.surface) private var surface
    func body(content: Content) -> some View {
        if surface == .panel { content.formStyle(.grouped).scrollContentBackground(.hidden).scrollIndicators(.never).fadingBottom() } else { content.formStyle(.grouped) }
    }
}
extension View {
    /// Grouped form that lets the panel's glass show through.
    func pageForm() -> some View { modifier(PageForm()) }
    /// Icon buttons for the large window's toolbar. The panel has no toolbar.
    func pageToolbar<Item: View>(@ViewBuilder _ item: () -> Item) -> some View { modifier(PageToolbar(item: item)) }
}

// MARK: - Live traffic

struct ActivityPage: View {
    let api: ControllerAPI
    @State private var flows: [ActiveFlow] = []
    @State private var routes: [ActiveRoute] = []
    @State private var loaded = false
    var body: some View {
        Form {
            RouteTester(api: api)
            Section {
                if flows.isEmpty { Text(loaded ? "Nothing is using a VPN right now. Open an SSH, browser or database connection to an address behind one of your tunnels." : "Loading…").foregroundStyle(.secondary) }
                ForEach(flows) { flow in
                    HStack(spacing: 12) {
                        Image(systemName: Self.icon(flow.process)).frame(width: 22).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) { Text(flow.process); Text(verbatim: "PID \(flow.pid) · \(flow.protocol.uppercased())").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) { Text(flow.remote).monospaced().textSelection(.enabled); Text(flow.profile).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            } header: { Text("Apps using a tunnel") }
            Section {
                if routes.isEmpty { Text(loaded ? "Connect a VPN to see which networks it carries." : "Loading…").foregroundStyle(.secondary) }
                ForEach(routes) { route in
                    LabeledContent { Text(route.profile) } label: { Text(Format.address(route.cidr)).monospaced().textSelection(.enabled) }
                }
            } header: { Text("Active routes") }
        }.pageForm().task {
            while !Task.isCancelled {
                if let next = try? await api.get([ActiveFlow].self, "api/flows") { flows = next }
                if let next = try? await api.get([ActiveRoute].self, "api/routes") { routes = next }
                loaded = true
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
    static func icon(_ process: String) -> String {
        let value = process.lowercased()
        if value.contains("ssh") || value.contains("term") { return "terminal" }
        if value.contains("code") { return "chevron.left.forwardslash.chevron.right" }
        if ["browser", "safari", "chrome", "firefox", "arc"].contains(where: value.contains) { return "globe" }
        if ["postgres", "mysql", "sql", "dbeaver", "tableplus"].contains(where: value.contains) { return "cylinder.split.1x2" }
        return "app"
    }
}

private struct RouteTester: View {
    let api: ControllerAPI
    @State private var target = ""
    @State private var result: RouteCheck?
    @State private var error = ""
    var body: some View {
        Section {
            HStack {
                TextField("Address", text: $target, prompt: Text(verbatim: "10.0.0.8")).monospaced().onSubmit { Task { await check() } }
                Button("Check") { Task { await check() } }.disabled(target.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !error.isEmpty { Text(error).foregroundStyle(Theme.failure) }
            if let result {
                if result.matches.isEmpty { Label(String(format: String(localized: "%@ uses your normal internet route."), result.target), systemImage: "globe") }
                ForEach(result.matches) { match in
                    HStack {
                        Image(systemName: match.connected ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(match.connected ? Theme.live : .secondary)
                        Text(match.profile)
                        Text(Format.address(match.cidr)).monospaced().foregroundStyle(.secondary)
                        Spacer()
                        Text(match.connected ? "Connected" : "Not connected").foregroundStyle(.secondary)
                    }
                }
                if result.conflict { Label("Conflicting routes have the same prefix", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.attention) }
            }
        } header: { Text("Which VPN reaches this address?") }
    }
    private func check() async {
        do {
            let decoded = try await api.get(RouteCheck.self, "api/route-check", ["target": target.trimmingCharacters(in: .whitespaces)])
            result = decoded; error = ""
            if decoded.conflict { AppNotifications.send("routeConflict", title: String(localized: "VPN route conflict"), body: String(format: String(localized: "%@ matches routes with the same prefix."), decoded.target), id: "vpntoris-route-conflict-\(decoded.target)") }
        } catch { self.error = error.localizedDescription; result = nil }
    }
}

// MARK: - Usage

struct UsagePage: View {
    struct Bucket: Identifiable, Equatable { var id: Date { start }; let start: Date; let received: UInt64; let sent: UInt64 }
    let api: ControllerAPI
    @State private var profiles: [AnalyticsProfile] = []
    @State private var selection = ""
    @State private var hourly = false
    @State private var hourlyDays = 7
    @State private var dailyDays = 90
    @State private var savedRetention = [7, 90]
    @State private var hovered: Bucket?
    @State private var confirmClear = false
    @State private var loaded = false
    @Environment(\.surface) private var surface

    private var profile: AnalyticsProfile? { profiles.first { $0.name == selection } ?? profiles.first }

    var body: some View {
        Form {
            if let profile {
                let buckets = Self.buckets(hourly ? profile.hourly : profile.daily, hourly: hourly)
                Section {
                    HStack {
                        // Kept out of the toolbar: there its glass stretches over the page.
                        Picker("Profile", selection: $selection) { ForEach(profiles) { Text($0.name).tag($0.name) } }.labelsHidden().fixedSize()
                        Spacer(minLength: 8)
                        NativeSegmentedPicker(label: String(localized: "Period"), choices: [(String(localized: surface == .panel ? "24 hours" : "Last 24 hours"), true), (String(localized: surface == .panel ? "30 days" : "Last 30 days"), false)], selection: $hourly, width: surface == .panel ? 160 : 240)
                            .frame(width: surface == .panel ? 160 : 240, height: 28)
                    }
                    HStack(alignment: .top, spacing: 24) {
                        figure("Downloaded", Format.bytes(hovered?.received ?? buckets.reduce(0) { $0 + $1.received }), Theme.download)
                        figure("Uploaded", Format.bytes(hovered?.sent ?? buckets.reduce(0) { $0 + $1.sent }), Theme.upload)
                        if let hovered { Text(label(hovered.start)).foregroundStyle(.secondary) }
                        Spacer(minLength: 0)
                    }
                    chart(buckets).frame(height: surface == .panel ? 150 : 200)
                }
                Section("All time") {
                    LabeledContent("Downloaded", value: Format.bytes(profile.received))
                    LabeledContent("Uploaded", value: Format.bytes(profile.sent))
                    LabeledContent("Reconnects", value: "\(profile.reconnects)")
                }
                ranking("Top destinations", profile.destinations)
                ranking("Top apps", profile.processes)
            } else {
                Section { EmptyHint(icon: "chart.bar", title: loaded ? "No traffic history yet" : "Loading…", message: loaded ? "Totals appear after a VPN transfers data." : "").frame(height: 220) }
            }
            Section {
                Stepper(value: $hourlyDays, in: 1...30) { LabeledContent("Keep hourly data", value: String(format: String(localized: "%d days"), hourlyDays)) }
                Stepper(value: $dailyDays, in: 7...365) { LabeledContent("Keep daily data", value: String(format: String(localized: "%d days"), dailyDays)) }
                HStack {
                    Button("Clear Usage Data…", role: .destructive) { confirmClear = true }.disabled(profiles.isEmpty)
                    Spacer()
                    Button("Save") { Task { await saveRetention() } }.disabled([hourlyDays, dailyDays] == savedRetention)
                }
            } header: { Text("Storage") } footer: { Text("Usage is recorded only on this Mac.") }
        }.pageForm().task { await load() }
            .pageToolbar { Button { Task { await load() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }.help("Refresh") }
            .confirmationDialog("Clear all usage data?", isPresented: $confirmClear) { Button("Clear Usage Data", role: .destructive) { Task { await clear() } } } message: { Text("Totals for every connection are erased. This cannot be undone.") }
    }

    private func figure(_ title: LocalizedStringKey, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9); Text(title).foregroundStyle(.secondary) }.font(.callout)
            Text(value).font(.title2.weight(.semibold).monospacedDigit())
        }
    }

    private func chart(_ buckets: [Bucket]) -> some View {
        let unit: Calendar.Component = hourly ? .hour : .day
        let end = Calendar.current.dateInterval(of: unit, for: Date())!.end
        let start = Calendar.current.date(byAdding: unit, value: hourly ? -24 : -30, to: end)!
        return Chart(buckets) { bucket in
            BarMark(x: .value("Time", bucket.start, unit: unit), y: .value("Downloaded", Double(bucket.received)), width: .ratio(0.62))
                .foregroundStyle(Theme.download).opacity(hovered == nil || hovered == bucket ? 1 : 0.4)
            BarMark(x: .value("Time", bucket.start, unit: unit), y: .value("Uploaded", Double(bucket.sent)), width: .ratio(0.62))
                .foregroundStyle(Theme.upload).opacity(hovered == nil || hovered == bucket ? 1 : 0.4)
        }
        .chartXScale(domain: start...end)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: surface == .panel ? 4 : 6)) { _ in AxisValueLabel(format: hourly ? Date.FormatStyle(locale: Format.appLocale).hour() : Date.FormatStyle(locale: Format.appLocale).day().month(.abbreviated)) } }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in AxisGridLine(stroke: .init(lineWidth: 0.5)); AxisValueLabel { if let amount = value.as(Double.self) { Text(Format.bytes(UInt64(max(0, amount)))) } } } }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                    guard case .active(let point) = phase, let date: Date = proxy.value(atX: point.x - geometry[proxy.plotAreaFrame].minX) else { hovered = nil; return }
                    hovered = buckets.first { Calendar.current.isDate($0.start, equalTo: date, toGranularity: unit) }
                }
            }
        }
    }

    @ViewBuilder private func ranking(_ title: LocalizedStringKey, _ values: [String: Int]) -> some View {
        if !values.isEmpty {
            let top = values.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(6)
            let peak = max(top.first?.value ?? 1, 1)
            Section(title) {
                ForEach(Array(top), id: \.key) { item in
                    HStack(spacing: 12) {
                        Text(item.key).lineLimit(1).truncationMode(.middle).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        GeometryReader { space in Capsule().fill(Theme.download.opacity(0.75)).frame(width: max(3, space.size.width * CGFloat(item.value) / CGFloat(peak))).frame(maxHeight: .infinity, alignment: .center) }.frame(width: surface == .panel ? 64 : 140, height: 6)
                        Text("\(item.value)").monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                    }
                }
            }
        }
    }

    static func buckets(_ values: [String: AnalyticsTraffic], hourly: Bool) -> [Bucket] {
        let days = DateFormatter()
        days.locale = Locale(identifier: "en_US_POSIX")
        days.dateFormat = "yyyy-MM-dd"
        let hours = ISO8601DateFormatter()
        let oldest = Date().addingTimeInterval(hourly ? -86_400 : -30 * 86_400)
        return values.compactMap { key, value in (hourly ? hours.date(from: key) : days.date(from: key)).map { Bucket(start: $0, received: value.received, sent: value.sent) } }
            .filter { $0.start > oldest }.sorted { $0.start < $1.start }
    }

    private func label(_ date: Date) -> String { hourly ? "\(Format.day(date)), \(Format.time(date))" : Format.day(date) }
    private func load() async {
        if let next = try? await api.get([AnalyticsProfile].self, "api/analytics") {
            profiles = next.sorted { $0.received + $0.sent > $1.received + $1.sent }
            if !profiles.contains(where: { $0.name == selection }) { selection = profiles.first?.name ?? "" }
        }
        if let settings = try? await api.get(AnalyticsSettings.self, "api/analytics-settings") { hourlyDays = settings.hourlyDays; dailyDays = settings.dailyDays; savedRetention = [hourlyDays, dailyDays] }
        loaded = true
    }
    private func clear() async { _ = try? await api.send("DELETE", "api/analytics", [:]); profiles = []; selection = ""; await load() }
    private func saveRetention() async {
        if (try? await api.send("POST", "api/analytics-settings", ["hourlyDays": String(hourlyDays), "dailyDays": String(dailyDays)])) != nil { savedRetention = [hourlyDays, dailyDays] }
    }
}

// MARK: - History

struct HistoryPage: View {
    let app: AppModel
    @State private var entries: [HistoryEntry] = []
    @State private var filter = ""
    @State private var confirmClear = false
    @State private var loaded = false
    @Environment(\.surface) private var surface

    private struct Day: Identifiable { let id: Date; let entries: [(entry: HistoryEntry, date: Date)] }
    private var days: [Day] {
        let parser = ISO8601DateFormatter()
        let dated = entries.filter { filter.isEmpty || $0.profile == filter }.compactMap { entry in parser.date(from: entry.time).map { (entry: entry, date: $0) } }
        return Dictionary(grouping: dated) { Calendar.current.startOfDay(for: $0.date) }.map { Day(id: $0.key, entries: $0.value.sorted { $0.date > $1.date }) }.sorted { $0.id > $1.id }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(days) { day in
                    Section {
                        Card(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(day.entries, id: \.entry.id) { item in
                                    row(item.entry, item.date)
                                    if item.entry.id != day.entries.last?.entry.id { Divider().opacity(0.6).padding(.leading, 40) }
                                }
                            }
                        }.padding(.bottom, 8)
                    } header: { Text(Format.day(day.id)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 6) }
                }
            }.padding(.horizontal, surface == .panel ? 12 : 20).padding(.top, 8).padding(.bottom, 12)
        }
        .scrollIndicators(surface == .panel ? .never : .automatic).fadingBottom(surface == .panel ? 30 : 0)
        .overlay { if entries.isEmpty { EmptyHint(icon: "clock", title: loaded ? "No connections yet" : "Loading…", message: loaded ? "Every time a VPN connects or disconnects, it is listed here." : "") } }
        .floatingTop {
            PageHeader(title: "History") {
                Picker("Profile", selection: $filter) {
                    Text("All connections").tag("")
                    ForEach(Set(entries.map(\.profile)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { Text($0).tag($0) }
                }.labelsHidden().fixedSize().disabled(entries.isEmpty)
                if surface == .panel { clearButton.buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary) }
            }
        }
        .pageToolbar { clearButton }
        .confirmationDialog("Clear connection history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { Task { _ = try? await app.store.controller.send("DELETE", "api/history", [:]); await load() } }
        } message: { Text("“Most used” sorting starts over too. This cannot be undone.") }
        .task { await load() }
    }
    private var clearButton: some View {
        Button { confirmClear = true } label: { Label("Clear History…", systemImage: "trash") }.disabled(entries.isEmpty).help("Clear History…")
    }
    private func row(_ entry: HistoryEntry, _ date: Date) -> some View {
        let connected = entry.event == "connected"
        let moved = entry.received + entry.sent > 0 ? "↓ \(Format.bytes(entry.received))  ↑ \(Format.bytes(entry.sent))" : nil
        return HStack(spacing: 10) {
            Image(systemName: connected ? "arrow.up.right.circle.fill" : "arrow.down.left.circle").font(.system(size: 14)).foregroundStyle(connected ? Theme.live : .secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.profile).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(connected ? "Tunnel opened" : "Tunnel closed").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(Format.time(date)).font(.system(size: 12).monospacedDigit())
                if let moved { Text(verbatim: moved).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary) }
            }
        }.padding(.horizontal, 12).padding(.vertical, 7).contentShape(Rectangle())
            .onTapGesture { if surface == .panel, app.store.profiles.contains(where: { $0.name == entry.profile }) { app.push(.detail(entry.profile)) } }
    }
    private func load() async {
        if let next = try? await app.store.controller.get([HistoryEntry].self, "api/history") { entries = next; app.organizer.apply(next) }
        loaded = true
    }
}

// MARK: - Logs

struct LogsPage: View {
    @ObservedObject var store: VPNStore
    @ObservedObject var model: ManagementModel
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Logs") {
                Picker("Profile", selection: $model.logProfile) {
                    if model.logProfile.isEmpty { Text("Choose a connection").tag("") }
                    ForEach(store.profiles.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { Text($0).tag($0) }
                }.labelsHidden().fixedSize()
            }
            Divider()
            LogReader(store: store, name: model.logProfile)
        }
    }
}

struct LogReader: View {
    let store: VPNStore
    let name: String
    @State private var text = ""
    @State private var failure = ""
    @State private var copied = false
    @Environment(\.surface) private var surface

    var body: some View {
        LogTextView(text: text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if name.isEmpty { EmptyHint(icon: "text.alignleft", title: "Choose a connection", message: "Pick a profile above to read what its VPN engine reported.") }
                else if !failure.isEmpty { EmptyHint(icon: "exclamationmark.triangle", title: "Log unavailable", message: "\(failure)") }
                else if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { EmptyHint(icon: "text.alignleft", title: "Nothing logged yet", message: "Connect this VPN and its messages appear here.") }
            }
            .overlay(alignment: .bottomTrailing) {
                // The window has the same button in its toolbar.
                if !text.isEmpty, surface == .panel {
                    Button {
                        Clipboard.copy(text)
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(1.4)); copied = false }
                    } label: { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") }
                        .nativeGlassButton().controlSize(.large).padding(14)
                }
            }
            .pageToolbar { Button { Clipboard.copy(text) } label: { Label("Copy", systemImage: "doc.on.doc") }.disabled(text.isEmpty).help("Copy") }
            .task(id: name) {
                text = ""; failure = ""
                while !Task.isCancelled, !name.isEmpty {
                    do { let next = try await store.controller.text("api/logs", ["name": name]); if next != text { text = next }; failure = "" }
                    catch { if !Task.isCancelled { failure = error.localizedDescription } }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
    }
}

/// AppKit text keeps long logs responsive and brings ⌘F for free.
struct LogTextView: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.drawsBackground = false
            view.usesFindBar = true
            view.isIncrementalSearchingEnabled = true
            view.textContainerInset = NSSize(width: 14, height: 14)
        }
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        let follows = view.visibleRect.maxY >= view.bounds.maxY - 40
        view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular), .foregroundColor: NSColor.labelColor]))
        if follows { view.scrollToEndOfDocument(nil) }
    }
}

// MARK: - General

struct GeneralPage: View {
    let app: AppModel
    @AppStorage("display.showPopoverTraffic") private var showPopoverTraffic = true
    @AppStorage("display.showMenuBarTraffic") private var showMenuBarTraffic = false
    @AppStorage("appLanguage") private var language = "system"
    @State private var restartRequired = false
    @State private var confirmReset = false
    @Environment(\.surface) private var surface
    var body: some View {
        if surface == .panel { form.floatingTop { PageHeader(title: "Settings") { EmptyView() } } } else { form }
    }

    private func link(_ title: LocalizedStringKey, _ icon: String, _ page: PanelPage) -> some View {
        Button { app.push(page) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 20)
                Text(title)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var form: some View {
        Form {
            if surface == .panel {
                Section {
                    link("Notifications", "bell", .notifications)
                    link("Backup", "externaldrive", .backup)
                    link("Terminal", "terminal", .terminal)
                    link("About", "info.circle", .about)
                }
            }
            Section("Traffic") {
                Toggle(isOn: $showPopoverTraffic) { Text("Show traffic in the panel"); Text("Speed and a small graph under each live connection.") }
                Toggle(isOn: $showMenuBarTraffic) { Text("Show speed in the menu bar"); Text(verbatim: "↓ \(Format.rate(1_200_000))  ↑ \(Format.rate(340_000))") }
            }
            Section("Language") {
                Picker("Application language", selection: $language) { Text("System Default").tag("system"); Text(verbatim: "English").tag("en"); Text(verbatim: "Türkçe").tag("tr") }
                    .onChange(of: language) { value in
                        if value == "system" { UserDefaults.standard.removeObject(forKey: "AppleLanguages") } else { UserDefaults.standard.set([value], forKey: "AppleLanguages") }
                        restartRequired = true
                    }
                if restartRequired { HStack { Text("Restart VPNToris to apply the language change.").foregroundStyle(.secondary); Spacer(); Button("Restart Now", action: restart) } }
            }
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) { Text("Reset all connections"); Text("Stops every tunnel, code prompt, route and reconnect attempt. Profiles are kept.").font(.callout).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Reset…", role: .destructive) { confirmReset = true }.disabled(app.store.isPreview)
                }
            } header: { Text("Troubleshooting") }
            if surface == .panel {
                Section {
                    HStack {
                        Button("Open Large Window") { app.open(.connections) }
                        Spacer()
                        Button("Quit VPNToris") { NSApplication.shared.terminate(nil) }
                    }
                }
            }
        }.pageForm()
            .onChange(of: showPopoverTraffic) { _ in NotificationCenter.default.post(name: DisplayPreferences.didChange, object: nil) }
            .onChange(of: showMenuBarTraffic) { _ in NotificationCenter.default.post(name: DisplayPreferences.didChange, object: nil) }
            .alert("Reset all connections?", isPresented: $confirmReset) {
                Button("Cancel", role: .cancel) {}
                Button("Reset", role: .destructive) { Task { await app.store.resetConnections() } }
            } message: { Text("All VPN tunnels, pending OTP prompts, routes and reconnect attempts will be stopped. Profiles will not be deleted.") }
    }
    private func restart() { let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/open"); process.arguments = ["-n", Bundle.main.bundlePath]; try? process.run(); NSApplication.shared.terminate(nil) }
}

// MARK: - Notifications

struct NotificationsPage: View {
    @AppStorage("notifications.connect") private var connect = true
    @AppStorage("notifications.disconnect") private var disconnect = true
    @AppStorage("notifications.reconnect") private var reconnect = true
    @AppStorage("notifications.gateway") private var gateway = true
    @AppStorage("notifications.otp") private var otp = true
    @AppStorage("notifications.routeConflict") private var routeConflict = true
    @AppStorage("notifications.update") private var update = true
    @AppStorage("notifications.sound") private var sound = true
    @AppStorage("notifications.quietEnabled") private var quietEnabled = false
    @AppStorage("notifications.quietStart") private var quietStart = 22
    @AppStorage("notifications.quietEnd") private var quietEnd = 8
    var body: some View {
        Form {
            Section("Tell me when") {
                Toggle("A VPN connects", isOn: $connect)
                Toggle("A VPN disconnects", isOn: $disconnect)
                Toggle("A dropped VPN reconnects", isOn: $reconnect)
                Toggle("A verification code is needed", isOn: $otp)
                Toggle("A backup gateway takes over", isOn: $gateway)
                Toggle("Two VPNs claim the same address", isOn: $routeConflict)
                Toggle("An update is available", isOn: $update)
            }
            Section {
                Toggle("Play sounds", isOn: $sound)
                Toggle("Mute sounds during quiet hours", isOn: $quietEnabled).disabled(!sound)
                if quietEnabled {
                    hourPicker("From", $quietStart)
                    hourPicker("To", $quietEnd)
                }
            } header: { Text("Sound") } footer: { Text("Notifications remain visible; only their sound is muted.") }
            Section { Button("Open System Settings…") { if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) } } }
        }.pageForm()
    }
    private func hourPicker(_ title: LocalizedStringKey, _ value: Binding<Int>) -> some View {
        Picker(title, selection: value) { ForEach(0..<24, id: \.self) { Text(verbatim: String(format: "%02d:00", $0)).tag($0) } }.disabled(!sound)
    }
}

// MARK: - Backup

struct BackupPage: View {
    @ObservedObject var store: VPNStore
    @State private var encrypted = false
    @State private var includeSecrets = false
    @State private var password = ""
    @State private var confirmation = ""
    @State private var importPassword = ""
    @State private var pendingImport: Data?
    @State private var pendingProfiles: [VPNProfile]?
    @State private var status: (text: String, failed: Bool)?
    @State private var working = false
    var body: some View {
        Form {
            Section {
                Toggle("Encrypt backup", isOn: $encrypted).onChange(of: encrypted) { value in if !value { includeSecrets = false; password = ""; confirmation = "" } }
                if encrypted {
                    Toggle("Include passwords and pre-shared keys", isOn: $includeSecrets)
                    SecureField("Backup password", text: $password, prompt: Text("At least 8 characters"))
                    SecureField("Confirm password", text: $confirmation)
                    if !confirmation.isEmpty && password != confirmation { Text("The passwords do not match.").foregroundStyle(Theme.failure) }
                }
                HStack { Spacer(); if working { ProgressView().controlSize(.small) }; Button("Export…") { Task { await exportBackup() } }.disabled(working || encrypted && (password.count < 8 || password != confirmation)) }
            } header: { Text("Export") } footer: { Text(encrypted ? "Saved as an AES-256 encrypted .vpntoris file." : "Profiles and IP notes, without passwords, as a readable JSON file.") }
            Section {
                HStack { Text("Backup file"); Spacer(); Button("Choose Backup…", action: chooseBackup) }
                if pendingImport != nil {
                    SecureField("Backup password", text: $importPassword).onSubmit { Task { await restoreEncrypted() } }
                    HStack { Spacer(); Button("Cancel") { pendingImport = nil; importPassword = "" }; Button("Decrypt") { Task { await restoreEncrypted() } }.disabled(working || importPassword.isEmpty) }
                }
            } header: { Text("Restore") } footer: { Text("Existing profiles with the same name are replaced. Others stay as they are.") }
            if let status { Section { Label(status.text, systemImage: status.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(status.failed ? Theme.failure : Theme.live) } }
        }.pageForm()
            .alert("Restore these profiles?", isPresented: Binding(get: { pendingProfiles != nil }, set: { if !$0 { pendingProfiles = nil } })) {
                Button("Cancel", role: .cancel) { pendingProfiles = nil }
                Button("Restore") { restore() }
            } message: { Text(restoreSummary) }
    }

    /// Restoring overwrites, so say exactly what is about to be replaced.
    private var restoreSummary: String {
        guard let pendingProfiles else { return "" }
        let replaced = pendingProfiles.map(\.name).filter { store.storedProfile(named: $0) != nil }
        let total = String(format: String(localized: "%d profiles in this backup."), pendingProfiles.count)
        return replaced.isEmpty ? total : total + " " + String(format: String(localized: "These will be replaced: %@"), replaced.joined(separator: ", "))
    }
    private func restore() {
        guard let profiles = pendingProfiles else { return }
        pendingProfiles = nil
        do { try store.restoreProfiles(profiles); status = (String(format: String(localized: "%d profiles restored."), profiles.count), false) }
        catch { status = (error.localizedDescription, true) }
    }
    private func exportBackup() async {
        working = true
        defer { working = false }
        do {
            let profiles = try store.backupProfiles(includeSecrets: encrypted && includeSecrets)
            let plain = try JSONEncoder.pretty.encode(profiles)
            let exportPassword = password
            let data = encrypted ? try await Task.detached { try BackupCrypto.encrypt(plain, password: exportPassword) }.value : plain
            let panel = NSSavePanel()
            panel.allowedContentTypes = encrypted ? [.data] : [.json]
            panel.nameFieldStringValue = encrypted ? "VPNToris-Backup.vpntoris" : "VPNToris-Profiles.json"
            if let url = FileDialog.run(panel) { try data.write(to: url, options: .atomic); status = (String(localized: "Backup saved successfully."), false) }
        } catch { status = (error.localizedDescription, true) }
    }
    private func chooseBackup() {
        guard let url = FileDialog.open([.json, .data]) else { return }
        do {
            let data = try Data(contentsOf: url)
            status = nil
            if let profiles = try? JSONDecoder().decode([VPNProfile].self, from: data) { pendingProfiles = profiles; pendingImport = nil }
            else if (try? JSONDecoder().decode(BackupEnvelope.self, from: data)) != nil { pendingImport = data; importPassword = "" }
            else { throw NSError(domain: "VPNToris", code: 12, userInfo: [NSLocalizedDescriptionKey: String(localized: "This file is not a VPNToris backup.")]) }
        } catch { status = (error.localizedDescription, true) }
    }
    private func restoreEncrypted() async {
        guard let pendingImport else { return }
        working = true
        defer { working = false }
        let password = importPassword
        do {
            let plain = try await Task.detached { try BackupCrypto.decrypt(pendingImport, password: password) }.value
            pendingProfiles = try JSONDecoder().decode([VPNProfile].self, from: plain)
            self.pendingImport = nil; importPassword = ""; status = nil
        } catch { status = (String(localized: "Wrong password or damaged backup."), true) }
    }
}

// MARK: - Terminal

struct TerminalPage: View {
    @State private var status = ""
    @State private var installed = false
    private let commands: [(LocalizedStringKey, String)] = [
        ("Show status", "vpntorisctl status"),
        ("List profiles", "vpntorisctl profiles"),
        ("Connect", "VPNTORIS_PASSWORD='…' vpntorisctl connect 'Profile Name'"),
        ("Connect with IPsec", "VPNTORIS_PASSWORD='…' VPNTORIS_PSK='…' vpntorisctl connect 'IPsec Profile'"),
        ("Disconnect", "vpntorisctl disconnect 'Profile Name'"),
        ("Active routes", "vpntorisctl routes"),
        ("Live connections", "vpntorisctl flows"),
        ("Test an address", "vpntorisctl check-route 10.0.0.8"),
        ("Read logs", "vpntorisctl logs 'Profile Name'")
    ]
    private let touchIDCommand = "sudo sh -c 'touch /etc/pam.d/sudo_local; grep -q \"^[[:space:]]*auth[[:space:]].*pam_tid\\.so\" /etc/pam.d/sudo_local || printf \"auth       sufficient     pam_tid.so\\n\" >> /etc/pam.d/sudo_local' && sudo -k && sudo true"
    private let helperCommand = "sudo \"/Applications/VPNToris.app/Contents/MacOS/vpntoris-route-helper\" install \"$(id -u)\""
    private var touchIDEnabled: Bool {
        guard let text = try? String(contentsOfFile: "/etc/pam.d/sudo_local", encoding: .utf8) else { return false }
        return text.split(separator: "\n").contains { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") && $0.contains("pam_tid.so") }
    }
    var body: some View {
        Form {
            Section {
                HStack {
                    Label { Text(installed ? "vpntorisctl is installed" : "vpntorisctl is not installed") } icon: { Image(systemName: installed ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(installed ? Theme.live : .secondary) }
                    Spacer()
                    if !installed { Button("Install") { status = CLIInstaller.installIfPossible(); refresh() } }
                }
                if !status.isEmpty && !installed { Text(status).foregroundStyle(.secondary); command(nil, CLIInstaller.terminalCommand) }
            } header: { Text("Command line tool") } footer: { Text("Keep VPNToris running while you use it.") }
            Section { ForEach(commands, id: \.1) { command($0.0, $0.1) } } header: { Text("Common Commands") } footer: { Text("Passwords and pre-shared keys passed through environment variables are sent only to the localhost controller. They are not command-line arguments and are not written into the profile JSON file.") }
            Section {
                LabeledContent("Status") { Text(touchIDEnabled ? "Enabled on this Mac" : "Not enabled").foregroundStyle(touchIDEnabled ? Theme.live : .secondary) }
                command("Turn on Touch ID for sudo", touchIDCommand)
                command("Install the route helper", helperCommand)
                Button("Open Terminal") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")) }
            } header: { Text("Touch ID for sudo") } footer: { Text("Keeps your existing PAM settings and survives macOS updates. Both commands are run once, by you, in Terminal.") }
        }.pageForm().onAppear(perform: refresh)
    }
    private func refresh() { installed = FileManager.default.fileExists(atPath: CLIInstaller.destination.path) }
    private func command(_ title: LocalizedStringKey?, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                if let title { Text(title) }
                Text(verbatim: value).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
            }.frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(value: value)
        }
    }
}

// MARK: - About

struct AboutPage: View {
    let app: AppModel
    @ObservedObject var updater: UpdateChecker
    @State private var exporting = false
    @State private var failure = ""
    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    BrandIcon(size: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: "VPNToris").font(.title2.weight(.semibold))
                        Text(String(format: String(localized: "Version %@"), updater.currentVersion)).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }.padding(.vertical, 4)
            }
            Section("Updates") {
                HStack(spacing: 8) {
                    if updater.checking || updater.downloading { ProgressView().controlSize(.small) }
                    Text(updater.state)
                }
                if let release = updater.release { Link("Release Notes", destination: release.htmlUrl) }
                HStack {
                    Button("Check Again") { Task { await updater.check() } }.disabled(updater.checking || updater.downloading)
                    Spacer()
                    if let file = updater.downloadedFile { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
                    else if updater.updateAvailable { Button("Download and Verify") { Task { await updater.download() } }.disabled(updater.downloading) }
                }
            }
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) { Text("Diagnostic report"); Text("A zip file for troubleshooting connection problems.").font(.callout).foregroundStyle(.secondary) }
                    Spacer()
                    if exporting { ProgressView().controlSize(.small) }
                    Button("Export…") { Task { await exportDiagnostics() } }.disabled(exporting || app.store.isPreview)
                }
                if !failure.isEmpty { Text(failure).foregroundStyle(Theme.failure) }
            } header: { Text("Support") }
        }.pageForm()
    }
    private func exportDiagnostics() async {
        exporting = true
        defer { exporting = false }
        do {
            let data = try await app.store.controller.send("GET", "api/diagnostics", [:])
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.zip]
            panel.nameFieldStringValue = "VPNToris-Diagnostics-\(ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")).zip"
            if let url = FileDialog.run(panel) { try data.write(to: url, options: .atomic) }
        } catch { failure = error.localizedDescription }
    }
}
