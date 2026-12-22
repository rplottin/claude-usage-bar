import Foundation

/// What the menu bar item shows. At most one figure above another: a wider item is one that macOS
/// hides beside a MacBook's notch.
struct MenuBarSettings: Codable, Equatable {
    enum Top: String, Codable, CaseIterable {
        case highest, session, weekly, nothing
    }
    enum Bottom: String, Codable, CaseIterable {
        case tokens, cost, nothing
    }

    var top = Top.highest
    var bottom = Bottom.tokens

    /// The figures to show. `plan` is nil unless it is recent enough to present as live; a dash
    /// stands in for a limit only when nothing else would be left to show.
    func figures(plan: PlanUsage?, today: Usage, now: Date = Date()) -> (top: String?, bottom: String?) {
        let limit: String?
        switch top {
        case .highest: limit = plan?.menuTitle(at: now)
        case .session: limit = plan?.menuTitle(at: now, only: "session")
        case .weekly: limit = plan?.menuTitle(at: now, only: "weekly_all")
        case .nothing: limit = nil
        }
        switch bottom {
        case .tokens: return (limit, Format.tokens(today.output))
        case .cost: return (limit, Format.dollars(today.cost))
        case .nothing: return (top == .nothing ? nil : limit ?? "–", nil)
        }
    }
}
