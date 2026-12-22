import ServiceManagement
import SwiftUI

/// The parts of the panel that can be opened, closed and hidden.
enum PanelSection: String, CaseIterable {
    case types, days, history, models, projects, sessions, cost

    var title: String {
        switch self {
        case .types: return "Today by token type"
        case .days: return "Last 7 days"
        case .history: return "History"
        case .models: return "Models today"
        case .projects: return "Projects, last 7 days"
        case .sessions: return "Sessions, last 7 days"
        case .cost: return "Estimated API cost"
        }
    }

    var opensAtFirst: Bool { [.days, .models, .projects].contains(self) }
    var openKey: String { "section.\(rawValue)" }
    var shownKey: String { "shown.\(rawValue)" }
}

/// A plain window rather than SwiftUI's Settings scene, which an app without a Dock icon can't
/// reliably open on every macOS version this supports.
@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show(_ store: UsageStore) {
        let window = window ?? {
            let new = NSWindow(contentViewController: NSHostingController(rootView: SettingsView().environmentObject(store)))
            new.title = "Claude Usage Settings"
            new.styleMask = [.titled, .closable]
            new.isReleasedWhenClosed = false
            new.center()
            return new
        }()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless() // macOS may not let the app activate, but it shouldn't open behind others
    }
}

struct SettingsView: View {
    @EnvironmentObject private var store: UsageStore
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("Menu bar") {
                Picker("Top line", selection: $store.menuBar.top) {
                    Text("Highest limit").tag(MenuBarSettings.Top.highest)
                    Text("Session limit").tag(MenuBarSettings.Top.session)
                    Text("Weekly limit").tag(MenuBarSettings.Top.weekly)
                    Text("Nothing").tag(MenuBarSettings.Top.nothing)
                }
                Picker("Bottom line", selection: $store.menuBar.bottom) {
                    Text("Output tokens today").tag(MenuBarSettings.Bottom.tokens)
                    Text("Estimated cost today").tag(MenuBarSettings.Bottom.cost)
                    Text("Nothing").tag(MenuBarSettings.Bottom.nothing)
                }
            }

            Section("Notifications") {
                Toggle("Send notifications", isOn: Binding(get: { store.alertsOn }, set: { store.setAlerts($0) }))
                if store.alertsBlocked { NotificationsBlocked() }
                Group {
                    Picker("First alert", selection: $store.alertSettings.first) {
                        ForEach(AlertSettings.choices, id: \.self) { Text("\($0)%").tag($0) }
                    }
                    Picker("Second alert", selection: $store.alertSettings.second) {
                        Text("None").tag(Int?.none)
                        ForEach(AlertSettings.choices, id: \.self) { Text("\($0)%").tag(Int?.some($0)) }
                    }
                    Toggle("Session limit", isOn: $store.alertSettings.session)
                    Toggle("Weekly limit", isOn: $store.alertSettings.weekly)
                    Toggle("Extra usage", isOn: $store.alertSettings.extraUsage)
                    Toggle("When on course to run out", isOn: $store.alertSettings.forecast)
                    Toggle("Summary when the weekly limit resets", isOn: $store.alertSettings.weekSummary)
                }
                .disabled(!store.alertsOn)
            }

            Section("Show in the panel") {
                ForEach(PanelSection.allCases, id: \.self) { ShownToggle(section: $0) }
            }

            Section {
                Toggle("Launch at login", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 620)
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct ShownToggle: View {
    let section: PanelSection
    @AppStorage private var isShown: Bool

    init(section: PanelSection) {
        self.section = section
        _isShown = AppStorage(wrappedValue: true, section.shownKey)
    }

    var body: some View { Toggle(section.title, isOn: $isShown) }
}

struct NotificationsBlocked: View {
    var body: some View {
        HStack {
            Text("macOS is blocking this app's notifications.").font(.caption).foregroundStyle(.orange)
            Spacer()
            Button("Open Settings…") {
                let id = Bundle.main.bundleIdentifier ?? ""
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!)
            }
            .controlSize(.small)
        }
    }
}
