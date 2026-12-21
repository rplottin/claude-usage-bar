import Foundation

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var summary = Summary()
    @Published private(set) var isRefreshing = false

    private let scanner = LogScanner()
    private let queue = DispatchQueue(label: "ClaudeUsageBar.scan", qos: .utility)
    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        let scanner = scanner
        queue.async {
            let summary = Summary.build(from: scanner.scan())
            DispatchQueue.main.async {
                self.summary = summary
                self.isRefreshing = false
            }
        }
    }
}
