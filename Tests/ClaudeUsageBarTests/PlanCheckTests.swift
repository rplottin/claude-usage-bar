import Foundation
import Testing
@testable import ClaudeUsageBar

/// When the app asks the server for plan usage, with a clock the tests move by hand.
@MainActor
final class PlanCheckTests {
    @MainActor
    final class Server {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var limited = false
        var retryAfter: TimeInterval?
        private(set) var checks = 0

        func answer() throws -> PlanUsage {
            checks += 1
            if limited { throw PlanUsageClient.Failure.rateLimited(retryAfter: retryAfter) }
            return PlanUsage(limits: [.init(id: "session", title: "", percent: 10, resetsAt: nil)], weeklyByApp: [], fetched: now)
        }
    }

    private let server = Server()
    private let temporary = TemporaryDefaults()
    private lazy var store: UsageStore = {
        let server = server
        return UsageStore(services: .init(fetchPlan: { try await server.answer() }, renewLogin: {}, openLogin: {},
                                          loginPollInterval: .milliseconds(1), now: { server.now }),
                          scanner: LogScanner(root: URL(fileURLWithPath: "/nonexistent")), defaults: temporary.defaults, autoRefresh: false)
    }()

    private func pass(minutes: Double) { server.now += minutes * 60 }

    @Test func checksEveryFiveMinutes() async {
        await store.refreshPlanIfDue().value
        #expect(server.checks == 1)
        pass(minutes: 4.9)
        await store.refreshPlanIfDue().value
        #expect(server.checks == 1)
        pass(minutes: 0.1)
        await store.refreshPlanIfDue().value
        #expect(server.checks == 2)
    }

    @Test func openingThePanelChecksUnlessItJustDid() async {
        await store.panelOpened().value
        #expect(server.checks == 1)
        pass(minutes: 1.9)
        await store.panelOpened().value
        #expect(server.checks == 1)
        pass(minutes: 0.1)
        await store.panelOpened().value
        #expect(server.checks == 2)
    }

    @Test func nothingAsksWhileTheServerIsLimiting() async {
        server.limited = true
        await store.refreshAll().value
        #expect(store.retryAt == server.now + 5 * 60)
        #expect(store.planError == "Claude is limiting usage checks. Trying again at \(store.retryAt!.formatted(date: .omitted, time: .shortened)).")
        #expect(store.login == .fine)
        pass(minutes: 4.9)
        await store.refreshAll().value
        await store.refreshPlan().value
        await store.refreshPlanIfDue().value
        await store.panelOpened().value
        #expect(server.checks == 1)
        server.limited = false
        pass(minutes: 0.1)
        await store.refreshPlanIfDue().value
        #expect(server.checks == 2)
        #expect(store.planError == nil)
        #expect(store.retryAt == nil)
    }

    @Test func waitsLongerEachTimeThenStartsOver() async {
        server.limited = true
        var waits: [Double] = []
        for _ in 1...5 {
            await store.refreshPlanIfDue().value
            let wait = store.retryAt!.timeIntervalSince(server.now) / 60
            waits.append(wait)
            pass(minutes: wait)
        }
        #expect(waits == [5, 10, 20, 40, 40])
        server.limited = false
        await store.refreshPlanIfDue().value
        server.limited = true
        pass(minutes: 5)
        await store.refreshPlanIfDue().value
        #expect(store.retryAt == server.now + 5 * 60)
    }

    @Test(arguments: [(900.0, 15.0), (30, 5), (-5, 5), (1e9, 24 * 60)])
    func waitsAsLongAsTheServerAsks(seconds: TimeInterval, minutes: Double) async {
        server.limited = true
        server.retryAfter = seconds
        await store.refreshAll().value
        #expect(store.retryAt == server.now + minutes * 60)
    }

    @Test func beingLimitedAfterSigningInEndsTheWait() async {
        server.limited = true
        store.logIn()
        await store.loginWatch?.value
        #expect(server.checks == 1)
        #expect(store.login == .fine)
    }

    @Test func checksDoNotOverlap() async {
        let first = store.refreshAll(), second = store.refreshAll(), third = store.panelOpened()
        for check in [first, second, third] { await check.value }
        #expect(server.checks == 1)
    }

    @Test func readingGoesStaleWhileLimited() async {
        await store.refreshAll().value
        #expect(store.currentPlan != nil)
        server.limited = true
        pass(minutes: 15)
        await store.refreshPlanIfDue().value
        #expect(store.plan != nil && store.currentPlan == nil)
    }
}
