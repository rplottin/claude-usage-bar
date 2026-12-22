import AppKit

/// The Claude Code command-line tool, which owns the login this app reads. The app never
/// refreshes that login's token itself: that would rotate it behind Claude Code's back.
enum ClaudeCLI {
    enum Failure: LocalizedError {
        case notInstalled, couldNotOpenTerminal, folderMissing(String), unknownSession

        var errorDescription: String? {
            switch self {
            case .notInstalled: return "Couldn't find the claude command. Install Claude Code first."
            case .couldNotOpenTerminal: return "Couldn't open Terminal."
            case .folderMissing(let folder): return "The session's folder is gone: \(folder)"
            case .unknownSession: return "This session can't be continued."
            }
        }
    }

    /// Apps opened from Finder don't get the shell's PATH, so look where the installers put it.
    static func find() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    /// Asks Claude Code for its login status, which makes it renew an expired access token
    /// (about a second, and no model request). Gives up after 30 seconds.
    static func renewLogin() async throws {
        guard let claude = find() else { throw Failure.notInstalled }
        let process = Process()
        process.executableURL = claude
        process.arguments = ["auth", "status", "--json"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let watchdog = Task {
            try await Task.sleep(nanoseconds: 30_000_000_000)
            if process.isRunning { process.terminate() }
        }
        defer { watchdog.cancel() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch { done.resume(throwing: error) }
        }
    }

    /// Opens Claude Code's own sign-in in Terminal. It opens the browser, then saves the new
    /// login in the Keychain item this app reads.
    static func openLogin() throws {
        guard NSWorkspace.shared.open(try loginScript()) else { throw Failure.couldNotOpenTerminal }
    }

    static func loginScript() throws -> URL {
        guard let claude = find() else { throw Failure.notInstalled }
        return try script(named: "Log in to Claude Code", """
        \(quoted(claude.path)) auth login
        echo
        echo "You can close this window."
        """)
    }

    /// Continues a session in Terminal, as a copy with its whole history. Two programs writing to
    /// one session can lose messages, and it may still be open in another window or the Claude app.
    static func continueSession(_ id: String, in folder: String) throws {
        guard NSWorkspace.shared.open(try sessionScript(id, in: folder)) else { throw Failure.couldNotOpenTerminal }
    }

    static func sessionScript(_ id: String, in folder: String, claude: URL? = find()) throws -> URL {
        guard UUID(uuidString: id) != nil else { throw Failure.unknownSession }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else {
            throw Failure.folderMissing(folder)
        }
        guard let claude else { throw Failure.notInstalled }
        return try script(named: "Continue Claude session", """
        cd \(quoted(folder)) || exit 1
        exec \(quoted(claude.path)) --resume \(id) --fork-session
        """)
    }

    private static func script(named name: String, _ commands: String) throws -> URL {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).command")
        try "#!/bin/zsh\n\(commands)\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return script
    }

    /// For the shell, whatever the text contains.
    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
