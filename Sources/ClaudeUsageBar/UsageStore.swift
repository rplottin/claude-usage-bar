import Foundation

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var summary = Summary()
    @Published private(set) var isRefreshing = false
    @Published private(set) var plan: PlanUsage?
    @Published private(set) var planError: String?

    private let scanner = LogScanner()
    private let queue = DispatchQueue(label: "ClaudeUsageBar.scan", qos: .utility)
    private var timers: [Timer] = []

    init() {
        refreshAll()
        timers.append(Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshTokens() }
        })
        // The plan endpoint is undocumented; keep polling gentle.
        timers.append(Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPlan() }
        })
    }

    func refreshAll() {
        refreshTokens()
        refreshPlan()
    }

    func refreshTokens() {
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

    func refreshPlan() {
        Task {
            do {
                plan = try await Task.detached { try await PlanUsageClient.fetch() }.value
                planError = nil
            } catch {
                // Keep showing the last good numbers alongside the error.
                planError = error.localizedDescription
            }
        }
    }
}
