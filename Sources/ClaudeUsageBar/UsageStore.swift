import Foundation

@MainActor
final class UsageStore: ObservableObject {
    enum Login { case fine, renewing, needed, signingIn }

    @Published private(set) var summary = Summary()
    @Published private(set) var isRefreshing = false
    /// The last plan limits fetched successfully. Kept when a later fetch fails, so the panel can
    /// show them as last known; `currentPlan` is what may be presented as live.
    @Published private(set) var plan: PlanUsage?
    @Published private(set) var planError: String?
    @Published private(set) var login = Login.fine

    private let scanner = LogScanner()
    private let queue = DispatchQueue(label: "ClaudeUsageBar.scan", qos: .utility)
    private var timers: [Timer] = []
    private var lastRenewal = Date.distantPast
    private var loginWatch: Task<Void, Never>?

    init() {
        refreshAll()
        timers.append(Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshTokens() }
        })
        // The plan endpoint is undocumented; keep polling gentle.
        timers.append(Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPlan() }
        })
    }

    /// Plan limits recent enough to present as live. This depends on the time: views read it
    /// again on every redraw, and the token refresh redraws them every minute.
    var currentPlan: PlanUsage? {
        guard let plan, plan.isCurrent() else { return nil }
        return plan
    }

    /// At launch and from the Refresh button: an expired login is renewed right away.
    func refreshAll() {
        refreshTokens()
        Task { await fetchPlan(mayRenew: true) }
    }

    func refreshTokens() {
        guard !isRefreshing else { return }
        isRefreshing = true
        let scanner = scanner
        queue.async {
            let summary = Summary.build(from: scanner.scan())
            DispatchQueue.main.async {
                self.summary = summary
                self.isRefreshing = false
            }
        }
    }

    /// From the timer: renews an expired login at most every 30 minutes, so a login that has
    /// ended isn't retried every poll.
    func refreshPlan() {
        Task { await fetchPlan(mayRenew: Date().timeIntervalSince(lastRenewal) > 30 * 60) }
    }

    /// Opens Claude Code's own sign-in in Terminal, then picks up the new login once it's saved.
    func logIn() {
        do {
            try ClaudeCLI.openLogin()
        } catch {
            planError = error.localizedDescription
            login = .needed
            return
        }
        login = .signingIn
        loginWatch?.cancel()
        loginWatch = Task {
            for _ in 0..<60 { // up to 10 minutes
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if Task.isCancelled { return }
                await fetchPlan(mayRenew: false)
                if login == .fine { return }
            }
            if login == .signingIn { login = .needed }
        }
    }

    private func fetchPlan(mayRenew: Bool) async {
        do {
            plan = try await Task.detached { try await PlanUsageClient.fetch() }.value
            planError = nil
            login = .fine
            loginWatch?.cancel()
        } catch PlanUsageClient.Failure.expired where mayRenew && login != .signingIn {
            // Asking Claude Code for its login status makes it renew the token itself
            // (about a second, no model request). Then try once more.
            login = .renewing
            lastRenewal = Date()
            do {
                try await ClaudeCLI.renewLogin()
                await fetchPlan(mayRenew: false)
            } catch {
                planError = error.localizedDescription
                login = .needed
            }
        } catch {
            // Keep the last good numbers: the panel shows them as last known.
            planError = error.localizedDescription
            if login != .signingIn {
                login = (error as? PlanUsageClient.Failure)?.needsLogin == true ? .needed : .fine
            }
        }
    }
}
