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

struct DayPoint: Identifiable {
    let day: Date
    let usage: Usage
    var id: Date { day }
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
    var last7: [DayPoint] = []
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
            if e.date >= startToday {
                s.today += e.usage
                models[e.model, default: 0] += e.usage.total
            }
            if e.date >= start7 {
                s.week += e.usage
                days[cal.startOfDay(for: e.date), default: Usage()] += e.usage
                projects[e.project, default: 0] += e.usage.total
            }
            if e.date >= startMonth {
                s.month += e.usage
            }
        }

        s.last7 = (0..<7).map { i in
            let d = cal.date(byAdding: .day, value: i, to: start7)!
            return DayPoint(day: d, usage: days[d] ?? Usage())
        }
        s.modelsToday = ranked(models, limit: 4)
        s.projectsWeek = ranked(projects, limit: 5)
        s.updated = now
        return s
    }

    private static func ranked(_ dict: [String: Int], limit: Int) -> [Ranked] {
        dict.sorted { $0.value > $1.value }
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

    static func model(_ name: String) -> String {
        name.hasPrefix("claude-") ? String(name.dropFirst("claude-".count)) : name
    }
}
