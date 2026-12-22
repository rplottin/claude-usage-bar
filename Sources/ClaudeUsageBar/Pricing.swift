import Foundation

/// Claude API list prices, to estimate what Claude Code usage would cost there. Subscribers pay for
/// a plan instead, so this is a comparison, not a bill. Tokens only: web searches aren't included.
/// From https://platform.claude.com/docs/en/about-claude/pricing on 22 December 2026.
enum Pricing {
    /// US dollars per million tokens. Cache writes cost 1.25 times the input price for five minutes
    /// and twice the input price for an hour, on every model.
    private struct Price {
        let input: Double
        let output: Double
        let cacheRead: Double
    }

    private static let prices: [String: Price] = [
        "claude-fable-5-2": Price(input: 8, output: 40, cacheRead: 0.20),
        "claude-fable-5-1": Price(input: 10, output: 50, cacheRead: 0.25),
        "claude-fable-5": Price(input: 10, output: 50, cacheRead: 1),
        "claude-opus-5-6": Price(input: 4, output: 20, cacheRead: 0.20),
        "claude-opus-5-5": Price(input: 4, output: 20, cacheRead: 0.20),
        "claude-opus-5": Price(input: 5, output: 25, cacheRead: 0.50),
        "claude-opus-4-8": Price(input: 5, output: 25, cacheRead: 0.50),
        "claude-opus-4-7": Price(input: 5, output: 25, cacheRead: 0.50),
        "claude-opus-4-6": Price(input: 5, output: 25, cacheRead: 0.50),
        "claude-opus-4-5": Price(input: 5, output: 25, cacheRead: 0.50),
        "claude-sonnet-5-6": Price(input: 2, output: 10, cacheRead: 0.10),
        "claude-sonnet-5-5": Price(input: 2, output: 10, cacheRead: 0.10),
        "claude-sonnet-5": Price(input: 2, output: 10, cacheRead: 0.20),
        "claude-sonnet-4-6": Price(input: 3, output: 15, cacheRead: 0.30),
        "claude-sonnet-4-5": Price(input: 3, output: 15, cacheRead: 0.30),
        "claude-haiku-5-5": Price(input: 0.10, output: 0.50, cacheRead: 0.01),
        "claude-haiku-4-5": Price(input: 1, output: 5, cacheRead: 0.10),
    ]

    /// Models whose fast mode costs twice as much.
    private static let fastModels: Set = ["claude-fable-5-2", "claude-opus-5-6", "claude-opus-5-5", "claude-opus-5"]

    /// The cost of one request in US dollars, or nil if its price isn't known.
    static func cost(of usage: Usage, model: String, fast: Bool = false, usOnly: Bool = false) -> Double? {
        // Some IDs end in a release date: claude-haiku-4-5-20251001.
        let name = model.replacingOccurrences(of: #"-\d{8}$"#, with: "", options: .regularExpression)
        guard let price = prices[name] else { return nil }

        var factor = 1.0
        if fast {
            guard fastModels.contains(name) else { return nil }
            factor *= 2
        }
        if usOnly { factor *= 1.1 }
        // Haiku 5.5 charges five times as much for prompts over 100,000 tokens, cached ones included.
        if name == "claude-haiku-5-5", usage.input + usage.cacheWrite + usage.cacheRead > 100_000 { factor *= 5 }

        let writes = Double(usage.cacheWrite - usage.cacheWrite1h) * 1.25 + Double(usage.cacheWrite1h) * 2
        let input = (Double(usage.input) + writes) * price.input + Double(usage.cacheRead) * price.cacheRead
        return factor * (input + Double(usage.output) * price.output) / 1_000_000
    }
}
