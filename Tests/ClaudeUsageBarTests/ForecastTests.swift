import Foundation
import Testing
@testable import ClaudeUsageBar

struct ForecastTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let hour: TimeInterval = 3600

    private func forecast(_ percent: Double, resetsIn hours: Double?, id: String = "session") -> Forecast? {
        PlanUsage.Limit(id: id, title: "", percent: percent, resetsAt: hours.map { now.addingTimeInterval($0 * hour) }).forecast(readAt: now)
    }

    @Test func carriesOnAtTheAveragePace() {
        // 20% in the first 2 of 5 hours is 10% an hour.
        #expect(forecast(20, resetsIn: 3) == .endsAt(percent: 50))
        // 40% in the first 2 days of 7 is 20% a day.
        #expect(forecast(40, resetsIn: 5 * 24, id: "weekly_all") == .full(now.addingTimeInterval(3 * 24 * hour)))
    }

    @Test func saysWhenASessionWillFillUp() {
        // 50% in 2 hours: the other half takes 2 more, an hour before the reset.
        #expect(forecast(50, resetsIn: 3) == .full(now.addingTimeInterval(2 * hour)))
    }

    @Test func reachingTheLimitExactlyAtTheResetCountsAsFull() {
        #expect(forecast(40, resetsIn: 3) == .full(now.addingTimeInterval(3 * hour)))
        #expect(forecast(39.9, resetsIn: 3) == .endsAt(percent: 99), "just under never reads as 100%")
    }

    @Test func waitsForATenthOfTheWindow() {
        #expect(forecast(5, resetsIn: 4.51) == nil)
        #expect(forecast(5, resetsIn: 4.5) == .endsAt(percent: 50))
        #expect(forecast(5, resetsIn: 7 * 24 - 16, id: "weekly_all") == nil)
        #expect(forecast(5, resetsIn: 7 * 24 - 17, id: "weekly_all") != nil)
    }

    @Test func staysQuietWhenThereIsNothingToSay() {
        #expect(forecast(0, resetsIn: 3) == nil)
        #expect(forecast(100, resetsIn: 3) == nil)
        #expect(forecast(120, resetsIn: 3) == nil)
        #expect(forecast(50, resetsIn: nil) == nil)
        #expect(forecast(50, resetsIn: 0) == nil)
        #expect(forecast(50, resetsIn: -1) == nil)
        #expect(forecast(50, resetsIn: 6) == nil, "a reset further away than the window is long")
        #expect(forecast(50, resetsIn: 3, id: "monthly_something") == nil)
    }

    @Test func wordsItForThePanel() {
        #expect(Format.forecast(.endsAt(percent: 55), now: now) == "about 55% at this pace")
        let soon = now.addingTimeInterval(2 * hour), later = now.addingTimeInterval(3 * 24 * hour)
        #expect(Format.forecast(.full(soon), now: now) == "full around \(soon.formatted(date: .omitted, time: .shortened)) at this pace")
        #expect(Format.forecast(.full(later), now: now) == "full on \(later.formatted(.dateTime.weekday(.wide))) at this pace")
    }
}

struct LimitHistoryTests {
    private let reset = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86400

    private func plan(_ percent: Double, resets: Date?, read: Date? = nil, id: String = "weekly_all") -> PlanUsage {
        PlanUsage(limits: [.init(id: id, title: "", percent: percent, resetsAt: resets)], weeklyByApp: [],
                  fetched: read ?? (resets ?? reset).addingTimeInterval(-day))
    }

    @Test func keepsTheHighestReadingOfEachWeek() {
        var history = LimitHistory()
        for percent in [10, 40, 35.0] { history.record(plan(percent, resets: reset)) }
        for percent in [2, 5.0] { history.record(plan(percent, resets: reset.addingTimeInterval(7 * day))) }
        #expect(history.weeks.map(\.peak) == [40, 5])
    }

    @Test func toleratesSmallDifferencesInTheResetTime() {
        var history = LimitHistory()
        history.record(plan(10, resets: reset))
        history.record(plan(20, resets: reset.addingTimeInterval(1)))
        history.record(plan(30, resets: reset.addingTimeInterval(-60)))
        #expect(history.weeks == [.init(resetsAt: reset, peak: 30)])
    }

    @Test func ignoresReadingsThatDoNotDescribeTheCurrentWeek() {
        var history = LimitHistory()
        history.record(plan(10, resets: reset))
        let before = history
        history.record(plan(90, resets: reset, read: reset)) // already reset
        history.record(plan(90, resets: reset.addingTimeInterval(-7 * day))) // an older week
        history.record(plan(90, resets: nil))
        history.record(plan(90, resets: reset, id: "session"))
        #expect(history == before)
    }

    @Test func keepsAYear() {
        var history = LimitHistory()
        for week in 1...60 { history.record(plan(Double(week), resets: reset.addingTimeInterval(Double(week) * 7 * day))) }
        #expect(history.weeks.count == 52)
        #expect(history.weeks.first?.peak == 9)
        #expect(history.weeks.last?.peak == 60)
    }

    @MainActor
    @Test func isSavedBetweenLaunches() async {
        let temporary = TemporaryDefaults()
        let reading = plan(42, resets: Date(timeIntervalSinceNow: 2 * day), read: Date())
        func makeStore() -> UsageStore {
            UsageStore(services: .init(fetchPlan: { reading }), scanner: LogScanner(root: URL(fileURLWithPath: "/nonexistent")),
                       defaults: temporary.defaults, autoRefresh: false)
        }
        let first = makeStore()
        #expect(first.limitHistory.weeks.isEmpty)
        await first.refreshAll().value
        #expect(makeStore().limitHistory.weeks.map(\.peak) == [42])
    }
}
