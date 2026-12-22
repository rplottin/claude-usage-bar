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

    // MARK: Choices

    private func alerts(_ percent: Double, _ settings: AlertSettings, id: String = "session") -> [String] {
        var alerts = LimitAlerts()
        return alerts.update(with: plan(percent, resets: reset, id: id), settings: settings, now: start).map(\.title)
    }

    @Test func usesTheChosenLevels() {
        #expect(alerts(55, AlertSettings(first: 50, second: 80)) == ["Session: 55% used"])
        #expect(alerts(78, AlertSettings(first: 80, second: nil)) == [])
        #expect(alerts(95, AlertSettings(first: 80, second: nil)) == ["Session: 95% used"])
        #expect(AlertSettings(first: 90, second: 60).levels == [60, 90], "in either order")
        #expect(AlertSettings(first: 80, second: 80).levelsText == "80%")
        #expect(AlertSettings().levelsText == "75% and 90%")
    }

    @Test func limitsCanBeLeftOut() {
        #expect(alerts(95, AlertSettings(session: false)) == [])
        #expect(alerts(95, AlertSettings(session: false), id: "weekly_all").count == 1)
        #expect(alerts(95, AlertSettings(weekly: false), id: "weekly_all") == [])
        var spend = LimitAlerts()
        let over = PlanUsage(limits: [], weeklyByApp: [], fetched: start, extraUsage: .init(spent: 2, monthlyCap: 1, currency: "GBP"))
        #expect(spend.update(with: over, settings: AlertSettings(extraUsage: false), now: start).isEmpty)
        #expect(spend.update(with: over, now: start).count == 1)
    }

    @Test func resetIsAnnouncedAfterTheHighestChosenLevel() {
        for (percent, expected) in [(65.0, 0), (72, 1)] {
            var alerts = LimitAlerts()
            let settings = AlertSettings(first: 60, second: 70)
            _ = alerts.update(with: plan(percent, resets: reset), settings: settings, now: start)
            #expect(alerts.update(with: plan(0, resets: nil), settings: settings, now: reset).count == expected)
        }
    }

    @Test func settingsFromAnEarlierVersionAreKept() throws {
        func read(_ json: String) throws -> AlertSettings { try JSONDecoder().decode(AlertSettings.self, from: Data(json.utf8)) }
        #expect(try read(#"{"first":60,"session":true,"weekly":false,"extraUsage":true,"forecast":false}"#)
                == AlertSettings(first: 60, second: nil, weekly: false, forecast: false, weekSummary: true))
        let every = AlertSettings(first: 50, second: 95, session: false, weekly: false, extraUsage: false, forecast: false, weekSummary: false)
        #expect(try JSONDecoder().decode(AlertSettings.self, from: JSONEncoder().encode(every)) == every)
    }

    // MARK: Forecasts

    /// A session read `hours` after it started.
    private func forecast(_ percent: Double, after hours: Double, _ alerts: inout LimitAlerts, _ settings: AlertSettings = AlertSettings()) -> [String] {
        let now = start.addingTimeInterval(hours * 3600)
        let limit = PlanUsage.Limit(id: "session", title: "Session", percent: percent, resetsAt: reset)
        return alerts.update(with: PlanUsage(limits: [limit], weeklyByApp: [], fetched: now), settings: settings, now: now).map(\.title)
    }

    @Test func warnsOnceWhenOnCourseToRunOut() {
        var alerts = LimitAlerts()
        #expect(forecast(30, after: 1, &alerts) == [], "too little used to be worth it")
        #expect(forecast(55, after: 2, &alerts) == ["Session: on course to run out"])
        #expect(forecast(60, after: 2.1, &alerts) == [])
        #expect(forecast(76, after: 2.5, &alerts) == ["Session: 76% used"], "separate from the level alerts")
    }

    @Test func warnsAgainInTheNextWindow() {
        var alerts = LimitAlerts()
        _ = forecast(55, after: 2, &alerts)
        let next = reset.addingTimeInterval(5 * 3600), now = reset.addingTimeInterval(2 * 3600)
        let limit = PlanUsage.Limit(id: "session", title: "Session", percent: 55, resetsAt: next)
        #expect(alerts.update(with: PlanUsage(limits: [limit], weeklyByApp: [], fetched: now), now: now).count == 1)
    }

    @Test func forecastStaysQuietWhenItWouldNotHelp() {
        var alerts = LimitAlerts()
        #expect(forecast(55, after: 3, &alerts) == [], "on course to last")
        #expect(forecast(71, after: 3.5, &alerts) == [], "full only minutes before the reset")
        #expect(forecast(92, after: 3, &alerts) == ["Session: 92% used"], "already past the highest level")
        #expect(forecast(55, after: 2, &alerts, AlertSettings(forecast: false)) == [])
        #expect(forecast(55, after: 2, &alerts, AlertSettings(session: false)) == [])
    }

    @Test func forecastSaysWhen() {
        var alerts = LimitAlerts()
        let now = start.addingTimeInterval(2 * 3600), full = now.addingTimeInterval(2 * 3600)
        let limit = PlanUsage.Limit(id: "session", title: "Session", percent: 50, resetsAt: reset)
        let sent = alerts.update(with: PlanUsage(limits: [limit], weeklyByApp: [], fetched: now), now: now)
        #expect(sent.map(\.body) == ["At this pace it's full around \(full.formatted(date: .omitted, time: .shortened)). It resets in 3h 0m."])
    }

    /// Exactly what the version before forecasts saved. If it couldn't be read, everything would be sent again.
    @Test func remembersWhatAnEarlierVersionSent() throws {
        var alerts = try JSONDecoder().decode(LimitAlerts.self, from: Data(#"{"sent":{"extra_usage":{"threshold":90,"title":"Extra usage"}}}"#.utf8))
        let over = PlanUsage(limits: [], weeklyByApp: [], fetched: start, extraUsage: .init(spent: 1.12, monthlyCap: 1, currency: "GBP"))
        #expect(alerts.update(with: over, now: start).isEmpty)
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
    private let temporary = TemporaryDefaults()

    private func makeStore() -> UsageStore {
        let center = center
        return UsageStore(services: .init(fetchPlan: { await center.plan() }, renewLogin: {}, openLogin: {},
                                          askToNotify: { await center.ask() }, notify: { try await center.show($0) }),
                          scanner: LogScanner(root: URL(fileURLWithPath: "/nonexistent")),
                          defaults: temporary.defaults, autoRefresh: false)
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

    @Test func choicesAreUsedAndRemembered() async {
        var store = makeStore()
        #expect(store.alertSettings == AlertSettings())
        store.alertSettings = AlertSettings(first: 85, second: nil, weekly: false)
        store.menuBar = MenuBarSettings(top: .weekly, bottom: .cost)
        store = makeStore()
        #expect(store.alertSettings == AlertSettings(first: 85, second: nil, weekly: false))
        #expect(store.menuBar == MenuBarSettings(top: .weekly, bottom: .cost))
        await store.setAlerts(true).value
        await store.refreshAll().value
        #expect(center.shown == ["Limit alerts are on"], "80% is below the chosen level")
        center.percent = 86
        await store.refreshAll().value
        #expect(center.shown.last == "Session: 86% used")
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
