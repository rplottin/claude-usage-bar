import SwiftUI

@main
struct ClaudeUsageBarApp: App {
    @StateObject private var store = UsageStore()

    var body: some Scene {
        MenuBarExtra {
            UsagePanel()
                .environmentObject(store)
        } label: {
            // Plan limits (session · weekly) when available, otherwise today's Claude Code tokens.
            let text = store.plan?.menuTitle ?? Format.tokens(store.summary.today.total)
            Text("\(Image(systemName: "sparkle")) \(text)")
        }
        .menuBarExtraStyle(.window)
    }
}
