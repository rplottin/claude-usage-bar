import AppKit

/// The Claude Code command-line tool, which owns the login this app reads. The app never
/// refreshes that login's token itself: that would rotate it behind Claude Code's back.
enum ClaudeCLI {
    enum Failure: LocalizedError {
        case notInstalled, couldNotOpenTerminal

        var errorDescription: String? {
            switch self {
            case .notInstalled: return "Couldn't find the claude command. Install Claude Code to log in."
            case .couldNotOpenTerminal: return "Couldn't open Terminal to log in."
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
        let script = FileManager.default.temporaryDirectory
            .appendingPathComponent("Log in to Claude Code.command")
        let quoted = "'" + claude.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        try """
        #!/bin/zsh
        \(quoted) auth login
        echo
        echo "You can close this window."
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return script
    }
}
