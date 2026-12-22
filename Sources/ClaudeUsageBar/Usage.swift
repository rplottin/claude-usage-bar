import Foundation

struct Usage {
    var input = 0
    var output = 0
    var cacheWrite = 0
    var cacheRead = 0

    var total: Int { input + output + cacheWrite + cacheRead }

    static func += (lhs: inout Usage, rhs: Usage) {
        lhs.input += rhs.input
        lhs.output += rhs.output
        lhs.cacheWrite += rhs.cacheWrite
        lhs.cacheRead += rhs.cacheRead
    }

    /// Field-wise max, used when the same API message is logged more than once.
    func merged(with other: Usage) -> Usage {
        Usage(input: max(input, other.input),
              output: max(output, other.output),
              cacheWrite: max(cacheWrite, other.cacheWrite),
              cacheRead: max(cacheRead, other.cacheRead))
    }
}

/// One assistant API response from a Claude Code session log.
struct Entry {
    let key: String
    let date: Date
    let model: String
    let project: String
    var usage: Usage
}

/// Usage in the day, week or month that starts at `start`.
struct Period: Identifiable {
    let start: Date
    let usage: Usage
    var id: Date { start }
}

struct Ranked: Identifiable {
    let name: String
    let tokens: Int
    var id: String { name }
}

struct Summary {
    var today = Usage()
    var week = Usage()
    var month = Usage()
    var last7: [Period] = []
    /// Calendar weeks and months, oldest first, ending with the current one.
    var last12Weeks: [Period] = []
    var last12Months: [Period] = []
    /// Ranked by output tokens, like every headline figure: cache reads would drown out the rest.
    var modelsToday: [Ranked] = []
    var projectsWeek: [Ranked] = []
    var updated: Date?

    static func build(from entries: [Entry], now: Date = Date(), calendar cal: Calendar = .current) -> Summary {
        let startToday = cal.startOfDay(for: now)
        let start7 = cal.date(byAdding: .day, value: -6, to: startToday)!
        let startMonth = cal.date(from: cal.dateComponents([.year, .month], from: now))!

        var s = Summary()
        var days: [Date: Usage] = [:]
        var models: [String: Int] = [:]
        var projects: [String: Int] = [:]

        for e in entries {
            days[cal.startOfDay(for: e.date), default: Usage()] += e.usage
            if e.date >= startToday {
                s.today += e.usage
                models[e.model, default: 0] += e.usage.output
            }
            if e.date >= start7 {
                s.week += e.usage
                projects[e.project, default: 0] += e.usage.output
            }
            if e.date >= startMonth {
                s.month += e.usage
            }
        }

        s.last7 = (0..<7).map { i in
            let d = cal.date(byAdding: .day, value: i, to: start7)!
            return Period(start: d, usage: days[d] ?? Usage())
        }
        s.last12Weeks = periods(12, of: .weekOfYear, days: days, now: now, calendar: cal)
        s.last12Months = periods(12, of: .month, days: days, now: now, calendar: cal)
        s.modelsToday = ranked(models, limit: 4)
        s.projectsWeek = ranked(projects, limit: 5)
        s.updated = now
        return s
    }

    private static func periods(_ count: Int, of unit: Calendar.Component, days: [Date: Usage],
                                now: Date, calendar cal: Calendar) -> [Period] {
        var totals: [Date: Usage] = [:]
        for (day, usage) in days {
            totals[cal.dateInterval(of: unit, for: day)!.start, default: Usage()] += usage
        }
        let current = cal.dateInterval(of: unit, for: now)!.start
        return (1 - count...0).map { offset in
            // Step back from the current period, then snap to the start of the one landed in.
            let start = cal.dateInterval(of: unit, for: cal.date(byAdding: unit, value: offset, to: current)!)!.start
            return Period(start: start, usage: totals[start] ?? Usage())
        }
    }

    private static func ranked(_ dict: [String: Int], limit: Int) -> [Ranked] {
        dict.filter { $0.value > 0 }
            .sorted { ($1.value, $0.key) < ($0.value, $1.key) } // ties by name, so rows don't swap places
            .prefix(limit)
            .map { Ranked(name: $0.key, tokens: $0.value) }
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
        case .full(let date) where date.timeIntervalSince(now) < 12 * 3600:
            return "full around \(date.formatted(date: .omitted, time: .shortened)) at this pace"
        case .full(let date):
            return "full on \(date.formatted(.dateTime.weekday(.wide))) at this pace"
        }
    }

    static func model(_ name: String) -> String {
        name.hasPrefix("claude-") ? String(name.dropFirst("claude-".count)) : name
    }
}
