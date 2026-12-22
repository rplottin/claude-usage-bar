import Foundation

struct Alert: Equatable, Sendable {
    /// A later alert with the same id replaces the earlier one in Notification Center.
    let id: String
    let title: String
    let body: String
}

/// Decides which alerts a plan reading calls for, and remembers what was already sent so each
/// threshold alerts once until the limit resets. Saved between launches.
struct LimitAlerts: Codable, Equatable {
    /// The same levels at which the panel's bars turn orange and red.
    static let thresholds = [75, 90]

    private struct Sent: Codable, Equatable {
        let title: String
        let threshold: Int
        let resetsAt: Date?
    }

    private var sent: [String: Sent] = [:]

    mutating func update(with plan: PlanUsage, now: Date = Date()) -> [Alert] {
        var alerts: [Alert] = []

        for (id, last) in sent.sorted(by: { $0.key < $1.key }) {
            guard let reset = last.resetsAt, reset <= now else { continue }
            sent[id] = nil
            // Good news only while it is news: not hours later, when the Mac wakes up.
            if last.threshold >= 90, now.timeIntervalSince(reset) < 30 * 60 {
                alerts.append(Alert(id: id, title: "\(last.title): limit has reset", body: "It had passed \(last.threshold)%."))
            }
        }

        for limit in plan.limits where !limit.hasReset(at: now) {
            let body = limit.resetsAt.map { "Resets \(Format.reset($0, now: now))." } ?? ""
            alerts += check(id: limit.id, title: limit.title, percent: limit.percent, resetsAt: limit.resetsAt, body: body)
        }
        if let extra = plan.extraUsage, let percent = extra.percent {
            alerts += check(id: "extra_usage", title: "Extra usage", percent: percent, resetsAt: nil,
                            body: "\(extra.summary()) spent this month.")
        }
        return alerts
    }

    private mutating func check(id: String, title: String, percent: Double, resetsAt: Date?, body: String) -> [Alert] {
        let percent = Int(percent.rounded()) // as shown in the panel
        // A clear drop means a reset we weren't told about (a new month, a higher cap, a limit
        // reset early), so it may alert again.
        if let last = sent[id], percent <= last.threshold - 10 { sent[id] = nil }

        guard let reached = Self.thresholds.last(where: { percent >= $0 }),
              reached > sent[id]?.threshold ?? 0 else { return [] }
        sent[id] = Sent(title: title, threshold: reached, resetsAt: resetsAt)
        return [Alert(id: id, title: "\(title): \(percent)% used", body: body)]
    }
}
