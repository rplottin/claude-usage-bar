import Foundation

/// Reads Claude Code session logs (~/.claude/projects/**/*.jsonl).
/// Files are re-parsed only when their size or modification date changes.
/// Not thread-safe: call from a single serial queue.
final class LogScanner: @unchecked Sendable {
    private struct FileState {
        let mtime: Date
        let size: Int
        let created: Date
        let entries: [Entry]
        let titles: [String: Title]
        /// The session logged in this file, unless it's a subagent's, and the folder it started in.
        let start: (session: String, folder: String)?
    }
    private struct Title {
        var custom: String?
        var automatic: String?
    }

    private var cache: [String: FileState] = [:]
    private let root: URL
    private let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private let iso = ISO8601DateFormatter()
    private let needle = Data("\"usage\"".utf8)
    private let folderNeedle = Data("\"cwd\":".utf8)
    private let titleNeedle = Data("Title\"".utf8)
    /// Session names by session ID, as of the last scan: the user's own if they gave one, otherwise
    /// the one Claude Code made up.
    private(set) var titles: [String: String] = [:]
    /// The folder each session was started in, as of the last scan.
    private(set) var folders: [String: String] = [:]

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")) {
        self.root = root
    }

    func scan() -> [Entry] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .creationDateKey]
        var next: [String: FileState] = [:]

        if let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) {
            for case let url as URL in walker where url.pathExtension == "jsonl" {
                let values = try? url.resourceValues(forKeys: Set(keys))
                let mtime = values?.contentModificationDate ?? .distantPast
                let size = values?.fileSize ?? 0
                if let cached = cache[url.path], cached.mtime == mtime, cached.size == size {
                    next[url.path] = cached
                } else {
                    let (entries, titles, start) = parse(url)
                    next[url.path] = FileState(mtime: mtime, size: size, created: values?.creationDate ?? .distantFuture,
                                                       entries: entries, titles: titles, start: start)
                }
            }
        }
        cache = next
        // Oldest first, so the messages in a copied session still count for the original.
        let files = cache.sorted { ($0.value.created, $0.key) < ($1.value.created, $1.key) }.map(\.value)

        folders = Dictionary(files.compactMap(\.start).map { ($0.session, $0.folder) }) { first, _ in first }
        titles = [:]
        for (session, title) in files.flatMap(\.titles) { titles[session] = title.custom ?? title.automatic }

        // The same message can appear in several files (e.g. resumed sessions).
        var merged: [String: Entry] = [:]
        for state in files {
            for e in state.entries {
                if var existing = merged[e.key] {
                    existing.usage = existing.usage.merged(with: e.usage)
                    merged[e.key] = existing
                } else {
                    merged[e.key] = e
                }
            }
        }
        return Array(merged.values)
    }

    private func parse(_ url: URL) -> ([Entry], [String: Title], (session: String, folder: String)?) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return ([], [:], nil) }
        var byKey: [String: Entry] = [:]
        var titles: [String: Title] = [:]
        var start: (session: String, folder: String)?
        let isSubagent = url.deletingLastPathComponent().lastPathComponent == "subagents"

        for line in data.split(separator: 0x0A) {
            // The session may move to other folders later; it can only be continued from its first.
            if start == nil, !isSubagent, line.range(of: folderNeedle) != nil,
               let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
               let session = obj["sessionId"] as? String, let folder = obj["cwd"] as? String {
                start = (session, folder)
            }
            // Title lines are short; not looking for them in long lines keeps scans fast.
            if line.count < 2000, line.range(of: titleNeedle) != nil,
               let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
               let session = obj["sessionId"] as? String {
                if obj["type"] as? String == "custom-title" { titles[session, default: Title()].custom = obj["customTitle"] as? String }
                if obj["type"] as? String == "ai-title" { titles[session, default: Title()].automatic = obj["aiTitle"] as? String }
            }
            guard line.range(of: needle) != nil,
                  let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  obj["type"] as? String == "assistant",
                  let msg = obj["message"] as? [String: Any],
                  let u = msg["usage"] as? [String: Any],
                  let ts = obj["timestamp"] as? String,
                  let date = isoFrac.date(from: ts) ?? iso.date(from: ts)
            else { continue }

            let model = msg["model"] as? String ?? "unknown"
            if model == "<synthetic>" { continue }

            let usage = Usage(input: u["input_tokens"] as? Int ?? 0,
                              output: u["output_tokens"] as? Int ?? 0,
                              cacheWrite: u["cache_creation_input_tokens"] as? Int ?? 0,
                              cacheRead: u["cache_read_input_tokens"] as? Int ?? 0,
                              cacheWrite1h: (u["cache_creation"] as? [String: Any])?["ephemeral_1h_input_tokens"] as? Int ?? 0)

            // One API response is logged once per content block; key on message + request id.
            let key: String
            if let id = msg["id"] as? String {
                key = id + ":" + (obj["requestId"] as? String ?? "")
            } else {
                key = obj["uuid"] as? String ?? UUID().uuidString
            }

            let project = (obj["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
                ?? url.deletingLastPathComponent().lastPathComponent

            if var existing = byKey[key] {
                existing.usage = existing.usage.merged(with: usage)
                byKey[key] = existing
            } else {
                byKey[key] = Entry(key: key, date: date, model: model, project: project, usage: usage,
                                   session: obj["sessionId"] as? String ?? url.deletingPathExtension().lastPathComponent,
                                   fast: u["speed"] as? String == "fast", usOnly: u["inference_geo"] as? String == "us")
            }
        }
        return (Array(byKey.values), titles, start)
    }
}
