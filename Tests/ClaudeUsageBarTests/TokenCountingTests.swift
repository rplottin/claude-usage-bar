import Foundation
import Testing
@testable import ClaudeUsageBar

/// Reading Claude Code's session logs, using made-up logs in a temporary folder.
final class LogScannerTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("usage-bar-\(UUID().uuidString)")
    private lazy var scanner = LogScanner(root: root)

    deinit { try? FileManager.default.removeItem(at: root) }

    private func write(_ path: String, _ lines: String...) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    private func line(id: String, output: Int = 1, type: String = "assistant", model: String = "claude-test",
                      time: String = "2026-03-10T12:00:00.000Z") -> String {
        """
        {"type":"\(type)","timestamp":"\(time)","requestId":"req-\(id)","cwd":"/Users/me/dev/my-app",\
        "message":{"id":"\(id)","model":"\(model)","usage":{"input_tokens":1,"output_tokens":\(output),\
        "cache_creation_input_tokens":10,"cache_read_input_tokens":100}}}
        """
    }

    @Test func readsEveryTokenType() throws {
        try write("app/session.jsonl", line(id: "a", output: 5))
        let entry = try #require(scanner.scan().first)
        #expect(entry.usage.input == 1)
        #expect(entry.usage.output == 5)
        #expect(entry.usage.cacheWrite == 10)
        #expect(entry.usage.cacheRead == 100)
        #expect(entry.usage.total == 116)
        #expect(entry.model == "claude-test")
        #expect(entry.project == "my-app")
    }

    @Test func messageLoggedSeveralTimesCountsOnceWithItsFinalOutput() throws {
        try write("app/session.jsonl", line(id: "a", output: 2), line(id: "a", output: 50), line(id: "a", output: 50))
        #expect(scanner.scan().map(\.usage.output) == [50])
    }

    @Test func resumedSessionIsNotCountedTwice() throws {
        try write("app/first.jsonl", line(id: "a", output: 5))
        try write("app/resumed.jsonl", line(id: "a", output: 5), line(id: "b", output: 7))
        #expect(scanner.scan().map(\.usage.output).sorted() == [5, 7])
    }

    @Test func copiesThatDisagreeCountTheLargerOne() throws {
        // Each file has the complete copy of one message, so the result can't depend on file order.
        try write("app/first.jsonl", line(id: "a", output: 50), line(id: "b", output: 2))
        try write("app/resumed.jsonl", line(id: "a", output: 3), line(id: "b", output: 70))
        #expect(scanner.scan().map(\.usage.output).sorted() == [50, 70])
    }

    @Test func subagentLogsAreIncluded() throws {
        try write("app/session.jsonl", line(id: "a", output: 5))
        try write("app/session/subagents/agent-1.jsonl", line(id: "b", output: 7))
        #expect(scanner.scan().map(\.usage.output).sorted() == [5, 7])
    }

    @Test func otherLinesAreIgnored() throws {
        try write("app/session.jsonl", line(id: "a", output: 5), line(id: "b", type: "progress"),
                  line(id: "c", model: "<synthetic>"), line(id: "d", time: "yesterday"),
                  #"{"type":"assistant","message":{"usage":{"output_to"#, "")
        try write("app/notes.txt", line(id: "e"))
        #expect(scanner.scan().map(\.usage.output) == [5])
    }

    @Test func readsTimesWithAndWithoutFractions() throws {
        try write("app/session.jsonl", line(id: "a", time: "2026-03-10T12:00:00Z"), line(id: "b", time: "2026-03-10T12:00:00.500Z"))
        let start = try Date("2026-03-10T12:00:00Z", strategy: .iso8601)
        #expect(scanner.scan().map { $0.date.timeIntervalSince(start) }.sorted() == [0, 0.5])
    }

    @Test func laterScansNoticeNewLinesAndDeletedFiles() throws {
        try write("app/one.jsonl", line(id: "a", output: 5))
        try write("app/two.jsonl", line(id: "b", output: 7))
        #expect(scanner.scan().count == 2)
        try write("app/one.jsonl", line(id: "a", output: 5), line(id: "c", output: 9))
        #expect(scanner.scan().map(\.usage.output).sorted() == [5, 7, 9])
        try FileManager.default.removeItem(at: root.appendingPathComponent("app/two.jsonl"))
        #expect(scanner.scan().map(\.usage.output).sorted() == [5, 9])
    }

    @Test func sessionNamesPreferTheUsersOwnAndTheLatest() throws {
        try write("app/one.jsonl", line(id: "a"), #"{"type":"ai-title","aiTitle":"First guess","sessionId":"one"}"#,
                  #"{"type":"ai-title","aiTitle":"Better guess","sessionId":"one"}"#)
        try write("app/two.jsonl", #"{"type":"custom-title","customTitle":"Mine","sessionId":"two"}"#,
                  #"{"type":"ai-title","aiTitle":"Guess","sessionId":"two"}"#)
        try write("app/three.jsonl", #"{"type":"user","message":"the \"aiTitle\" of this","sessionId":"three"}"#)
        _ = scanner.scan()
        #expect(scanner.titles == ["one": "Better guess", "two": "Mine"])
        _ = scanner.scan() // unchanged files come from the cache
        #expect(scanner.titles == ["one": "Better guess", "two": "Mine"])
    }

    @Test func sessionsKeepTheFolderTheyStartedIn() throws {
        try write("app/s1.jsonl", #"{"type":"permission-mode","sessionId":"s1"}"#, #"{"type":"user","cwd":"/start","sessionId":"s1"}"#,
                  #"{"type":"user","cwd":"/later","sessionId":"s1"}"#)
        try write("app/s1/subagents/agent-1.jsonl", #"{"type":"user","cwd":"/elsewhere","sessionId":"s1"}"#)
        try write("app/s2/subagents/agent-1.jsonl", #"{"type":"user","cwd":"/elsewhere","sessionId":"s2"}"#)
        _ = scanner.scan()
        #expect(scanner.folders == ["s1": "/start"])
    }

    /// Continuing a session here makes a copy, which repeats the original's messages.
    @Test func copiedMessagesCountForTheOriginalSession() throws {
        func line(_ session: String, _ id: String) -> String {
            #"{"type":"assistant","timestamp":"2026-03-10T12:00:00Z","requestId":"r","sessionId":"\#(session)","message":{"id":"\#(id)","model":"m","usage":{"output_tokens":1}}}"#
        }
        try write("app/z-original.jsonl", line("original", "1"))
        Thread.sleep(forTimeInterval: 0.02)
        try write("app/a-copy.jsonl", line("copy", "1"), line("copy", "2"))
        #expect(scanner.scan().sorted { $0.key < $1.key }.map(\.session) == ["original", "copy"])
    }

    @Test func readsWhatAffectsSessionsAndCost() throws {
        try write("app/s1/subagents/agent-1.jsonl", """
        {"type":"assistant","timestamp":"2026-03-10T12:00:00Z","requestId":"r","sessionId":"s1","message":{"id":"a","model":"m",\
        "usage":{"output_tokens":1,"cache_creation_input_tokens":10,"cache_creation":{"ephemeral_1h_input_tokens":7,"ephemeral_5m_input_tokens":3},\
        "speed":"fast","inference_geo":"us"}}}
        """)
        try write("app/s2.jsonl", line(id: "b"))
        let entries = scanner.scan().sorted { $0.key < $1.key }
        #expect(entries.map(\.session) == ["s1", "s2"], "a subagent belongs to its session")
        #expect(entries.map(\.usage.cacheWrite1h) == [7, 0])
        #expect(entries.map(\.fast) == [true, false])
        #expect(entries.map(\.usOnly) == [true, false])
    }

    @Test func missingLogFolderMeansNoUsage() {
        #expect(scanner.scan().isEmpty)
    }
}

/// Adding usage up by day, week and month, in a time zone where local and UTC dates differ.
struct SummaryTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func entry(_ date: Date, _ tokens: Int, model: String = "m", project: String = "p") -> Entry {
        Entry(key: UUID().uuidString, date: date, model: model, project: project, usage: Usage(output: tokens))
    }

    @Test func daysStartAtLocalMidnight() {
        // 23:59 and 00:01 in New York are both on 20 March in UTC.
        let s = Summary.build(from: [entry(date(3, 19, 23, 59), 1), entry(date(3, 20, 0, 1), 10)],
                              now: date(3, 20, 15), calendar: calendar)
        #expect(s.today.total == 10)
        #expect(s.last7.map(\.usage.total) == [0, 0, 0, 0, 0, 1, 10])
    }

    @Test func weekIsTodayAndTheSixDaysBefore() {
        let s = Summary.build(from: [entry(date(3, 13, 23, 59), 1), entry(date(3, 14, 0), 10), entry(date(3, 20, 9), 100)],
                              now: date(3, 20, 15), calendar: calendar)
        #expect(s.week.total == 110)
        #expect(s.last7.map(\.usage.total) == [10, 0, 0, 0, 0, 0, 100])
        #expect(s.month.total == 111)
    }

    @Test func monthIsTheCalendarMonthEvenWhenTheWeekStartsEarlier() {
        let s = Summary.build(from: [entry(date(12, 31, 23, 59, year: 2025), 1), entry(date(1, 1, 0), 10)],
                              now: date(1, 3, 12), calendar: calendar)
        #expect(s.month.total == 10)
        #expect(s.week.total == 11)
    }

    @Test func weekSurvivesAClockChange() {
        // Clocks went forward in New York on 8 March 2026.
        let s = Summary.build(from: (5...11).map { entry(date(3, $0, 12), $0) }, now: date(3, 11, 15), calendar: calendar)
        #expect(s.last7.map(\.usage.total) == [5, 6, 7, 8, 9, 10, 11])
    }

    @Test func weeksStartOnTheCalendarsFirstDay() {
        var monday = calendar
        monday.firstWeekday = 2
        // Sunday 15 March and Monday 16 March 2026.
        let entries = [entry(date(3, 15, 23, 59), 1), entry(date(3, 16, 0), 10), entry(date(3, 20, 9), 100)]
        let s = Summary.build(from: entries, now: date(3, 20, 15), calendar: monday)
        #expect(s.last12Weeks.count == 12)
        #expect(s.last12Weeks.suffix(2).map(\.usage.total) == [1, 110])
        #expect(s.last12Weeks.last?.start == date(3, 16, 0))

        var sunday = calendar
        sunday.firstWeekday = 1
        #expect(Summary.build(from: entries, now: date(3, 20, 15), calendar: sunday).last12Weeks.last?.usage.total == 111)
    }

    @Test func monthsRunOverTheNewYearAndDropAnythingOlder() {
        let s = Summary.build(from: [entry(date(2, 28, 12, year: 2025), 1), entry(date(3, 1, 0, year: 2025), 10),
                                     entry(date(12, 31, 23, 59, year: 2025), 100), entry(date(2, 1, 0), 1000)],
                              now: date(2, 28, 15), calendar: calendar)
        #expect(s.last12Months.map(\.usage.total) == [10, 0, 0, 0, 0, 0, 0, 0, 0, 100, 0, 1000])
        #expect(s.last12Months.first?.start == date(3, 1, 0, year: 2025))
    }

    /// Every period must have its own start, or bars would merge: checked on days that tend to
    /// break date arithmetic (month ends, clock changes, the new year).
    @Test(arguments: [(1, 1), (1, 31), (3, 8), (3, 31), (5, 31), (11, 1), (12, 31)])
    func historyPeriodsAreDistinctAndEndNow(month: Int, day: Int) {
        let now = date(month, day, 23, 30)
        let s = Summary.build(from: [entry(now, 7)], now: now, calendar: calendar)
        for periods in [s.last12Weeks, s.last12Months] {
            #expect(Set(periods.map(\.start)).count == 12)
            #expect(periods.map(\.start) == periods.map(\.start).sorted())
            #expect(periods.map(\.usage.total) == Array(repeating: 0, count: 11) + [7])
        }
    }

    @Test func topListsRankByOutputAndLeaveOutZeros() {
        let now = date(3, 20, 15)
        func entry(_ name: String, _ usage: Usage) -> Entry {
            Entry(key: name, date: now, model: name, project: name, usage: usage)
        }
        let s = Summary.build(from: [entry("mostly cache", Usage(output: 5, cacheRead: 1_000_000)), entry("writer", Usage(output: 50)),
                                     entry("a tie", Usage(output: 5)), entry("silent", Usage(input: 9))], now: now, calendar: calendar)
        for list in [s.modelsToday, s.projectsWeek] {
            #expect(list.map(\.name) == ["writer", "a tie", "mostly cache"])
            #expect(list.map(\.tokens) == [50, 5, 5])
        }
    }

    @Test func sessionsAreRankedAndNamed() {
        let now = date(3, 20, 15)
        func entry(_ session: String, _ tokens: Int, _ when: Date) -> Entry {
            Entry(key: UUID().uuidString, date: when, model: "m", project: "p", usage: Usage(output: tokens), session: session)
        }
        let entries = [entry("a", 5, now), entry("a", 6, now), entry("b", 7, now), entry("c", 9, date(3, 19, 10)), entry("old", 99, date(3, 1, 0))]
        let s = Summary.build(from: entries, titles: ["a": "Same", "b": "Same", "old": "Old"], folders: ["a": "/a"], now: now, calendar: calendar)
        #expect(s.sessionsWeek.map(\.id) == ["a", "c", "b"])
        #expect(s.sessionsWeek.map(\.tokens) == [11, 9, 7])
        #expect(s.sessionsWeek[0].name == "Same" && s.sessionsWeek[2].name == "Same", "two sessions can share a name")
        #expect(s.sessionsWeek[1].name.hasPrefix("Untitled, "))
        #expect(s.sessionsWeek.map(\.folder) == ["/a", nil, nil])
    }

    // MARK: Comparing with before

    @Test func comparesWithTheSameStretchBefore() {
        let s = Summary.build(from: [
            entry(date(1, 31, 12), 1),
            entry(date(2, 1, 0), 10), entry(date(2, 20, 14, 59), 20), entry(date(2, 20, 15), 1000), // last month, until 20 February 15:00
            entry(date(3, 6, 23, 59), 2000), entry(date(3, 7, 0), 100), entry(date(3, 13, 14, 59), 200), entry(date(3, 13, 15), 4000), // the 7 days before
            entry(date(3, 19, 0), 5), entry(date(3, 19, 14, 59), 6), entry(date(3, 19, 15), 8000), // yesterday
            entry(date(3, 20, 9), 7),
        ], now: date(3, 20, 15), calendar: calendar)
        #expect(s.previousDay?.output == 11)
        #expect(s.previousWeek?.output == 300)
        #expect(s.previousMonth?.output == 30)
    }

    @Test func doesNotCompareWithTimesTheLogsDoNotReach() {
        let s = Summary.build(from: [entry(date(3, 7, 0), 1), entry(date(3, 20, 9), 7)], now: date(3, 20, 15), calendar: calendar)
        #expect(s.previousDay == Usage(), "nothing yesterday is known, not unknown")
        #expect(s.previousWeek?.output == 1)
        #expect(s.previousMonth == nil)
        let empty = Summary.build(from: [], now: date(3, 20, 15), calendar: calendar)
        #expect(empty.previousDay == nil && empty.previousWeek == nil && empty.previousMonth == nil)
    }

    @Test func comparesALongMonthWithAShortOne() {
        let s = Summary.build(from: [entry(date(2, 1, 0), 1), entry(date(2, 28, 11), 2), entry(date(2, 28, 13), 4)],
                              now: date(3, 31, 12), calendar: calendar)
        #expect(s.previousMonth?.output == 3)
    }

    @Test func wordsChanges() {
        func change(_ now: Int, _ before: Int?) -> String? { Format.change(Usage(output: now), from: before.map { Usage(output: $0) }) }
        #expect(change(140, 100) == "↑ 40%")
        #expect(change(88, 100) == "↓ 12%")
        #expect(change(0, 100) == "↓ 100%")
        #expect(change(1004, 1000) == "= same")
        #expect(change(999, 100) == "↑ 899%")
        #expect(change(1200, 100) == "↑ 12×")
        #expect(change(5, 0) == nil)
        #expect(change(5, nil) == nil)
    }

    @Test func ranksThisMonthsCosts() {
        let now = date(3, 20, 15)
        func entry(_ model: String, _ project: String, _ when: Date, _ millions: Int) -> Entry {
            Entry(key: UUID().uuidString, date: when, model: model, project: project, usage: Usage(output: millions * 1_000_000))
        }
        let s = Summary.build(from: [entry("claude-opus-5-6", "a", now, 1), entry("claude-haiku-4-5-20251001", "b", now, 5), entry("mystery", "b", now, 1),
                                     entry("claude-opus-5-6", "c", date(2, 27, 9), 9)], now: now, calendar: calendar)
        #expect(s.costByModel == [Spend(name: "claude-haiku-4-5-20251001", cost: 25), Spend(name: "claude-opus-5-6", cost: 20)])
        #expect(s.costByProject == [Spend(name: "b", cost: 25), Spend(name: "a", cost: 20)])
    }

    @Test func costsAddUpAndNameWhatTheyLeaveOut() {
        let now = date(3, 20, 15)
        func entry(_ model: String, _ when: Date) -> Entry {
            Entry(key: UUID().uuidString, date: when, model: model, project: "p", usage: Usage(output: 1_000_000))
        }
        let s = Summary.build(from: [entry("claude-opus-5-6", now), entry("claude-haiku-5-5", now), entry("mystery", date(3, 18, 9)),
                                     entry("claude-opus-5-6", date(3, 2, 9))], now: now, calendar: calendar)
        #expect(abs(s.today.cost - 20.5) < 1e-9)
        #expect(s.today.unpriced.isEmpty)
        #expect(abs(s.week.cost - 20.5) < 1e-9)
        #expect(s.week.unpriced == ["mystery"])
        #expect(abs(s.month.cost - 40.5) < 1e-9)
    }

    @Test func listsEveryDayAndMonthWithUsage() {
        let s = Summary.build(from: [entry(date(1, 5, 9, year: 2024), 1), entry(date(3, 19, 23, 59), 2), entry(date(3, 20, 0), 4)],
                              now: date(3, 20, 15), calendar: calendar)
        #expect(s.allDays.map(\.start) == [date(1, 5, 0, year: 2024), date(3, 19, 0), date(3, 20, 0)])
        #expect(s.allDays.map(\.usage.total) == [1, 2, 4])
        #expect(s.allMonths.map(\.start) == [date(1, 1, 0, year: 2024), date(3, 1, 0)])
        #expect(s.allMonths.map(\.usage.total) == [1, 6])
        #expect(UsageExport.csv(s.allDays, by: .day, calendar: calendar).contains("\r\n2026-03-19,2,0,0,0,2,\r\n"))
        #expect(UsageExport.csv(s.allMonths, by: .month, calendar: calendar).contains("\r\n2024-01,1,0,0,0,1,\r\n"))
    }

    @Test func topListsAreSortedAndLimited() {
        let now = date(3, 20, 15)
        let entries = (1...6).map { entry(now, $0, model: "model-\($0)", project: "project-\($0)") }
            + [entry(date(3, 19, 12), 100, model: "yesterday", project: "project-1")]
        let s = Summary.build(from: entries, now: now, calendar: calendar)
        #expect(s.modelsToday.map(\.name) == ["model-6", "model-5", "model-4", "model-3"])
        #expect(s.projectsWeek.map(\.name) == ["project-1", "project-6", "project-5", "project-4", "project-3"])
        #expect(s.projectsWeek.first?.tokens == 101)
    }
}
