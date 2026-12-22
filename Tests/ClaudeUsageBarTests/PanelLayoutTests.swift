import SwiftUI
import Testing
@testable import ClaudeUsageBar

/// The panel's height. A menu bar window offers as little height as its content accepts, so these
/// offer none: a panel that merely fits what it's offered collapses to its buttons.
@MainActor
struct PanelLayoutTests {
    private func height(maxHeight: CGFloat) -> CGFloat {
        let store = UsageStore(scanner: LogScanner(root: URL(fileURLWithPath: "/nonexistent")),
                               defaults: UserDefaults(suiteName: "ClaudeUsageBarTests-panel")!, autoRefresh: false)
        let panel = UsagePanel(maxHeight: maxHeight).environmentObject(store)
        return NSHostingController(rootView: panel).sizeThatFits(in: CGSize(width: 340, height: 0)).height
    }

    @Test func showsEverythingWhenThereIsRoom() {
        #expect(height(maxHeight: 5000) > 450)
    }

    @Test func neverGrowsPastTheScreen() {
        #expect(height(maxHeight: 400) == 400)
    }
}
