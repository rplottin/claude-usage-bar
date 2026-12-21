import SwiftUI

@main
struct ClaudeUsageBarApp: App {
    @StateObject private var store = UsageStore()

    var body: some Scene {
        MenuBarExtra {
            UsagePanel()
                .environmentObject(store)
        } label: {
            Text("\(Image(systemName: "sparkle")) \(Format.tokens(store.summary.today.total))")
        }
        .menuBarExtraStyle(.window)
    }
}
