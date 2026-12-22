import Foundation

@MainActor
final class UsageStore: ObservableObject {
    enum Login { case fine, renewing, needed, signingIn }

    /// What the store needs from outside the app. Tests replace these.
    struct Services {
        var fetchPlan: @Sendable () async throws -> PlanUsage = { try await PlanUsageClient.fetch() }
        var renewLogin: @Sendable () async throws -> Void = { try await ClaudeCLI.renewLogin() }
        var openLogin: @MainActor () throws -> Void = { try ClaudeCLI.openLogin() }
        var askToNotify: @Sendable () async throws -> Bool = { try await Notifier.shared.requestPermission() }
        var notify: @Sendable (Alert) async throws -> Void = { try await Notifier.shared.send($0) }
        /// How often, and how many times, to look for the new login while signing in (10 minutes).
        var loginPollInterval = Duration.seconds(10)
        var loginPollLimit = 60
    }

    @Published private(set) var summary = Summary()
    @Published private(set) var isRefreshing = false
    /// The last plan limits fetched successfully. Kept when a later fetch fails, so the panel can
    /// show them as last known; `currentPlan` is what may be presented as live.
    @Published private(set) var plan: PlanUsage?
    @Published private(set) var planError: String?
    @Published private(set) var login = Login.fine

    @Published private(set) var limitHistory: LimitHistory
    @Published private(set) var alertsOn: Bool
    /// Alerts were asked for, but macOS doesn't let this app show notifications.
    @Published private(set) var alertsBlocked = false

    private let services: Services
    private let defaults: UserDefaults
    private var alerts: LimitAlerts
    private let scanner: LogScanner
    private let queue = DispatchQueue(label: "ClaudeUsageBar.scan", qos: .utility)
    private var timers: [Timer] = []
    private var lastRenewal = Date.distantPast
    private(set) var loginWatch: Task<Void, Never>?

    /// `autoRefresh` loads everything now and then keeps it up to date.
    init(services: Services = Services(), scanner: LogScanner = LogScanner(),
         defaults: UserDefaults = .standard, autoRefresh: Bool = true) {
        self.services = services
        self.scanner = scanner
        self.defaults = defaults
        func saved<T: Decodable>(_ key: String) -> T? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        }
        alertsOn = defaults.bool(forKey: "alertsOn")
        alerts = saved("alertsSent") ?? LimitAlerts()
        limitHistory = saved("limitHistory") ?? LimitHistory()
        guard autoRefresh else { return }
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
    @discardableResult
    func refreshAll() -> Task<Void, Never> {
        refreshTokens()
        return Task { await fetchPlan(mayRenew: true) }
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
    @discardableResult
    func refreshPlan() -> Task<Void, Never> {
        Task { await fetchPlan(mayRenew: Date().timeIntervalSince(lastRenewal) > 30 * 60) }
    }

    /// Opens Claude Code's own sign-in in Terminal, then picks up the new login once it's saved.
    func logIn() {
        do {
            try services.openLogin()
        } catch {
            planError = error.localizedDescription
            login = .needed
            return
        }
        login = .signingIn
        loginWatch?.cancel()
        loginWatch = Task {
            for _ in 0..<services.loginPollLimit {
                try? await Task.sleep(for: services.loginPollInterval)
                if Task.isCancelled { return }
                await fetchPlan(mayRenew: false)
                if login == .fine { return }
            }
            if login == .signingIn { login = .needed }
        }
    }

    /// Turning alerts on asks macOS for permission, then confirms with a first notification.
    @discardableResult
    func setAlerts(_ on: Bool) -> Task<Void, Never> {
        Task {
            var allowed = false
            if on {
                do {
                    allowed = try await services.askToNotify()
                    if allowed {
                        try await services.notify(Alert(id: "alerts-on", title: "Limit alerts are on",
                                                        body: "You'll hear when you pass 75% and 90% of a plan limit."))
                    }
                } catch {
                    allowed = false
                }
            }
            alertsOn = allowed
            alertsBlocked = on && !allowed
            defaults.set(allowed, forKey: "alertsOn")
            if allowed, let currentPlan { await sendAlerts(for: currentPlan) }
        }
    }

    private func sendAlerts(for plan: PlanUsage) async {
        guard alertsOn else { return }
        let before = alerts
        let due = alerts.update(with: plan)
        do {
            for alert in due { try await services.notify(alert) }
            if !due.isEmpty { alertsBlocked = false }
        } catch {
            alerts = before // not shown, so try again on the next reading
            alertsBlocked = true
        }
        defaults.set(try? JSONEncoder().encode(alerts), forKey: "alertsSent")
    }

    private func fetchPlan(mayRenew: Bool) async {
        do {
            let plan = try await Task.detached { [services] in try await services.fetchPlan() }.value
            self.plan = plan
            planError = nil
            login = .fine
            loginWatch?.cancel()
            limitHistory.record(plan)
            defaults.set(try? JSONEncoder().encode(limitHistory), forKey: "limitHistory")
            await sendAlerts(for: plan)
        } catch PlanUsageClient.Failure.expired where mayRenew && login != .signingIn {
            // Asking Claude Code for its login status makes it renew the token itself
            // (about a second, no model request). Then try once more.
            login = .renewing
            lastRenewal = Date()
            do {
                try await services.renewLogin()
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
