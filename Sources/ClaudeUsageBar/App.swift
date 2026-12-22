import SwiftUI

@main
struct ClaudeUsageBarApp: App {
    @StateObject private var store = UsageStore()

    var body: some Scene {
        MenuBarExtra {
            UsagePanel()
                .environmentObject(store)
        } label: {
            // Only a current plan reading: never old percentages that look live.
            let figures = store.menuBar.figures(plan: store.currentPlan, today: store.summary.today)
            if let top = figures.top, let bottom = figures.bottom {
                Image(nsImage: MenuBarLabel.image(top: top, bottom: bottom))
            } else if let only = figures.top ?? figures.bottom {
                Text("\(Image(systemName: "sparkle")) \(only)")
            } else {
                Image(systemName: "sparkle")
            }
        }
        .menuBarExtraStyle(.window)
    }
}
