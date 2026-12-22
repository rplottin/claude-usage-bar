import Foundation

struct Alert: Equatable, Sendable {
    /// A later alert with the same id replaces the earlier one in Notification Center.
    let id: String
    let title: String
    let body: String
}

/// Which alerts to send, chosen in the panel.
struct AlertSettings: Codable, Equatable {
    static let choices = [50, 60, 70, 75, 80, 85, 90, 95]

    /// The same levels at which the panel's bars turn orange and red.
    var first = 75
    var second: Int? = 90
    var session = true
    var weekly = true
    var extraUsage = true
    var forecast = true
    var weekSummary = true

    var levels: [Int] { Set([first, second].compactMap { $0 }).sorted() }
    /// "75% and 90%", or "75%".
    var levelsText: String { levels.map { "\($0)%" }.joined(separator: " and ") }

    func includes(_ limit: PlanUsage.Limit) -> Bool { includes(id: limit.id) }

    fileprivate func includes(id: String) -> Bool {
        switch id {
        case "session": return session
        case "extra_usage": return extraUsage
        default: return weekly
        }
    }
}

extension AlertSettings {
    /// Settings saved by an earlier version lack the newer ones, which then keep their defaults.
    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        first = try saved.decodeIfPresent(Int.self, forKey: .first) ?? first
        second = try saved.decodeIfPresent(Int.self, forKey: .second) // left out when there is none
        session = try saved.decodeIfPresent(Bool.self, forKey: .session) ?? session
        weekly = try saved.decodeIfPresent(Bool.self, forKey: .weekly) ?? weekly
        extraUsage = try saved.decodeIfPresent(Bool.self, forKey: .extraUsage) ?? extraUsage
        forecast = try saved.decodeIfPresent(Bool.self, forKey: .forecast) ?? forecast
        weekSummary = try saved.decodeIfPresent(Bool.self, forKey: .weekSummary) ?? weekSummary
    }
}

/// Decides which alerts a plan reading calls for, and remembers what was already sent so each
/// level alerts once until the limit resets. Saved between launches.
struct LimitAlerts: Codable, Equatable {
    private struct Sent: Codable, Equatable {
        let title: String
        let threshold: Int
        let resetsAt: Date?
    }

    private var sent: [String: Sent] = [:]
    /// Limits already forecast to run out, and when they reset. Optional because it was added
    /// later: a required value would make earlier saved alerts unreadable, and send them again.
    private var forecasts: [String: Date]?

    mutating func update(with plan: PlanUsage, settings: AlertSettings = AlertSettings(), now: Date = Date()) -> [Alert] {
        var alerts: [Alert] = []

        for (id, last) in sent.sorted(by: { $0.key < $1.key }) {
            guard let reset = last.resetsAt, reset <= now else { continue }
            sent[id] = nil
            // Good news only while it is news: not hours later, when the Mac wakes up.
            if settings.includes(id: id), last.threshold >= settings.levels.last!, now.timeIntervalSince(reset) < 30 * 60 {
                alerts.append(Alert(id: id, title: "\(last.title): limit has reset", body: "It had passed \(last.threshold)%."))
            }
        }

        for limit in plan.limits where settings.includes(limit) && !limit.hasReset(at: now) {
            let body = limit.resetsAt.map { "Resets \(Format.reset($0, now: now))." } ?? ""
            alerts += check(id: limit.id, title: limit.title, percent: limit.percent, resetsAt: limit.resetsAt, body: body,
                            levels: settings.levels)
            if settings.forecast { alerts += checkForecast(limit, readAt: plan.fetched, highest: settings.levels.last!, now: now) }
        }
        if settings.extraUsage, let extra = plan.extraUsage, let percent = extra.percent {
            alerts += check(id: "extra_usage", title: "Extra usage", percent: percent, resetsAt: nil,
                            body: "\(extra.summary()) spent this month.", levels: settings.levels)
        }
        return alerts
    }

    private mutating func check(id: String, title: String, percent: Double, resetsAt: Date?, body: String, levels: [Int]) -> [Alert] {
        let percent = Int(percent.rounded()) // as shown in the panel
        // A clear drop means a reset we weren't told about (a new month, a higher cap, a limit
        // reset early), so it may alert again.
        if let last = sent[id], percent <= last.threshold - 10 { sent[id] = nil }

        guard let reached = levels.last(where: { percent >= $0 }),
              reached > sent[id]?.threshold ?? 0 else { return [] }
        sent[id] = Sent(title: title, threshold: reached, resetsAt: resetsAt)
        return [Alert(id: id, title: "\(title): \(percent)% used", body: body)]
    }

    /// Once per window, and only when it's worth hearing: at least half used, not yet at the
    /// highest level, and running out clearly before the reset rather than just about at it.
    private mutating func checkForecast(_ limit: PlanUsage.Limit, readAt: Date, highest: Int, now: Date) -> [Alert] {
        guard let resetsAt = limit.resetsAt, let length = limit.windowLength,
              case .full(let date)? = limit.forecast(readAt: readAt),
              limit.percent >= 50, Int(limit.percent.rounded()) < highest,
              resetsAt.timeIntervalSince(date) >= length / 20 else { return [] }
        if let warned = forecasts?[limit.id], warned > now { return [] }
        forecasts = (forecasts ?? [:]).merging([limit.id: resetsAt]) { $1 }
        return [Alert(id: "forecast-\(limit.id)", title: "\(limit.title): on course to run out",
                      body: "At this pace it's full \(Format.fullTime(date, now: now)). It resets \(Format.reset(resetsAt, now: now)).")]
    }
}
