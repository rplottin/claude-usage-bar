import SwiftUI

@main
struct ClaudeUsageBarApp: App {
    @StateObject private var store = UsageStore()

    var body: some Scene {
        MenuBarExtra {
            UsagePanel()
                .environmentObject(store)
        } label: {
            // The plan limit closest to running out while the reading is current, otherwise
            // today's Claude Code tokens: never old percentages that look live.
            let text = store.currentPlan?.menuTitle() ?? Format.tokens(store.summary.today.total)
            Text("\(Image(systemName: "sparkle")) \(text)")
        }
        .menuBarExtraStyle(.window)
    }
}
