import SwiftUI

@main
struct ClaudeUsageBarApp: App {
    @StateObject private var store = UsageStore()

    var body: some Scene {
        MenuBarExtra {
            UsagePanel()
                .environmentObject(store)
        } label: {
            // Today's Claude Code output tokens, under the plan limit closest to running out while that
            // reading is current: never old percentages that look live.
            let tokens = Format.tokens(store.summary.today.output)
            if let percent = store.currentPlan?.menuTitle() {
                Image(nsImage: MenuBarLabel.image(percent: percent, tokens: tokens))
            } else {
                Text("\(Image(systemName: "sparkle")) \(tokens)")
            }
        }
        .menuBarExtraStyle(.window)
    }
}
