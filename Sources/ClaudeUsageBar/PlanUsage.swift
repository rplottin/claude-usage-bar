import Foundation

/// Plan limits shared across Claude apps (claude.ai, desktop, Cowork, Claude Code).
/// Source: the same undocumented endpoint Claude Code's `/usage` command uses.
struct PlanUsage: Sendable {
    struct Limit: Identifiable, Sendable {
        let id: String
        let title: String
        let percent: Double
        let resetsAt: Date?

        func hasReset(at now: Date = Date()) -> Bool {
            resetsAt.map { $0 <= now } ?? false
        }
    }

    struct Share: Identifiable, Sendable {
        let id: String
        let name: String
        let percentOfLimit: Double
    }

    /// Paid usage beyond the plan's limits, for accounts that have it turned on.
    struct ExtraUsage: Equatable, Sendable {
        let spent: Decimal
        let monthlyCap: Decimal?
        let currency: String

        var percent: Double? {
            guard let monthlyCap, monthlyCap > 0 else { return nil }
            return NSDecimalNumber(decimal: spent / monthlyCap * 100).doubleValue
        }

        /// "£1.12 of £5.00", or just "£1.12" without a cap.
        func summary(locale: Locale = .current) -> String {
            let style = Decimal.FormatStyle.Currency(code: currency, locale: locale)
            return spent.formatted(style) + (monthlyCap.map { " of \($0.formatted(style))" } ?? "")
        }
    }

    var limits: [Limit]
    var weeklyByApp: [Share]
    var fetched: Date
    /// Left out of the menu bar title, which is about the plan's own limits.
    var extraUsage: ExtraUsage?

    /// Readings older than this (three missed polls) are not presented as current.
    static let staleAfter: TimeInterval = 15 * 60

    func isCurrent(at now: Date = Date()) -> Bool {
        now.timeIntervalSince(fetched) < Self.staleAfter
    }

    /// The limit closest to running out, e.g. "34%", leaving out limits that have reset since
    /// the reading. With `only`, that one limit instead. A single number keeps the menu bar item narrow: on a MacBook with a notch,
    /// macOS hides items that don't fit beside it.
    func menuTitle(at now: Date = Date(), only id: String? = nil) -> String? {
        guard let highest = limits.filter({ !$0.hasReset(at: now) && (id == nil || $0.id == id) }).map(\.percent).max() else { return nil }
        return "\(Int(highest.rounded()))%"
    }
}

enum PlanUsageClient {
    enum Failure: LocalizedError {
        case noCredentials, expired, rateLimited(retryAfter: TimeInterval?), http(Int), badResponse

        /// Problems that only a new or renewed Claude Code login fixes.
        var needsLogin: Bool {
            switch self {
            case .noCredentials, .expired, .http(401): return true
            case .rateLimited, .http, .badResponse: return false
            }
        }

        var errorDescription: String? {
            switch self {
            case .noCredentials: return "Not logged in to Claude Code."
            case .expired: return "Claude Code login expired."
            case .http(401): return "Claude Code login was rejected."
            case .rateLimited: return "Claude is limiting usage checks."
            case .http(let code): return "Usage endpoint returned HTTP \(code)."
            case .badResponse: return "Unexpected response from the usage endpoint."
            }
        }
    }

    static func fetch() async throws -> PlanUsage {
        let token = try readAccessToken()
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 429 {
            let wait = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After")
            throw Failure.rateLimited(retryAfter: wait.flatMap(TimeInterval.init))
        }
        guard status == 200 else { throw Failure.http(status) }
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> PlanUsage {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let raw = try? decoder.decode(RawResponse.self, from: data) else { throw Failure.badResponse }
        return raw.toPlanUsage()
    }

    /// Reads only `claudeAiOauth.accessToken` from Claude Code's Keychain item, via /usr/bin/security
    /// (which Claude Code's item already trusts, so there is no Keychain prompt). Never refreshes
    /// the token: doing so would rotate it and could log Claude Code out. Claude Code renews it
    /// instead (see `ClaudeCLI`).
    private static func readAccessToken() throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else { throw Failure.noCredentials }
        return try accessToken(from: data)
    }

    static func accessToken(from data: Data, now: Date = Date()) throws -> String {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let oauth = obj["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String
        else { throw Failure.noCredentials }

        if let expiresMs = oauth["expiresAt"] as? Double, expiresMs / 1000 < now.timeIntervalSince1970 {
            throw Failure.expired
        }
        return token
    }
}

// MARK: - Wire format

private struct RawResponse: Decodable {
    struct Limit: Decodable {
        let kind: String
        let percent: Double?
        let percentPrecise: Double?
        let resetsAt: String?
    }
    struct Window: Decodable {
        let utilization: Double?
        let resetsAt: String?
    }
    struct Breakdown: Decodable {
        struct Row: Decodable {
            let key: String
            let displayName: String
            let percentOfLimit: Double?
        }
        let rows: [Row]
    }

    struct Extra: Decodable {
        let isEnabled: Bool
        /// Amounts are in the currency's smallest unit, e.g. pence.
        let usedCredits: Decimal
        let monthlyLimit: Decimal?
        let decimalPlaces: Int
        let currency: String

        func toExtraUsage() -> PlanUsage.ExtraUsage? {
            guard isEnabled else { return nil }
            let unit = pow(Decimal(10), decimalPlaces)
            return .init(spent: usedCredits / unit, monthlyCap: monthlyLimit.map { $0 / unit }, currency: currency)
        }
    }
    /// Reads as nil instead of failing the whole response, so a change here can't hide the limits.
    struct Lenient<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) { value = try? Value(from: decoder) }
    }

    let extraUsage: Lenient<Extra>?
    let limits: [Limit]?
    let fiveHour: Window?
    let sevenDay: Window?
    let sevenDayBreakdown: Breakdown?

    func toPlanUsage() -> PlanUsage {
        var out: [PlanUsage.Limit] = []
        if let limits, !limits.isEmpty {
            out = limits.map {
                .init(id: $0.kind, title: Self.title(for: $0.kind),
                      percent: $0.percentPrecise ?? $0.percent ?? 0, resetsAt: Self.date($0.resetsAt))
            }
        } else {
            if let w = fiveHour, let u = w.utilization {
                out.append(.init(id: "session", title: Self.title(for: "session"), percent: u, resetsAt: Self.date(w.resetsAt)))
            }
            if let w = sevenDay, let u = w.utilization {
                out.append(.init(id: "weekly_all", title: Self.title(for: "weekly_all"), percent: u, resetsAt: Self.date(w.resetsAt)))
            }
        }
        let shares = (sevenDayBreakdown?.rows ?? [])
            .map { PlanUsage.Share(id: $0.key, name: $0.displayName, percentOfLimit: $0.percentOfLimit ?? 0) }
            .sorted { $0.percentOfLimit > $1.percentOfLimit }
        return PlanUsage(limits: out, weeklyByApp: shares, fetched: Date(), extraUsage: extraUsage?.value?.toExtraUsage())
    }

    private static func title(for kind: String) -> String {
        switch kind {
        case "session": return "Session (5 hours)"
        case "weekly_all": return "Weekly, all models"
        default: return kind.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}
