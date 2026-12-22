import Foundation
import Testing
@testable import ClaudeUsageBar

struct PlanUsageTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func plan(age: TimeInterval = 0, _ limits: (percent: Double, resetsIn: TimeInterval?)...) -> PlanUsage {
        PlanUsage(limits: limits.enumerated().map { i, limit in
            .init(id: "\(i)", title: "", percent: limit.percent, resetsAt: limit.resetsIn.map(now.addingTimeInterval))
        }, weeklyByApp: [], fetched: now.addingTimeInterval(-age))
    }

    // MARK: Stale readings

    @Test func readingIsCurrentForFifteenMinutes() {
        #expect(plan(age: 0).isCurrent(at: now))
        #expect(plan(age: 15 * 60 - 1).isCurrent(at: now))
        #expect(!plan(age: 15 * 60).isCurrent(at: now))
        #expect(!plan(age: 9 * 3600).isCurrent(at: now))
    }

    @Test func menuTitleIsTheHighestLimit() {
        #expect(plan((10, 60), (34, 60)).menuTitle(at: now) == "34%")
        #expect(plan((90, nil), (34, 60)).menuTitle(at: now) == "90%")
        #expect(plan().menuTitle(at: now) == nil)
    }

    @Test func menuTitleLeavesOutLimitsThatHaveReset() {
        #expect(plan((90, -1), (34, 60)).menuTitle(at: now) == "34%")
        #expect(plan((90, 0), (34, 60)).menuTitle(at: now) == "34%")
        #expect(plan((90, -1)).menuTitle(at: now) == nil)
    }

    // MARK: Server response

    @Test func decodesAFullResponse() throws {
        let plan = try PlanUsageClient.decode(Data("""
        {
          "five_hour": {"utilization": 99, "resets_at": null},
          "limits": [
            {"kind": "session", "percent": 10, "percent_precise": 9.9, "resets_at": "2026-12-21T19:10:00+00:00", "scope": null},
            {"kind": "weekly_all", "percent": 35, "percent_precise": null, "resets_at": "2026-12-22T09:00:00.123456+00:00"},
            {"kind": "weekly_new_model", "percent": 3, "resets_at": null}
          ],
          "seven_day_breakdown": {"rows": [
            {"key": "claude_code", "display_name": "Claude Code", "percent": 5, "percent_of_limit": 2},
            {"key": "cowork", "display_name": "Cowork", "percent": 92, "percent_of_limit": 32}
          ]},
          "something_new": {"a": [1]}
        }
        """.utf8))
        #expect(plan.limits.map(\.title) == ["Session (5 hours)", "Weekly, all models", "Weekly New Model"])
        #expect(plan.limits.map(\.percent) == [9.9, 35, 3])
        #expect(plan.limits[0].resetsAt == (try Date("2026-12-21T19:10:00Z", strategy: .iso8601)))
        #expect(plan.limits[1].resetsAt != nil)
        #expect(plan.limits[2].resetsAt == nil)
        #expect(plan.weeklyByApp.map(\.name) == ["Cowork", "Claude Code"])
        #expect(plan.isCurrent())
    }

    @Test(arguments: ["", #""limits": [], "#, #""limits": null, "#])
    func fallsBackToTheWindowsWhenThereIsNoLimitsList(limits: String) throws {
        let plan = try PlanUsageClient.decode(Data("""
        {\(limits)"five_hour": {"utilization": 12, "resets_at": "2026-12-21T19:10:00Z"},
         "seven_day": {"utilization": 34}, "seven_day_breakdown": null}
        """.utf8))
        #expect(plan.limits.map(\.id) == ["session", "weekly_all"])
        #expect(plan.limits.map(\.percent) == [12, 34])
        #expect(plan.weeklyByApp.isEmpty)
    }

    @Test(arguments: ["", "<html>", "[]", #"{"limits": "none"}"#])
    func rejectsAResponseItCannotRead(body: String) {
        #expect { try PlanUsageClient.decode(Data(body.utf8)) } throws: {
            if case PlanUsageClient.Failure.badResponse = $0 { true } else { false }
        }
    }

    // MARK: Extra usage

    private func extra(_ json: String) throws -> PlanUsage {
        try PlanUsageClient.decode(Data(#"{"five_hour": {"utilization": 12}, "extra_usage": \#(json)}"#.utf8))
    }

    private let british = Locale(identifier: "en_GB")

    @Test func readsExtraUsageInTheCurrencysSmallestUnit() throws {
        let plan = try extra(#"{"is_enabled": true, "used_credits": 112, "monthly_limit": 500, "decimal_places": 2, "currency": "GBP"}"#)
        let usage = try #require(plan.extraUsage)
        #expect(usage.spent == Decimal(string: "1.12"))
        #expect(usage.monthlyCap == 5)
        #expect(usage.summary(locale: british) == "£1.12 of £5.00")
        #expect(abs(try #require(usage.percent) - 22.4) < 0.001)
    }

    @Test func handlesCurrenciesWithoutPence() throws {
        let plan = try extra(#"{"is_enabled": true, "used_credits": 1200, "monthly_limit": 3000, "decimal_places": 0, "currency": "JPY"}"#)
        #expect(plan.extraUsage?.summary(locale: british) == "JP¥1,200 of JP¥3,000")
    }

    @Test func extraUsageWithoutACapHasNoPercentage() throws {
        let plan = try extra(#"{"is_enabled": true, "used_credits": 112, "monthly_limit": null, "decimal_places": 2, "currency": "GBP"}"#)
        #expect(plan.extraUsage?.summary(locale: british) == "£1.12")
        #expect(plan.extraUsage?.percent == nil)
        #expect(PlanUsage.ExtraUsage(spent: 1, monthlyCap: 0, currency: "GBP").percent == nil)
    }

    @Test func overspendingDoesNotChangeTheMenuTitle() throws {
        let plan = try extra(#"{"is_enabled": true, "used_credits": 112, "monthly_limit": 100, "decimal_places": 2, "currency": "GBP"}"#)
        #expect(Int(try #require(plan.extraUsage?.percent).rounded()) == 112)
        #expect(plan.menuTitle() == "12%")
    }

    /// Without the number of decimal places, 112 could be £1.12 or £112, so show nothing.
    @Test(arguments: ["null", "{}", #""none""#,
                      #"{"is_enabled": false, "used_credits": 112, "monthly_limit": 100, "decimal_places": 2, "currency": "GBP"}"#,
                      #"{"is_enabled": true, "used_credits": 112, "monthly_limit": 100, "currency": "GBP"}"#])
    func offOrUnreadableExtraUsageIsHiddenAndKeepsTheLimits(json: String) throws {
        let plan = try extra(json)
        #expect(plan.extraUsage == nil)
        #expect(plan.limits.map(\.percent) == [12])
    }

    // MARK: Saved login

    private func credentials(expiresIn seconds: Double) -> Data {
        Data(#"{"claudeAiOauth":{"accessToken":"made-up","expiresAt":\#(Int((now.timeIntervalSince1970 + seconds) * 1000))}}"#.utf8)
    }

    @Test func usesATokenThatHasNotExpired() throws {
        #expect(try PlanUsageClient.accessToken(from: credentials(expiresIn: 60), now: now) == "made-up")
    }

    @Test func reportsAnExpiredToken() {
        #expect { try PlanUsageClient.accessToken(from: credentials(expiresIn: -60), now: now) } throws: {
            if case PlanUsageClient.Failure.expired = $0 { true } else { false }
        }
    }

    @Test(arguments: ["", "{}", #"{"claudeAiOauth":{}}"#])
    func reportsAMissingLogin(saved: String) {
        #expect { try PlanUsageClient.accessToken(from: Data(saved.utf8), now: now) } throws: {
            if case PlanUsageClient.Failure.noCredentials = $0 { true } else { false }
        }
    }
}
