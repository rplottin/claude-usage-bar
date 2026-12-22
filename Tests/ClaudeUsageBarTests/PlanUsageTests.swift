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
