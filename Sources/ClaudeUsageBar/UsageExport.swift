import AppKit
import UniformTypeIdentifiers

/// Token totals as a spreadsheet file.
enum UsageExport {
    enum Grouping: String { case day, month }

    /// Plain numbers and ISO dates, which spreadsheets read the same way in every language.
    static func csv(_ periods: [Period], by grouping: Grouping, calendar: Calendar = .current) -> String {
        let header = "Date,Output tokens,Input tokens,Cache write tokens,Cache read tokens,Total tokens,Estimated API cost (USD)"
        let rows = periods.map { p in
            let d = calendar.dateComponents([.year, .month, .day], from: p.start), u = p.usage
            let date = grouping == .day ? String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!) : String(format: "%04d-%02d", d.year!, d.month!)
            // Left empty when a model's price isn't known: a partial cost would look like the whole one.
            let cost = u.unpriced.isEmpty ? String(format: "%.2f", u.cost) : ""
            return "\(date),\(u.output),\(u.input),\(u.cacheWrite),\(u.cacheRead),\(u.total),\(cost)"
        }
        return ([header] + rows).joined(separator: "\r\n") + "\r\n"
    }

    static func write(_ summary: Summary, by grouping: Grouping, to url: URL) throws {
        try csv(grouping == .day ? summary.allDays : summary.allMonths, by: grouping)
            .write(to: url, atomically: true, encoding: .utf8)
    }

    @MainActor
    static func save(_ summary: Summary, by grouping: Grouping) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Claude Code usage by \(grouping.rawValue).csv"
        NSApp.activate(ignoringOtherApps: true) // otherwise the dialog opens behind other windows
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try write(summary, by: grouping, to: url)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }
}
