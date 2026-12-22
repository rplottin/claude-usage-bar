import Charts
import ServiceManagement
import SwiftUI

struct UsagePanel: View {
    @EnvironmentObject private var store: UsageStore
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    private let maxHeight: CGFloat?

    /// `maxHeight` defaults to what fits on the smallest connected screen.
    init(maxHeight: CGFloat? = nil) { self.maxHeight = maxHeight }

    var body: some View {
        let padding: CGFloat = 14
        let height = maxHeight ?? NSScreen.screens.map { $0.visibleFrame.height - 20 }.min() ?? .infinity
        PanelLayout(maxHeight: height - 2 * padding) {
            // Scrolls only when it doesn't fit, so the buttons below never end up off-screen.
            ViewThatFits(in: .vertical) {
                usage
                ScrollView { usage }
            }
            VStack(alignment: .leading, spacing: 14) {
                Divider()
                controls
            }
        }
        .padding(padding)
        .frame(width: 340)
    }

    private var usage: some View {
        let s = store.summary
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Claude usage").font(.headline)
                Spacer()
                if store.isRefreshing { ProgressView().controlSize(.small) }
            }

            PlanSection()

            Divider()

            Text("Claude Code tokens on this Mac").font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                StatTile(title: "Today", value: s.today.total)
                StatTile(title: "Last 7 days", value: s.week.total)
                StatTile(title: "This month", value: s.month.total)
            }

            Section(title: "Today by token type") {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    row("Input", s.today.input)
                    row("Output", s.today.output)
                    row("Cache write", s.today.cacheWrite)
                    row("Cache read", s.today.cacheRead)
                }
            }

            Section(title: "Last 7 days") {
                Chart(s.last7) { p in
                    BarMark(x: .value("Day", p.day, unit: .day),
                            y: .value("Tokens", p.usage.total))
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                    }
                }
                .chartYAxis {
                    AxisMarks { v in
                        AxisGridLine()
                        AxisValueLabel { if let n = v.as(Int.self) { Text(Format.tokens(n)) } }
                    }
                }
                .frame(height: 110)
            }

            if !s.modelsToday.isEmpty {
                RankList(title: "Models today", items: s.modelsToday.map {
                    Ranked(name: Format.model($0.name), tokens: $0.tokens)
                })
            }
            if !s.projectsWeek.isEmpty {
                RankList(title: "Projects, last 7 days", items: s.projectsWeek)
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Alert me at 75% and 90% of a limit",
                   isOn: Binding(get: { store.alertsOn }, set: { store.setAlerts($0) }))
                .toggleStyle(.checkbox)
            if store.alertsBlocked {
                HStack {
                    Text("macOS is blocking this app's notifications.").font(.caption).foregroundStyle(.orange)
                    Spacer()
                    Button("Open Settings…") { Self.openNotificationSettings() }.controlSize(.small)
                }
            }

            HStack {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .toggleStyle(.checkbox)
                    .onChange(of: launchAtLogin) { setLaunchAtLogin($0) }
                Spacer()
                Button("Refresh") { store.refreshAll() }
                Button("Quit") { NSApp.terminate(nil) }
            }

            if let updated = store.summary.updated {
                Text("Updated \(updated.formatted(date: .omitted, time: .shortened)) ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ label: String, _ value: Int) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(Format.tokens(value)).monospacedDigit().gridColumnAlignment(.trailing)
        }
    }

    private static func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!)
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

/// Puts the first view above the second, shrinking the first only as needed to stay within
/// `maxHeight`. It ignores the height it is offered: a menu bar window offers as little as its
/// content will accept, which would collapse anything that can scroll.
private struct PanelLayout: Layout {
    let maxHeight: CGFloat
    private let spacing: CGFloat = 14

    private func heights(_ subviews: Subviews, width: CGFloat?) -> (top: CGFloat, bottom: CGFloat) {
        let ideal = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)).height }
        return (max(0, min(ideal[0], maxHeight - spacing - ideal[1])), ideal[1])
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let h = heights(subviews, width: proposal.width)
        return CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: h.top + spacing + h.bottom)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let h = heights(subviews, width: bounds.width)
        subviews[0].place(at: bounds.origin, proposal: .init(width: bounds.width, height: h.top))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + h.top + spacing),
                          proposal: .init(width: bounds.width, height: h.bottom))
    }
}

private struct StatTile: View {
    let title: String
    let value: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(Format.tokens(value)).font(.title3.weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct Section<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.medium))
            content
        }
    }
}

private struct RankList: View {
    let title: String
    let items: [Ranked]

    var body: some View {
        Section(title: title) {
            let top = max(items.first?.tokens ?? 1, 1)
            VStack(spacing: 4) {
                ForEach(items) { item in
                    HStack {
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Format.tokens(item.tokens)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .background(alignment: .leading) {
                        GeometryReader { g in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.accentColor.opacity(0.15))
                                .frame(width: g.size.width * CGFloat(item.tokens) / CGFloat(top))
                        }
                    }
                }
            }
        }
    }
}

private struct LimitRow: View {
    let limit: PlanUsage.Limit
    let isCurrent: Bool

    var body: some View {
        let hasReset = limit.hasReset()
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(limit.title)
                Spacer()
                Text(hasReset ? "has reset" : "\(Int(limit.percent.rounded()))%")
                    .monospacedDigit()
                    .fontWeight(.semibold)
            }
            .font(.callout)
            ProgressView(value: hasReset ? 0 : min(limit.percent, 100), total: 100)
                .tint(isCurrent ? PlanSection.color(for: limit.percent) : Color.secondary)
            if let reset = limit.resetsAt, !hasReset {
                Text("Resets \(Format.reset(reset))").font(.caption).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(isCurrent ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
    }
}

private struct ExtraUsageRow: View {
    let extra: PlanUsage.ExtraUsage
    let isCurrent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Extra usage this month")
                Spacer()
                Text(extra.summary()).monospacedDigit().fontWeight(.semibold)
            }
            .font(.callout)
            if let percent = extra.percent {
                ProgressView(value: min(percent, 100), total: 100)
                    .tint(isCurrent ? PlanSection.color(for: percent) : Color.secondary)
            }
        }
        .foregroundStyle(isCurrent ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
    }
}

private struct PlanSection: View {
    @EnvironmentObject private var store: UsageStore

    var body: some View {
        let isCurrent = store.currentPlan != nil
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Plan limits, all Claude apps").font(.subheadline.weight(.semibold))
                Spacer()
                if let plan = store.plan, !isCurrent {
                    Text("as of \(Self.time(plan.fetched))").font(.caption).foregroundStyle(.secondary)
                }
            }

            if let plan = store.plan {
                ForEach(plan.limits) { LimitRow(limit: $0, isCurrent: isCurrent) }
                if let extra = plan.extraUsage { ExtraUsageRow(extra: extra, isCurrent: isCurrent) }

                let shares = plan.weeklyByApp.filter { $0.percentOfLimit > 0 }
                if !shares.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("This week by app (share of weekly limit)").font(.caption).foregroundStyle(.secondary)
                        ForEach(shares) { share in
                            HStack {
                                Text(share.name)
                                Spacer()
                                Text("\(Int(share.percentOfLimit.rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                            }
                            .font(.callout)
                        }
                    }
                    .foregroundStyle(isCurrent ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                }
            } else if store.planError == nil, store.login == .fine {
                Text("Loading…").font(.callout).foregroundStyle(.secondary)
            }

            switch store.login {
            case .renewing:
                Self.progress("Renewing your Claude Code login…")
            case .signingIn:
                Self.progress("Finish signing in from the Terminal window. This panel updates by itself.")
                // The app can't tell when that window is closed early, so always leave a way back in.
                Button("Open sign-in again") { store.logIn() }
            case .fine, .needed:
                if let error = store.planError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if store.login == .needed {
                    Button("Log in to Claude Code…") { store.logIn() }
                }
            }
        }
    }

    private static func progress(_ text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }

    /// "09:42" today, "Mon 17:30" otherwise.
    static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    static func color(for percent: Double) -> Color {
        switch percent {
        case 90...: return .red
        case 75...: return .orange
        default: return .accentColor
        }
    }
}
