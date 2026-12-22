import Foundation
import Testing
@testable import ClaudeUsageBar

struct PricingTests {
    private let million = 1_000_000

    private func cost(_ usage: Usage, _ model: String = "claude-opus-5-6", fast: Bool = false, usOnly: Bool = false) -> Double {
        Pricing.cost(of: usage, model: model, fast: fast, usOnly: usOnly) ?? -1
    }

    private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

    @Test func pricesEachKindOfToken() {
        #expect(close(cost(Usage(input: million)), 4))
        #expect(close(cost(Usage(output: million)), 20))
        #expect(close(cost(Usage(cacheRead: million)), 0.20))
        #expect(close(cost(Usage(cacheWrite: million)), 5), "five minutes: 1.25 times the input price")
        #expect(close(cost(Usage(cacheWrite: million, cacheWrite1h: million)), 8), "an hour: twice the input price")
        #expect(close(cost(Usage(input: million, output: million, cacheWrite: 2 * million, cacheRead: million, cacheWrite1h: million)), 37.2))
    }

    @Test func ignoresTheReleaseDateInAModelName() {
        #expect(close(cost(Usage(output: million), "claude-haiku-4-5-20251001"), 5))
        #expect(close(cost(Usage(output: million), "claude-opus-4-5-20251101"), 25))
    }

    @Test func haikuCostsMoreForLongPrompts() {
        #expect(close(cost(Usage(output: million, cacheRead: 100_000), "claude-haiku-5-5"), 0.501))
        #expect(close(cost(Usage(output: million, cacheRead: 100_001), "claude-haiku-5-5"), 5 * (0.5 + 0.00100001)))
        #expect(close(cost(Usage(input: 50_000, cacheWrite: 50_001), "claude-haiku-5-5"), 5 * (0.005 + 0.0062501250) ), "cached or not")
        #expect(close(cost(Usage(output: million, cacheRead: 100_001), "claude-haiku-4-5"), 5.0100001), "only on Haiku 5.5")
    }

    @Test func fastModeAndUSOnlyCostMore() {
        #expect(close(cost(Usage(output: million), fast: true), 40))
        #expect(close(cost(Usage(output: million), usOnly: true), 22))
        #expect(close(cost(Usage(output: million), fast: true, usOnly: true), 44))
    }

    @Test func doesNotGuessUnknownPrices() {
        #expect(Pricing.cost(of: Usage(output: 1), model: "claude-opus-9") == nil)
        #expect(Pricing.cost(of: Usage(output: 1), model: "claude-opus-5-6-turbo") == nil)
        #expect(Pricing.cost(of: Usage(output: 1), model: "claude-haiku-4-5", fast: true) == nil, "no known fast price")
    }
}

struct UsageExportTests {
    @Test func savesDaysOrMonthsOverAnEarlierFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("usage-bar-\(UUID().uuidString).csv")
        defer { try? FileManager.default.removeItem(at: url) }
        var summary = Summary()
        summary.allDays = [1, 2, 3].map { Period(start: Date(timeIntervalSince1970: $0 * 86400), usage: Usage(output: 1)) }
        summary.allMonths = [Period(start: Date(timeIntervalSince1970: 86400), usage: Usage(output: 3))]
        try UsageExport.write(summary, by: .day, to: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == UsageExport.csv(summary.allDays, by: .day))
        try UsageExport.write(summary, by: .month, to: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == UsageExport.csv(summary.allMonths, by: .month))
    }

    @Test func writesPlainNumbersAndDates() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let day = Date(timeIntervalSince1970: 1_772_323_200) // 1 March 2026
        let csv = UsageExport.csv([
            Period(start: day, usage: Usage(input: 1, output: 1234567, cacheWrite: 3, cacheRead: 4, cost: 1234.567)),
            Period(start: day.addingTimeInterval(86400), usage: Usage(output: 5, cost: 9, unpriced: ["mystery"])),
        ], by: .day, calendar: utc)
        #expect(csv == """
        Date,Output tokens,Input tokens,Cache write tokens,Cache read tokens,Total tokens,Estimated API cost (USD)\r
        2026-03-01,1234567,1,3,4,1234575,1234.57\r
        2026-03-02,5,0,0,0,5,\r

        """)
    }
}
