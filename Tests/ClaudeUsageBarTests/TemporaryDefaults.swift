import Foundation

/// Settings for one test, kept in the temporary folder. A plain suite name would leave a file in
/// ~/Library/Preferences for every test run, and `.standard` would share settings between tests.
final class TemporaryDefaults {
    private let path = FileManager.default.temporaryDirectory.appendingPathComponent("ClaudeUsageBarTests-\(UUID().uuidString)").path
    private(set) lazy var defaults = UserDefaults(suiteName: path)!

    deinit { try? FileManager.default.removeItem(atPath: path + ".plist") }
}
