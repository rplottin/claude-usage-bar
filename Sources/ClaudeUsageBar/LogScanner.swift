import Foundation

/// Reads Claude Code session logs (~/.claude/projects/**/*.jsonl).
/// Files are re-parsed only when their size or modification date changes.
/// Not thread-safe: call from a single serial queue.
final class LogScanner: @unchecked Sendable {
    private struct FileState {
        let mtime: Date
        let size: Int
        let entries: [Entry]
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

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")) {
        self.root = root
    }

    func scan() -> [Entry] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        var next: [String: FileState] = [:]

        if let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) {
            for case let url as URL in walker where url.pathExtension == "jsonl" {
                let values = try? url.resourceValues(forKeys: Set(keys))
                let mtime = values?.contentModificationDate ?? .distantPast
                let size = values?.fileSize ?? 0
                if let cached = cache[url.path], cached.mtime == mtime, cached.size == size {
                    next[url.path] = cached
                } else {
                    next[url.path] = FileState(mtime: mtime, size: size, entries: parse(url))
                }
            }
        }
        cache = next

        // The same message can appear in several files (e.g. resumed sessions).
        var merged: [String: Entry] = [:]
        for state in cache.values {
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

    private func parse(_ url: URL) -> [Entry] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        var byKey: [String: Entry] = [:]

        for line in data.split(separator: 0x0A) {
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
                              cacheRead: u["cache_read_input_tokens"] as? Int ?? 0)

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
                byKey[key] = Entry(key: key, date: date, model: model, project: project, usage: usage)
            }
        }
        return Array(byKey.values)
    }
}
