import Foundation

/// The highest weekly plan usage seen in each plan week. The server only reports the current week,
/// so this is saved between launches. It can miss usage while the app isn't running.
struct LimitHistory: Codable, Equatable, Sendable {
    struct Week: Codable, Equatable, Identifiable, Sendable {
        let resetsAt: Date
        var peak: Double
        var id: Date { resetsAt }
    }

    private(set) var weeks: [Week] = []

    mutating func record(_ plan: PlanUsage) {
        guard let limit = plan.limits.first(where: { $0.id == "weekly_all" }),
              let resetsAt = limit.resetsAt, !limit.hasReset(at: plan.fetched) else { return }

        if let last = weeks.last {
            let later = resetsAt.timeIntervalSince(last.resetsAt)
            // The same week, even if the server words its reset time slightly differently.
            if abs(later) < 24 * 3600 {
                weeks[weeks.count - 1].peak = max(last.peak, limit.percent)
                return
            }
            if later < 0 { return }
        }
        weeks.append(Week(resetsAt: resetsAt, peak: limit.percent))
        weeks = weeks.suffix(52)
    }
}
