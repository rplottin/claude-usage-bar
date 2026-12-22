import SwiftUI
import Testing
@testable import ClaudeUsageBar

/// The panel's height. A menu bar window offers as little height as its content accepts, so these
/// offer none: a panel that merely fits what it's offered collapses to its buttons.
@MainActor
final class PanelLayoutTests {
    private let temporary = TemporaryDefaults()
    private var defaults: UserDefaults { temporary.defaults }

    private func height(maxHeight: CGFloat = 5000) -> CGFloat {
        let store = UsageStore(scanner: LogScanner(root: URL(fileURLWithPath: "/nonexistent")), defaults: defaults, autoRefresh: false)
        let panel = UsagePanel(maxHeight: maxHeight).environmentObject(store).defaultAppStorage(defaults)
        return NSHostingController(rootView: panel).sizeThatFits(in: CGSize(width: 340, height: 0)).height
    }

    private func setSections(open: Bool) {
        for key in ["types", "days", "history"] { defaults.set(open, forKey: "section.\(key)") }
    }

    @Test func showsEverythingWhenThereIsRoom() {
        setSections(open: true)
        #expect(height() > 550)
    }

    @Test func neverGrowsPastTheScreen() {
        setSections(open: true)
        #expect(height(maxHeight: 400) == 400)
    }

    @Test(arguments: [("types", 70.0), ("days", 100), ("history", 120)])
    func closingASectionMakesThePanelShorter(key: String, by atLeast: CGFloat) {
        setSections(open: true)
        let open = height()
        defaults.set(false, forKey: "section.\(key)")
        #expect(height() <= open - atLeast)
    }

    @Test(arguments: ["types", "days", "history"])
    func sectionsCanBeHidden(key: String) {
        setSections(open: false)
        let shown = height()
        defaults.set(false, forKey: "shown.\(key)")
        #expect(height() <= shown - 25, "its title goes too, and the space around it")
    }

    @Test func tokenTypesAndHistoryStartClosed() {
        let atFirst = height()
        setSections(open: false)
        defaults.set(true, forKey: "section.days")
        #expect(height() == atFirst)
    }
}
