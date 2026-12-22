import Foundation

struct Usage: Equatable, Sendable {
    var input = 0
    var output = 0
    var cacheWrite = 0
    var cacheRead = 0
    /// The part of `cacheWrite` kept for an hour, which costs more.
    var cacheWrite1h = 0
    /// Estimated API cost in US dollars, leaving out the models in `unpriced`.
    var cost = 0.0
    var unpriced: Set<String> = []

    var total: Int { input + output + cacheWrite + cacheRead }

    static func += (lhs: inout Usage, rhs: Usage) {
        lhs.input += rhs.input
        lhs.output += rhs.output
        lhs.cacheWrite += rhs.cacheWrite
        lhs.cacheRead += rhs.cacheRead
        lhs.cacheWrite1h += rhs.cacheWrite1h
        lhs.cost += rhs.cost
        lhs.unpriced.formUnion(rhs.unpriced)
    }

    /// Field-wise max, used when the same API message is logged more than once.
    func merged(with other: Usage) -> Usage {
        Usage(input: max(input, other.input),
              output: max(output, other.output),
              cacheWrite: max(cacheWrite, other.cacheWrite),
              cacheRead: max(cacheRead, other.cacheRead),
              cacheWrite1h: max(cacheWrite1h, other.cacheWrite1h))
    }
}

/// One assistant API response from a Claude Code session log.
struct Entry: Sendable {
    let key: String
    let date: Date
    let model: String
    let project: String
    var usage: Usage
    /// Subagents share the session that started them.
    var session = ""
    var fast = false
    var usOnly = false

    /// Estimated API cost in US dollars, or nil for a model without a known price.
    var cost: Double? { Pricing.cost(of: usage, model: model, fast: fast, usOnly: usOnly) }
}

/// Usage in the day, week or month that starts at `start`.
struct Period: Identifiable, Sendable {
    let start: Date
    let usage: Usage
    var id: Date { start }
}

struct Ranked: Identifiable, Sendable {
    /// Differs from the name for sessions, which can share a title.
    let id: String
    let name: String
    let tokens: Int
    /// Where a session was started, which is where it can be continued.
    var folder: String?
}

struct Spend: Identifiable, Equatable, Sendable {
    let name: String
    let cost: Double
    var id: String { name }
}

struct Summary: Sendable {
    var today = Usage()
    var week = Usage()
    var month = Usage()
    /// The same stretch of the day, seven days or month before, up to the same time. Nil when the
    /// logs don't go back that far: Claude Code deletes old ones, and part of a period would make
    /// any increase look bigger than it was.
    var previousDay: Usage?
    var previousWeek: Usage?
    var previousMonth: Usage?
    var last7: [Period] = []
    /// Calendar weeks and months, oldest first, ending with the current one.
    var last12Weeks: [Period] = []
    var last12Months: [Period] = []
    /// Every day and month with usage in the logs, oldest first.
    var allDays: [Period] = []
    var allMonths: [Period] = []
    /// Ranked by output tokens, like every headline figure: cache reads would drown out the rest.
    var modelsToday: [Ranked] = []
    var projectsWeek: [Ranked] = []
    var sessionsWeek: [Ranked] = []
    /// This month's estimated cost, highest first.
    var costByModel: [Spend] = []
    var costByProject: [Spend] = []
    var updated: Date?

    static func build(from entries: [Entry], titles: [String: String] = [:], folders: [String: String] = [:],
                      now: Date = Date(), calendar cal: Calendar = .current) -> Summary {
        let startToday = cal.startOfDay(for: now)
        let start7 = cal.date(byAdding: .day, value: -6, to: startToday)!
        let startMonth = cal.date(from: cal.dateComponents([.year, .month], from: now))!

        var s = Summary()
        var days: [Date: Usage] = [:]
        var models: [String: Int] = [:]
        var projects: [String: Int] = [:]
        var sessions: [String: Int] = [:]
        var sessionStart: [String: Date] = [:]
        var modelCosts: [String: Double] = [:]
        var projectCosts: [String: Double] = [:]

        func before(_ unit: Calendar.Component, _ value: Int, from start: Date) -> (range: Range<Date>, usage: Usage) {
            let from = cal.date(byAdding: unit, value: -value, to: start)!
            return (from..<max(from, cal.date(byAdding: unit, value: -value, to: now)!), Usage())
        }
        var previous = [before(.day, 1, from: startToday), before(.day, 7, from: start7), before(.month, 1, from: startMonth)]

        for var e in entries {
            if let cost = e.cost {
                e.usage.cost = cost
            } else if e.usage.total > 0 {
                e.usage.unpriced = [e.model]
            }
            for i in previous.indices where previous[i].range.contains(e.date) { previous[i].usage += e.usage }
            sessionStart[e.session] = min(e.date, sessionStart[e.session] ?? e.date)
            days[cal.startOfDay(for: e.date), default: Usage()] += e.usage
            if e.date >= startToday {
                s.today += e.usage
                models[e.model, default: 0] += e.usage.output
            }
            if e.date >= start7 {
                s.week += e.usage
                projects[e.project, default: 0] += e.usage.output
                sessions[e.session, default: 0] += e.usage.output
            }
            if e.date >= startMonth {
                s.month += e.usage
                modelCosts[e.model, default: 0] += e.usage.cost
                projectCosts[e.project, default: 0] += e.usage.cost
            }
        }

        s.last7 = (0..<7).map { i in
            let d = cal.date(byAdding: .day, value: i, to: start7)!
            return Period(start: d, usage: days[d] ?? Usage())
        }
        s.last12Weeks = periods(12, of: .weekOfYear, days: days, now: now, calendar: cal)
        s.last12Months = periods(12, of: .month, days: days, now: now, calendar: cal)
        let logsStart = entries.map(\.date).min() ?? now
        let known = previous.map { $0.range.lowerBound >= logsStart ? $0.usage : nil }
        (s.previousDay, s.previousWeek, s.previousMonth) = (known[0], known[1], known[2])
        s.costByModel = highest(modelCosts)
        s.costByProject = highest(projectCosts)
        s.modelsToday = ranked(models, limit: 4)
        s.projectsWeek = ranked(projects, limit: 5)
        s.sessionsWeek = ranked(sessions, limit: 5).map { r in
            let started = sessionStart[r.id]!.formatted(.dateTime.day().month(.abbreviated).hour().minute())
            return Ranked(id: r.id, name: titles[r.id] ?? "Untitled, \(started)", tokens: r.tokens, folder: folders[r.id])
        }
        s.allDays = days.map { Period(start: $0.key, usage: $0.value) }.sorted { $0.start < $1.start }
        s.allMonths = totals(days, of: .month, calendar: cal).map { Period(start: $0.key, usage: $0.value) }.sorted { $0.start < $1.start }
        s.updated = now
        return s
    }

    private static func periods(_ count: Int, of unit: Calendar.Component, days: [Date: Usage],
                                now: Date, calendar cal: Calendar) -> [Period] {
        let totals = totals(days, of: unit, calendar: cal)
        let current = cal.dateInterval(of: unit, for: now)!.start
        return (1 - count...0).map { offset in
            // Step back from the current period, then snap to the start of the one landed in.
            let start = cal.dateInterval(of: unit, for: cal.date(byAdding: unit, value: offset, to: current)!)!.start
            return Period(start: start, usage: totals[start] ?? Usage())
        }
    }

    private static func totals(_ days: [Date: Usage], of unit: Calendar.Component, calendar cal: Calendar) -> [Date: Usage] {
        var totals: [Date: Usage] = [:]
        for (day, usage) in days {
            totals[cal.dateInterval(of: unit, for: day)!.start, default: Usage()] += usage
        }
        return totals
    }

    private static func highest(_ costs: [String: Double]) -> [Spend] {
        costs.filter { $0.value > 0 }.map { Spend(name: $0.key, cost: $0.value) }
            .sorted { ($1.cost, $0.name) < ($0.cost, $1.name) }
            .prefix(5).map { $0 }
    }

    private static func ranked(_ dict: [String: Int], limit: Int) -> [Ranked] {
        dict.filter { $0.value > 0 }
            .sorted { ($1.value, $0.key) < ($0.value, $1.key) } // ties by name, so rows don't swap places
            .prefix(limit)
            .map { Ranked(id: $0.key, name: $0.key, tokens: $0.value) }
    }
}

enum Format {
    static func tokens(_ n: Int) -> String {
        let d = Double(n)
        switch d {
        case 1_000_000_000...: return String(format: "%.1fB", d / 1_000_000_000)
        case 1_000_000...: return String(format: "%.1fM", d / 1_000_000)
        case 1_000...: return String(format: "%.0fK", d / 1_000)
        default: return "\(n)"
        }
    }

    /// Short enough for the menu bar: "$3.42", "$128" or "$1.2K".
    static func dollars(_ amount: Double) -> String {
        if amount < 9.995 { return String(format: "$%.2f", amount) }
        if amount < 999.5 { return String(format: "$%.0f", amount) }
        return String(format: "$%.1fK", amount / 1000)
    }

    /// "↑ 40%", "↓ 12%" or "↑ 12×", for output now against output before. Nil with nothing to compare.
    static func change(_ now: Usage, from before: Usage?) -> String? {
        guard let before, before.output > 0 else { return nil }
        let ratio = Double(now.output) / Double(before.output)
        if ratio >= 10 { return String(format: "↑ %.0f×", ratio) }
        let percent = Int(((ratio - 1) * 100).rounded())
        return percent == 0 ? "= same" : "\(percent > 0 ? "↑" : "↓") \(abs(percent))%"
    }

    /// "in 2h 5m" within a day, "Tue 09:00" after that.
    static func reset(_ date: Date, now: Date = Date()) -> String {
        let seconds = date.timeIntervalSince(now)
        if seconds <= 0 { return "now" }
        if seconds < 24 * 3600 {
            let h = Int(seconds) / 3600, m = (Int(seconds) % 3600) / 60
            return h > 0 ? "in \(h)h \(m)m" : "in \(m)m"
        }
        return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    /// "about 55% at this pace", "full around 14:30 at this pace" or "full on Friday at this pace".
    static func forecast(_ forecast: Forecast, now: Date = Date()) -> String {
        switch forecast {
        case .endsAt(let percent):
            return "about \(percent)% at this pace"
        case .full(let date):
            return "full \(fullTime(date, now: now)) at this pace"
        }
    }

    /// "around 14:30" within 12 hours, "on Friday" after that: the estimate is no finer than a day.
    static func fullTime(_ date: Date, now: Date = Date()) -> String {
        date.timeIntervalSince(now) < 12 * 3600
            ? "around \(date.formatted(date: .omitted, time: .shortened))"
            : "on \(date.formatted(.dateTime.weekday(.wide)))"
    }

    static func model(_ name: String) -> String {
        name.hasPrefix("claude-") ? String(name.dropFirst("claude-".count)) : name
    }
}
