import Foundation
import Testing
@testable import ClaudeUsageBar

/// Which readings call for an alert.
struct LimitAlertsTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var reset: Date { start.addingTimeInterval(5 * 3600) }

    private func plan(_ percent: Double, resets: Date?, id: String = "session") -> PlanUsage {
        PlanUsage(limits: [.init(id: id, title: "Session", percent: percent, resetsAt: resets)], weeklyByApp: [], fetched: start)
    }

    /// Titles of the alerts sent for successive readings of one limit, five minutes apart.
    private func titles(_ percents: Double...) -> [[String]] {
        var alerts = LimitAlerts()
        return percents.enumerated().map { i, percent in
            alerts.update(with: plan(percent, resets: reset), now: start.addingTimeInterval(Double(i) * 300)).map(\.title)
        }
    }

    @Test func alertsOnceAtEachThreshold() {
        #expect(titles(50, 74.4, 75, 80, 89, 90, 95, 100)
                == [[], [], ["Session: 75% used"], [], [], ["Session: 90% used"], [], []])
    }

    @Test func alertsOnceWhenBothThresholdsArePassedTogether() {
        #expect(titles(40, 96, 97) == [[], ["Session: 96% used"], []])
    }

    @Test func usesThePercentageShownInThePanel() {
        #expect(titles(74.5) == [["Session: 75% used"]])
    }

    @Test func smallDipsDoNotAlertAgain() {
        #expect(titles(76, 74, 76) == [["Session: 76% used"], [], []])
    }

    @Test func limitResetEarlyCanAlertAgain() {
        #expect(titles(92, 0, 80) == [["Session: 92% used"], [], ["Session: 80% used"]])
    }

    @Test func saysWhenTheLimitResets() {
        var alerts = LimitAlerts()
        #expect(alerts.update(with: plan(80, resets: reset), now: start).map(\.body) == ["Resets in 5h 0m."])
        #expect(alerts.update(with: plan(80, resets: nil, id: "other"), now: start).map(\.body) == [""])
    }

    @Test func announcesTheResetOfANearlyFullLimitThenStartsOver() {
        var alerts = LimitAlerts()
        _ = alerts.update(with: plan(92, resets: reset), now: start)
        let later = reset.addingTimeInterval(120), next = reset.addingTimeInterval(5 * 3600)
        #expect(alerts.update(with: plan(1, resets: next), now: later).map(\.title) == ["Session: limit has reset"])
        #expect(alerts.update(with: plan(1, resets: next), now: later).isEmpty)
        #expect(alerts.update(with: plan(78, resets: next), now: later).map(\.title) == ["Session: 78% used"])
    }

    @Test func announcesTheResetWhenTheLimitIsNoLongerListed() {
        var alerts = LimitAlerts()
        _ = alerts.update(with: plan(92, resets: reset), now: start)
        let empty = PlanUsage(limits: [], weeklyByApp: [], fetched: start)
        #expect(alerts.update(with: empty, now: reset).map(\.title) == ["Session: limit has reset"])
    }

    @Test func staysQuietAboutOldOrUnremarkableResets() {
        var nearlyFull = LimitAlerts(), justBusy = LimitAlerts()
        _ = nearlyFull.update(with: plan(92, resets: reset), now: start)
        _ = justBusy.update(with: plan(80, resets: reset), now: start)
        #expect(nearlyFull.update(with: plan(0, resets: nil), now: reset.addingTimeInterval(8 * 3600)).isEmpty)
        #expect(justBusy.update(with: plan(0, resets: nil), now: reset.addingTimeInterval(60)).isEmpty)
    }

    @Test func ignoresAReadingWhoseResetTimeHasPassed() {
        var alerts = LimitAlerts()
        #expect(alerts.update(with: plan(95, resets: start), now: start).isEmpty)
    }

    @Test func extraUsageAlertsAgainstItsCapAndAgainNextMonth() {
        var alerts = LimitAlerts()
        func titles(_ spent: Decimal, cap: Decimal? = 10) -> [String] {
            let extra = PlanUsage.ExtraUsage(spent: spent, monthlyCap: cap, currency: "GBP")
            return alerts.update(with: PlanUsage(limits: [], weeklyByApp: [], fetched: start, extraUsage: extra), now: start).map(\.title)
        }
        #expect(titles(50, cap: nil) == [])
        #expect(titles(5) == [])
        #expect(titles(8) == ["Extra usage: 80% used"])
        #expect(titles(11.2) == ["Extra usage: 112% used"])
        #expect(titles(12) == [])
        #expect(titles(0) == [])
        #expect(titles(7.5) == ["Extra usage: 75% used"])
    }

    @Test func extraUsageAlertGivesTheAmounts() {
        var alerts = LimitAlerts()
        let extra = PlanUsage.ExtraUsage(spent: 9, monthlyCap: 10, currency: "GBP")
        let sent = alerts.update(with: PlanUsage(limits: [], weeklyByApp: [], fetched: start, extraUsage: extra), now: start)
        #expect(sent.map(\.body) == ["\(extra.summary()) spent this month."])
    }

    @Test func limitsAlertSeparately() {
        var alerts = LimitAlerts()
        #expect(alerts.update(with: plan(80, resets: reset, id: "session"), now: start).count == 1)
        #expect(alerts.update(with: plan(80, resets: reset, id: "weekly_all"), now: start).count == 1)
    }
}

/// Turning alerts on and sending them, with a stand-in for macOS notifications.
@MainActor
final class AlertSettingTests {
    @MainActor
    final class Center {
        var allowed = true
        var percent = 80.0
        private(set) var asked = 0
        private(set) var shown: [String] = []

        func ask() -> Bool { asked += 1; return allowed }
        func show(_ alert: Alert) throws {
            guard allowed else { throw Notifier.Failure.notAllowed }
            shown.append(alert.title)
        }
        func plan() -> PlanUsage {
            PlanUsage(limits: [.init(id: "session", title: "Session", percent: percent, resetsAt: Date(timeIntervalSinceNow: 3600))],
                      weeklyByApp: [], fetched: Date())
        }
    }

    private let center = Center()
    private let suite = "ClaudeUsageBarTests-\(UUID().uuidString)"

    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

    private func makeStore() -> UsageStore {
        let center = center
        return UsageStore(services: .init(fetchPlan: { await center.plan() }, renewLogin: {}, openLogin: {},
                                          askToNotify: { await center.ask() }, notify: { try await center.show($0) }),
                          scanner: LogScanner(root: URL(fileURLWithPath: "/nonexistent")),
                          defaults: UserDefaults(suiteName: suite)!, autoRefresh: false)
    }

    @Test func offUntilTurnedOn() async {
        let store = makeStore()
        await store.refreshAll().value
        #expect(!store.alertsOn)
        #expect(center.asked == 0)
        #expect(center.shown.isEmpty)
    }

    @Test func turningOnConfirmsAndReportsALimitAlreadyPassed() async {
        let store = makeStore()
        await store.refreshAll().value
        await store.setAlerts(true).value
        #expect(store.alertsOn)
        #expect(center.shown == ["Limit alerts are on", "Session: 80% used"])
    }

    @Test func remembersTheSettingAndWhatWasSentAcrossLaunches() async {
        var store = makeStore()
        await store.setAlerts(true).value
        await store.refreshAll().value
        store = makeStore()
        #expect(store.alertsOn)
        await store.refreshAll().value
        #expect(center.shown == ["Limit alerts are on", "Session: 80% used"])
        center.percent = 91
        await store.refreshAll().value
        #expect(center.shown.last == "Session: 91% used")
    }

    @Test func staysOffWhenPermissionIsRefused() async {
        center.allowed = false
        let store = makeStore()
        await store.setAlerts(true).value
        #expect(!store.alertsOn)
        #expect(store.alertsBlocked)
        await store.setAlerts(false).value
        #expect(!store.alertsBlocked)
    }

    @Test func blockedAlertIsSentOnceNotificationsAreAllowedAgain() async {
        let store = makeStore()
        await store.setAlerts(true).value
        center.allowed = false
        await store.refreshAll().value
        #expect(store.alertsBlocked)
        #expect(center.shown.count == 1)
        center.allowed = true
        await store.refreshAll().value
        #expect(!store.alertsBlocked)
        #expect(center.shown.last == "Session: 80% used")
    }

    @Test func turningOffStopsAlerts() async {
        let store = makeStore()
        await store.setAlerts(true).value
        await store.setAlerts(false).value
        await store.refreshAll().value
        #expect(center.shown == ["Limit alerts are on"])
    }
}
