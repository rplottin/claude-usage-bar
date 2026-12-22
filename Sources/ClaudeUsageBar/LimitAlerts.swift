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
            let percent = Int(limit.percent.rounded()) // as shown in the panel
            // A clear drop means the limit was reset early, so it may alert again.
            if let last = sent[limit.id], percent <= last.threshold - 10 { sent[limit.id] = nil }

            guard let reached = Self.thresholds.last(where: { percent >= $0 }),
                  reached > sent[limit.id]?.threshold ?? 0 else { continue }
            sent[limit.id] = Sent(title: limit.title, threshold: reached, resetsAt: limit.resetsAt)
            alerts.append(Alert(id: limit.id, title: "\(limit.title): \(percent)% used",
                                body: limit.resetsAt.map { "Resets \(Format.reset($0, now: now))." } ?? ""))
        }
        return alerts
    }
}
