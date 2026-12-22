import Foundation
import Testing
@testable import ClaudeUsageBar

/// Serialized because the script always has the same name.
@Suite(.serialized)
final class ContinueSessionTests {
    private let id = "0b5a7c1e-1234-4abc-9def-0123456789ab"
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("usage-bar-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: root) }

    /// Runs the real script with a stand-in for claude that reports where and how it was started.
    @Test func startsInTheSessionsFolderWhateverItsName() throws {
        let folder = root.appendingPathComponent(#"it's "$(touch oops)" `touch oops`; $HOME & é"#)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let claude = root.appendingPathComponent("my claude's")
        try "#!/bin/zsh\nprint -r -- \"$PWD\"\nprint -rl -- \"$@\"\n".write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: claude.path)

        let process = Process(), out = Pipe()
        process.executableURL = try ClaudeCLI.sessionScript(id, in: folder.path, claude: claude)
        process.standardOutput = out
        try process.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()

        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.first.map { URL(fileURLWithPath: $0).lastPathComponent } == folder.lastPathComponent)
        #expect(Array(lines.dropFirst()) == ["--resume", id, "--fork-session"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty, "nothing in the name was run")
    }

    @Test(arguments: ["", "abc", "0b5a7c1e-1234-4abc-9def-0123456789ab; rm -rf x", "--help"])
    func refusesAnythingThatIsNotASessionID(id: String) {
        #expect(throws: ClaudeCLI.Failure.self) { try ClaudeCLI.sessionScript(id, in: "/tmp", claude: URL(fileURLWithPath: "/bin/echo")) }
    }

    @Test func explainsAMissingFolder() {
        let gone = root.appendingPathComponent("gone").path
        #expect { try ClaudeCLI.sessionScript(id, in: gone, claude: URL(fileURLWithPath: "/bin/echo")) } throws: {
            $0.localizedDescription == "The session's folder is gone: \(gone)"
        }
    }

    @MainActor
    @Test func errorsAreShownAndCleared() {
        var opened: [String] = []
        var error: Error? = ClaudeCLI.Failure.couldNotOpenTerminal
        let temporary = TemporaryDefaults()
        let store = UsageStore(services: .init(continueSession: { id, folder in
            if let error { throw error }
            opened.append("\(id) in \(folder)")
        }), scanner: LogScanner(root: root), defaults: temporary.defaults, autoRefresh: false)
        store.continueSession(Ranked(id: "a", name: "", tokens: 1, folder: "/a"))
        #expect(store.sessionError == "Couldn't open Terminal.")
        error = nil
        store.continueSession(Ranked(id: "a", name: "", tokens: 1, folder: nil))
        #expect(store.sessionError == "This session can't be continued.")
        store.continueSession(Ranked(id: "a", name: "", tokens: 1, folder: "/a"))
        #expect(store.sessionError == nil)
        #expect(opened == ["a in /a"])
    }
}
