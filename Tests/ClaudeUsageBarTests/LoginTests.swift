import Foundation
import Testing
@testable import ClaudeUsageBar

/// How the store reacts to login problems, with stand-ins for the server, the claude command and
/// Terminal. Nothing here touches the real login.
@MainActor
struct LoginTests {
    typealias Failure = PlanUsageClient.Failure

    @MainActor
    final class Backend {
        /// Answers to successive fetches. The last one repeats.
        var answers: [Result<PlanUsage, Error>] = []
        var renewError: Error?
        var openError: Error?
        private(set) var fetches = 0, renewals = 0, opened = 0

        func fetch() throws -> PlanUsage {
            fetches += 1
            return try (answers.count > 1 ? answers.removeFirst() : answers[0]).get()
        }

        func renew() throws {
            renewals += 1
            if let renewError { throw renewError }
        }

        func open() throws {
            if let openError { throw openError }
            opened += 1
        }
    }

    private let backend = Backend()
    private let temporary = TemporaryDefaults()

    private func makeStore(_ answers: Result<PlanUsage, Error>..., pollLimit: Int = 3) -> UsageStore {
        backend.answers = answers
        let backend = backend
        return UsageStore(
            services: .init(fetchPlan: { try await backend.fetch() }, renewLogin: { try await backend.renew() },
                            openLogin: { try backend.open() }, loginPollInterval: .milliseconds(1), loginPollLimit: pollLimit),
            scanner: LogScanner(root: URL(fileURLWithPath: "/nonexistent")), defaults: temporary.defaults, autoRefresh: false)
    }

    private func plan(_ percent: Double = 34, age: TimeInterval = 0) -> PlanUsage {
        PlanUsage(limits: [.init(id: "weekly_all", title: "Weekly", percent: percent, resetsAt: nil)],
                  weeklyByApp: [], fetched: Date(timeIntervalSinceNow: -age))
    }

    private var expired: Result<PlanUsage, Error> { .failure(Failure.expired) }

    // MARK: Renewing

    @Test func expiredTokenIsRenewedAndThePlanLoads() async {
        let store = makeStore(expired, .success(plan()))
        await store.refreshAll().value
        #expect(backend.renewals == 1)
        #expect(store.login == .fine)
        #expect(store.planError == nil)
        #expect(store.currentPlan?.menuTitle() == "34%")
    }

    @Test func asksToLogInWhenRenewingDoesNotHelp() async {
        let store = makeStore(expired)
        await store.refreshAll().value
        #expect(backend.renewals == 1)
        #expect(backend.fetches == 2)
        #expect(store.login == .needed)
        #expect(store.planError == "Claude Code login expired.")
    }

    @Test func timerDoesNotKeepRenewingButRefreshDoes() async {
        let store = makeStore(expired)
        await store.refreshPlan().value
        #expect(backend.renewals == 1)
        await store.refreshPlan().value
        #expect(backend.renewals == 1)
        #expect(store.login == .needed)
        await store.refreshAll().value
        #expect(backend.renewals == 2)
    }

    @Test func missingClaudeCommandIsExplained() async {
        backend.renewError = ClaudeCLI.Failure.notInstalled
        let store = makeStore(expired)
        await store.refreshAll().value
        #expect(store.login == .needed)
        #expect(store.planError == ClaudeCLI.Failure.notInstalled.errorDescription)
    }

    @Test func networkFailureAfterRenewingIsNotALoginProblem() async {
        let store = makeStore(expired, .failure(URLError(.notConnectedToInternet)))
        await store.refreshAll().value
        #expect(store.login == .fine)
        #expect(store.planError != nil)
    }

    @Test(arguments: [Failure.http(401), .noCredentials])
    func asksToLogInWithoutRenewingWhenThereIsNothingToRenew(failure: Failure) async {
        let store = makeStore(.failure(failure))
        await store.refreshAll().value
        #expect(backend.renewals == 0)
        #expect(store.login == .needed)
    }

    @Test(arguments: [Failure.http(500), .badResponse])
    func serverProblemsDoNotAskToLogIn(failure: Failure) async {
        let store = makeStore(.failure(failure))
        await store.refreshAll().value
        #expect(store.login == .fine)
        #expect(store.planError == failure.errorDescription)
    }

    @Test func oldReadingIsKeptButNotCurrent() async {
        let store = makeStore(.success(plan(age: 9 * 3600)), expired)
        await store.refreshAll().value
        await store.refreshAll().value
        #expect(store.plan != nil)
        #expect(store.currentPlan == nil)
        #expect(store.login == .needed)
    }

    // MARK: Signing in

    @Test func newLoginIsPickedUp() async {
        let store = makeStore(expired, expired, .success(plan(5)))
        store.logIn()
        #expect(backend.opened == 1)
        #expect(store.login == .signingIn)
        await store.loginWatch?.value
        #expect(store.login == .fine)
        #expect(store.currentPlan?.menuTitle() == "5%")
        #expect(backend.fetches == 3)
    }

    @Test func refreshWhileSigningInNeitherRenewsNorInterrupts() async {
        let store = makeStore(expired, pollLimit: 1000)
        store.logIn()
        await store.refreshAll().value
        #expect(backend.renewals == 0)
        #expect(store.login == .signingIn)
        backend.answers = [.success(plan())]
        await store.loginWatch?.value
        #expect(store.login == .fine)
    }

    @Test func goesBackToTheLoginPromptWhenNobodySignsIn() async {
        let store = makeStore(expired, pollLimit: 3)
        store.logIn()
        await store.loginWatch?.value
        #expect(backend.fetches == 3)
        #expect(store.login == .needed)
    }

    @Test func openingSignInAgainReplacesTheFirstWait() async {
        let store = makeStore(expired, pollLimit: 3)
        store.logIn()
        let first = store.loginWatch
        store.logIn()
        #expect(backend.opened == 2)
        #expect(store.login == .signingIn)
        await first?.value
        await store.loginWatch?.value
        #expect(backend.fetches == 3, "the first wait should stop, not poll alongside the second")
    }

    @Test func failingToOpenSignInAgainGoesBackToTheLoginPrompt() {
        let store = makeStore(expired)
        store.logIn()
        backend.openError = ClaudeCLI.Failure.couldNotOpenTerminal
        store.logIn()
        #expect(store.login == .needed)
        #expect(store.planError == ClaudeCLI.Failure.couldNotOpenTerminal.errorDescription)
        store.loginWatch?.cancel()
    }
}
