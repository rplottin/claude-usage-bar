import Foundation

/// Where a limit is heading if usage carries on at its average pace since the window began.
enum Forecast: Equatable {
    /// Reaches 100% at this time, before the limit resets.
    case full(Date)
    /// Still below 100% when the limit resets.
    case endsAt(percent: Int)
}

extension PlanUsage.Limit {
    /// How long the limit runs from one reset to the next. Nil for kinds this app doesn't know.
    var windowLength: TimeInterval? {
        if id == "session" { return 5 * 3600 }
        if id.hasPrefix("weekly") { return 7 * 24 * 3600 }
        return nil
    }

    /// `readAt` is when the percentage was read. Nil when there is too little to go on: the first
    /// tenth of a window (half an hour of a session, most of a day of a week) says little about the rest.
    func forecast(readAt: Date) -> Forecast? {
        guard let resetsAt, let length = windowLength, percent > 0, percent < 100 else { return nil }
        let elapsed = length - resetsAt.timeIntervalSince(readAt)
        guard elapsed >= length / 10, elapsed < length else { return nil }

        let pace = percent / elapsed
        let atReset = pace * length
        if atReset >= 100 { return .full(readAt.addingTimeInterval((100 - percent) / pace)) }
        return .endsAt(percent: min(Int(atReset.rounded()), 99))
    }
}
