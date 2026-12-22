import Foundation
import Testing
@testable import ClaudeUsageBar

struct WeekSummaryTests {
    private let reset = Date(timeIntervalSince1970: 1_800_000_000)

    private func summary(_ entries: (daysBefore: Double, project: String, millions: Int, model: String)...) -> WeekSummary {
        WeekSummary(.init(resetsAt: reset, peak: 34.4), entries: entries.map {
            Entry(key: UUID().uuidString, date: reset.addingTimeInterval(-$0.daysBefore * 86400), model: $0.model, project: $0.project,
                  usage: Usage(output: $0.millions * 1_000_000))
        })
    }

    @Test func coversExactlyThePlanWeek() {
        let s = summary((7.001, "before", 9, "claude-opus-5-6"), (7, "a", 1, "claude-opus-5-6"), (3, "b", 2, "claude-opus-5-6"), (0, "after", 9, "claude-opus-5-6"))
        #expect(s.output == 3_000_000)
        #expect(s.cost == 60)
        #expect(s.busiestProject == "b")
        #expect(s.alert.title == "Your Claude week: 34% of the weekly limit")
        #expect(s.alert.body == "Claude Code wrote 3.0M tokens on this Mac, most of them in b. That's about $60 at API prices.")
    }

    @Test func saysWhenTheCostIsIncomplete() {
        #expect(summary((1, "a", 1, "claude-opus-5-6"), (1, "a", 1, "mystery")).alert.body.contains("at least $20 "))
    }

    @Test func aWeekWithoutClaudeCode() {
        #expect(summary().alert.body == "No Claude Code usage on this Mac.")
    }
}

/// When the summary is sent, with made-up logs, a hand-moved clock and stand-in notifications.
@MainActor
final class WeekSummarySendingTests {
    @MainActor
    final class World {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var weekEnds = Date(timeIntervalSince1970: 1_800_000_000 + 3600)
        var allowed = true
        private(set) var shown: [String] = []

        func plan() -> PlanUsage {
            PlanUsage(limits: [.init(id: "weekly_all", title: "Weekly", percent: 34, resetsAt: weekEnds)], weeklyByApp: [], fetched: now)
        }
        func show(_ alert: Alert) throws {
            guard allowed else { throw Notifier.Failure.notAllowed }
            shown.append(alert.title)
        }
    }

    private let world = World()
    private let temporary = TemporaryDefaults()
    private let summaryTitle = "Your Claude week: 34% of the weekly limit"

    private func makeStore() -> UsageStore {
        let world = world
        return UsageStore(services: .init(fetchPlan: { await world.plan() }, renewLogin: {}, openLogin: {}, askToNotify: { true },
                                          notify: { try await world.show($0) }, now: { world.now }),
                          scanner: LogScanner(root: URL(fileURLWithPath: "/nonexistent")), defaults: temporary.defaults, autoRefresh: false)
    }

    /// A store that has seen this week's usage, with the week about to end.
    private func storeBeforeTheReset() async -> UsageStore {
        let store = makeStore()
        await store.setAlerts(true).value
        await store.refreshAll().value
        await store.refreshTokens().value
        #expect(world.shown == ["Limit alerts are on"])
        return store
    }

    @Test func isSentOnceWhenTheWeekEnds() async {
        var store = await storeBeforeTheReset()
        world.now += 2 * 3600
        await store.refreshTokens().value
        await store.refreshTokens().value
        store = makeStore()
        await store.refreshTokens().value
        #expect(world.shown == ["Limit alerts are on", summaryTitle])
    }

    @Test func isSentAgainTheNextWeek() async {
        let store = await storeBeforeTheReset()
        world.now += 2 * 3600
        await store.refreshTokens().value
        world.weekEnds += 7 * 86400
        await store.refreshAll().value
        world.now += 7 * 86400
        await store.refreshTokens().value
        #expect(world.shown.filter { $0 == summaryTitle }.count == 2)
    }

    @Test func isNotSentTwoDaysLate() async {
        let store = await storeBeforeTheReset()
        world.now += 3600 + 2 * 86400
        await store.refreshTokens().value
        #expect(world.shown.count == 1)
    }

    @Test func canBeTurnedOff() async {
        let store = await storeBeforeTheReset()
        store.alertSettings.weekSummary = false
        world.now += 2 * 3600
        await store.refreshTokens().value
        #expect(world.shown.count == 1)
    }

    @Test func isTriedAgainWhenBlocked() async {
        let store = await storeBeforeTheReset()
        world.now += 2 * 3600
        world.allowed = false
        await store.refreshTokens().value
        #expect(store.alertsBlocked)
        world.allowed = true
        await store.refreshTokens().value
        #expect(world.shown.last == summaryTitle)
    }
}
