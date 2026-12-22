import Foundation

@MainActor
final class UsageStore: ObservableObject {
    enum Login { case fine, renewing, needed, signingIn }

    /// What the store needs from outside the app. Tests replace these.
    struct Services {
        var fetchPlan: @Sendable () async throws -> PlanUsage = { try await PlanUsageClient.fetch() }
        var renewLogin: @Sendable () async throws -> Void = { try await ClaudeCLI.renewLogin() }
        var openLogin: @MainActor () throws -> Void = { try ClaudeCLI.openLogin() }
        var continueSession: @MainActor (_ id: String, _ folder: String) throws -> Void = { try ClaudeCLI.continueSession($0, in: $1) }
        var askToNotify: @Sendable () async throws -> Bool = { try await Notifier.shared.requestPermission() }
        var notify: @Sendable (Alert) async throws -> Void = { try await Notifier.shared.send($0) }
        /// How often, and how many times, to look for the new login while signing in (10 minutes).
        var loginPollInterval = Duration.seconds(10)
        var loginPollLimit = 60
        var now: @MainActor () -> Date = { Date() }
    }

    @Published private(set) var summary = Summary()
    @Published var menuBar: MenuBarSettings {
        didSet { defaults.set(try? JSONEncoder().encode(menuBar), forKey: "menuBar") }
    }
    @Published private(set) var isRefreshing = false
    /// The last plan limits fetched successfully. Kept when a later fetch fails, so the panel can
    /// show them as last known; `currentPlan` is what may be presented as live.
    @Published private(set) var plan: PlanUsage?
    @Published private(set) var planError: String?
    @Published private(set) var login = Login.fine
    /// Why the last session clicked couldn't be continued.
    @Published private(set) var sessionError: String?

    @Published private(set) var limitHistory: LimitHistory
    @Published private(set) var alertsOn: Bool
    @Published var alertSettings: AlertSettings {
        didSet { defaults.set(try? JSONEncoder().encode(alertSettings), forKey: "alertSettings") }
    }
    /// Alerts were asked for, but macOS doesn't let this app show notifications.
    @Published private(set) var alertsBlocked = false

    private let services: Services
    private let defaults: UserDefaults
    private var alerts: LimitAlerts
    private let scanner: LogScanner
    private let queue = DispatchQueue(label: "ClaudeUsageBar.scan", qos: .utility)
    private var timers: [Timer] = []
    private var lastRenewal = Date.distantPast
    private var lastPlanCheck = Date.distantPast
    private var planCheck: Task<Void, Never>?
    private var tokenScan: Task<Void, Never>?
    /// Set while the server limits how often plan usage may be checked. Nothing asks before then.
    private(set) var retryAt: Date?
    private var timesLimited = 0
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
        alertSettings = saved("alertSettings") ?? AlertSettings()
        menuBar = saved("menuBar") ?? MenuBarSettings()
        limitHistory = saved("limitHistory") ?? LimitHistory()
        guard autoRefresh else { return }
        refreshAll()
        timers.append(Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshTokens() }
        })
        timers.append(Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPlanIfDue() }
        })
    }

    /// Plan limits recent enough to present as live. This depends on the time: views read it
    /// again on every redraw, and the token refresh redraws them every minute.
    var currentPlan: PlanUsage? {
        guard let plan, plan.isCurrent(at: services.now()) else { return nil }
        return plan
    }

    /// At launch and from the Refresh button: an expired login is renewed right away.
    @discardableResult
    func refreshAll() -> Task<Void, Never> {
        refreshTokens()
        return checkPlan(mayRenew: true)
    }

    /// Brings the figures up to date when the panel opens, unless they only just were.
    @discardableResult
    func panelOpened() -> Task<Void, Never> {
        refreshTokens()
        return services.now().timeIntervalSince(lastPlanCheck) >= 2 * 60 ? refreshPlan() : Task {}
    }

    @discardableResult
    func refreshTokens() -> Task<Void, Never> {
        if let tokenScan { return tokenScan }
        isRefreshing = true
        let scan = Task {
            let scanner = scanner, queue = queue, now = services.now(), week = weekToSummarize(at: now)
            let (summary, ended) = await withCheckedContinuation { done in
                queue.async {
                    let entries = scanner.scan()
                    let summary = Summary.build(from: entries, titles: scanner.titles, folders: scanner.folders, now: now)
                    done.resume(returning: (summary, week.map { WeekSummary($0, entries: entries) }))
                }
            }
            self.summary = summary
            isRefreshing = false
            tokenScan = nil
            if let week, let ended { await send(ended, for: week) }
        }
        tokenScan = scan
        return scan
    }

    /// The plan week that has just ended, if its summary is wanted and hasn't been sent. After two
    /// days it's no longer news.
    private func weekToSummarize(at now: Date) -> LimitHistory.Week? {
        guard alertsOn, alertSettings.weekSummary,
              let week = limitHistory.weeks.last(where: { $0.resetsAt <= now }),
              now.timeIntervalSince(week.resetsAt) < 2 * 24 * 3600,
              week.resetsAt > defaults.object(forKey: "weekSummarized") as? Date ?? .distantPast else { return nil }
        return week
    }

    private func send(_ summary: WeekSummary, for week: LimitHistory.Week) async {
        let before = defaults.object(forKey: "weekSummarized")
        defaults.set(week.resetsAt, forKey: "weekSummarized")
        do {
            try await services.notify(summary.alert)
        } catch {
            defaults.set(before, forKey: "weekSummarized") // not shown, so try again
            alertsBlocked = true
        }
    }

    /// The plan endpoint is undocumented, so polling stays gentle: every five minutes, or when the
    /// server's limit is due to end.
    @discardableResult
    func refreshPlanIfDue() -> Task<Void, Never> {
        services.now() >= retryAt ?? lastPlanCheck.addingTimeInterval(5 * 60) ? refreshPlan() : Task {}
    }

    /// Without being asked to: renews an expired login at most every 30 minutes, so a login that
    /// has ended isn't retried every poll.
    @discardableResult
    func refreshPlan() -> Task<Void, Never> {
        checkPlan(mayRenew: services.now().timeIntervalSince(lastRenewal) > 30 * 60)
    }

    /// One check at a time, and none while the server is limiting them.
    private func checkPlan(mayRenew: Bool) -> Task<Void, Never> {
        if let planCheck { return planCheck }
        if let retryAt, services.now() < retryAt { return Task {} }
        let check = Task {
            await fetchPlan(mayRenew: mayRenew)
            planCheck = nil
        }
        planCheck = check
        return check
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

    func continueSession(_ session: Ranked) {
        do {
            guard let folder = session.folder else { throw ClaudeCLI.Failure.unknownSession }
            try services.continueSession(session.id, folder)
            sessionError = nil
        } catch {
            sessionError = error.localizedDescription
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
                                                        body: "You'll hear when you pass \(alertSettings.levelsText) of a limit."))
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
        let due = alerts.update(with: plan, settings: alertSettings, now: services.now())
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
        lastPlanCheck = services.now()
        do {
            let plan = try await Task.detached { [services] in try await services.fetchPlan() }.value
            self.plan = plan
            planError = nil
            retryAt = nil
            timesLimited = 0
            login = .fine
            loginWatch?.cancel()
            limitHistory.record(plan)
            defaults.set(try? JSONEncoder().encode(limitHistory), forKey: "limitHistory")
            await sendAlerts(for: plan)
        } catch PlanUsageClient.Failure.expired where mayRenew && login != .signingIn {
            // Asking Claude Code for its login status makes it renew the token itself
            // (about a second, no model request). Then try once more.
            login = .renewing
            lastRenewal = services.now()
            do {
                try await services.renewLogin()
                await fetchPlan(mayRenew: false)
            } catch {
                planError = error.localizedDescription
                login = .needed
            }
        } catch PlanUsageClient.Failure.rateLimited(let retryAfter) {
            // Wait 5, 10, 20, then 40 minutes, or as long as the server asks (up to a day).
            let wait = 5 * 60 * pow(2, Double(min(timesLimited, 3)))
            timesLimited += 1
            let retry = services.now().addingTimeInterval(max(wait, min(retryAfter ?? 0, 24 * 3600)))
            retryAt = retry
            planError = "Claude is limiting usage checks. Trying again at \(retry.formatted(date: .omitted, time: .shortened))."
            // The login was accepted, so stop waiting for a new one.
            login = .fine
            loginWatch?.cancel()
        } catch {
            // Keep the last good numbers: the panel shows them as last known.
            planError = error.localizedDescription
            if login != .signingIn {
                login = (error as? PlanUsageClient.Failure)?.needsLogin == true ? .needed : .fine
            }
        }
    }
}
