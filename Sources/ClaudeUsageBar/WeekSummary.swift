import Foundation

/// What a plan week came to, for the notification sent when it ends.
struct WeekSummary: Equatable, Sendable {
    let peak: Double
    let output: Int
    let cost: Double
    /// Some of the tokens came from models without a known price.
    let costIsPartial: Bool
    let busiestProject: String?

    init(_ week: LimitHistory.Week, entries: [Entry]) {
        let start = week.resetsAt.addingTimeInterval(-7 * 24 * 3600)
        var output = 0, cost = 0.0, partial = false
        var projects: [String: Int] = [:]
        for e in entries where e.date >= start && e.date < week.resetsAt {
            output += e.usage.output
            projects[e.project, default: 0] += e.usage.output
            if let c = e.cost { cost += c } else if e.usage.total > 0 { partial = true }
        }
        peak = week.peak
        self.output = output
        self.cost = cost
        costIsPartial = partial
        busiestProject = projects.filter { $0.value > 0 }.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    var alert: Alert {
        var body = "No Claude Code usage on this Mac."
        if output > 0, let busiestProject {
            body = "Claude Code wrote \(Format.tokens(output)) tokens on this Mac, most of them in \(busiestProject). "
                + "That's \(costIsPartial ? "at least" : "about") \(Format.dollars(cost)) at API prices."
        }
        return Alert(id: "week-summary", title: "Your Claude week: \(Int(peak.rounded()))% of the weekly limit", body: body)
    }
}
