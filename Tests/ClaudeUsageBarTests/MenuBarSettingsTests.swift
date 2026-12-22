import Foundation
import Testing
@testable import ClaudeUsageBar

struct MenuBarSettingsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func figures(_ top: MenuBarSettings.Top, _ bottom: MenuBarSettings.Bottom, plan: Bool = true, sessionReset: Bool = false) -> [String?] {
        let reading = PlanUsage(limits: [
            .init(id: "session", title: "", percent: 12, resetsAt: now.addingTimeInterval(sessionReset ? -1 : 60)),
            .init(id: "weekly_all", title: "", percent: 34, resetsAt: nil),
        ], weeklyByApp: [], fetched: now)
        let shown = MenuBarSettings(top: top, bottom: bottom).figures(plan: plan ? reading : nil, today: Usage(output: 385_000, cost: 28.47), now: now)
        return [shown.top, shown.bottom]
    }

    @Test func showsTheChosenFigures() {
        #expect(figures(.highest, .tokens) == ["34%", "385K"])
        #expect(figures(.session, .cost) == ["12%", "$28"])
        #expect(figures(.weekly, .nothing) == ["34%", nil])
        #expect(figures(.nothing, .tokens) == [nil, "385K"])
        #expect(figures(.nothing, .nothing) == [nil, nil])
    }

    @Test func neverShowsAnOldLimit() {
        #expect(figures(.highest, .tokens, plan: false) == [nil, "385K"])
        #expect(figures(.session, .tokens, sessionReset: true) == [nil, "385K"])
        #expect(figures(.session, .nothing, sessionReset: true) == ["–", nil], "something to click on, but no figure")
    }

    @Test func dollarsStayShort() {
        #expect([0, 3.417, 9.99, 9.996, 128.4, 999.4, 999.6, 12_345].map(Format.dollars)
                == ["$0.00", "$3.42", "$9.99", "$10", "$128", "$999", "$1.0K", "$12.3K"])
    }
}
