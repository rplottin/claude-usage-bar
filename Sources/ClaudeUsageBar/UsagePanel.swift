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
        .onAppear { store.panelOpened() }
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

            VStack(alignment: .leading, spacing: 2) {
                Text("Claude Code output on this Mac").font(.subheadline.weight(.semibold))
                Text("Tokens Claude wrote. Totals add input and cache.").font(.caption).foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                StatTile(title: "Today", usage: s.today)
                StatTile(title: "Last 7 days", usage: s.week)
                StatTile(title: "This month", usage: s.month)
            }

            Section("Today by token type", key: "types", openAtFirst: false) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    row("Input", s.today.input)
                    row("Output", s.today.output)
                    row("Cache write", s.today.cacheWrite)
                    row("Cache read", s.today.cacheRead)
                }
            }

            Section("Last 7 days", key: "days") {
                Chart(s.last7) { p in
                    BarMark(x: .value("Day", p.start, unit: .day),
                            y: .value("Output tokens", p.usage.output))
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                    }
                }
                .chartYAxis { tokenAxis() }
                .frame(height: 110)
            }

            Section("History", key: "history", openAtFirst: false) {
                HistoryView(summary: s, limits: store.limitHistory)
            }

            if !s.modelsToday.isEmpty {
                RankList(title: "Models today", key: "models", items: s.modelsToday.map {
                    Ranked(id: $0.id, name: Format.model($0.name), tokens: $0.tokens)
                })
            }
            if !s.projectsWeek.isEmpty {
                RankList(title: "Projects, last 7 days", key: "projects", items: s.projectsWeek)
            }
            if !s.sessionsWeek.isEmpty {
                RankList(title: "Sessions, last 7 days", key: "sessions", openAtFirst: false, items: s.sessionsWeek)
            }
            if s.month.total > 0 {
                Section("Estimated API cost", key: "cost", openAtFirst: false) { CostView(summary: s) }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Toggle("Alert me at \(store.alertSettings.levelsText) of a limit",
                       isOn: Binding(get: { store.alertsOn }, set: { store.setAlerts($0) }))
                    .toggleStyle(.checkbox)
                Spacer()
                AlertMenu(settings: $store.alertSettings)
            }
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
    let usage: Usage

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(Format.tokens(usage.output)).font(.title3.weight(.semibold)).monospacedDigit()
            Text("\(Format.tokens(usage.total)) total").font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// A titled part of the panel that opens and closes when its title is clicked, and stays that way.
private struct Section<Content: View>: View {
    private let title: String
    private let content: Content
    @AppStorage private var isOpen: Bool

    init(_ title: String, key: String, openAtFirst: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
        _isOpen = AppStorage(wrappedValue: openAtFirst, "section.\(key)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 4) {
                    Text(title).font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen { content }
        }
    }
}

private func tokenAxis() -> some AxisContent {
    AxisMarks { v in
        AxisGridLine()
        AxisValueLabel { if let n = v.as(Int.self) { Text(Format.tokens(n)) } }
    }
}

private struct HistoryView: View {
    let summary: Summary
    let limits: LimitHistory
    @AppStorage("historyByMonth") private var byMonth = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Show", selection: $byMonth) {
                    Text("12 weeks").tag(false)
                    Text("12 months").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Spacer()
                Menu("Export") {
                    Button("By day…") { UsageExport.save(summary, by: .day) }
                    Button("By month…") { UsageExport.save(summary, by: .month) }
                }
                .fixedSize()
                .disabled(summary.allDays.isEmpty)
            }

            Chart(byMonth ? summary.last12Months : summary.last12Weeks) { p in
                BarMark(x: .value(byMonth ? "Month" : "Week", p.start, unit: byMonth ? .month : .weekOfYear),
                        y: .value("Output tokens", p.usage.output))
            }
            .chartXAxis {
                if byMonth {
                    AxisMarks(values: .stride(by: .month)) { _ in
                        AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
                    }
                } else {
                    AxisMarks(values: .stride(by: .month)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.abbreviated))
                    }
                }
            }
            .chartYAxis { tokenAxis() }
            .frame(height: 100)

            if let latest = limits.weeks.last {
                Text("Weekly plan limit, highest reached").font(.caption).foregroundStyle(.secondary)
                Chart(limits.weeks.suffix(12)) { week in
                    BarMark(x: .value("Week ending", week.resetsAt), y: .value("Percent", min(week.peak, 100)), width: 14)
                        .foregroundStyle(PlanSection.color(for: week.peak))
                }
                .chartXScale(domain: latest.resetsAt.addingTimeInterval(-11.5 * 7 * 86400)...latest.resetsAt.addingTimeInterval(3.5 * 86400))
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.abbreviated))
                    }
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 100]) { v in
                        AxisGridLine()
                        AxisValueLabel { if let n = v.as(Int.self) { Text("\(n)%") } }
                    }
                }
                .frame(height: 70)
            }
        }
    }
}

private struct AlertMenu: View {
    @Binding var settings: AlertSettings

    var body: some View {
        Menu {
            Picker("First alert", selection: $settings.first) {
                ForEach(AlertSettings.choices, id: \.self) { Text("\($0)%").tag($0) }
            }
            Picker("Second alert", selection: $settings.second) {
                Text("None").tag(Int?.none)
                ForEach(AlertSettings.choices, id: \.self) { Text("\($0)%").tag(Int?.some($0)) }
            }
            Divider()
            Toggle("Session limit", isOn: $settings.session)
            Toggle("Weekly limit", isOn: $settings.weekly)
            Toggle("Extra usage", isOn: $settings.extraUsage)
            Divider()
            Toggle("When on course to run out", isOn: $settings.forecast)
        } label: {
            Image(systemName: "gearshape")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Alert settings")
    }
}

private struct CostView: View {
    let summary: Summary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                row("Today", summary.today)
                row("Last 7 days", summary.week)
                row("This month", summary.month)
            }
            Text("What Claude Code's tokens on this Mac would cost through the API, at December 2026 prices. You pay for a plan, so this isn't a bill.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let unpriced = summary.month.unpriced.union(summary.week.unpriced)
            if !unpriced.isEmpty {
                Text("Leaves out \(unpriced.map(Format.model).sorted().joined(separator: ", ")): price not known.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row(_ label: String, _ usage: Usage) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(usage.cost, format: .currency(code: "USD")).monospacedDigit().gridColumnAlignment(.trailing)
        }
    }
}

private struct RankList: View {
    let title: String
    let key: String
    var openAtFirst = true
    let items: [Ranked]

    var body: some View {
        Section(title, key: key, openAtFirst: openAtFirst) {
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
    let forecast: Forecast?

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
                HStack(spacing: 0) {
                    Text("Resets \(Format.reset(reset))").foregroundStyle(.secondary)
                    if let forecast {
                        Text(" · \(Format.forecast(forecast))").foregroundStyle(forecastColor(forecast))
                    }
                }
                .font(.caption)
                .lineLimit(1)
            }
        }
        .foregroundStyle(isCurrent ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
    }
}

private func forecastColor(_ forecast: Forecast) -> Color {
    if case .full = forecast { return .orange }
    return .secondary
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
                ForEach(plan.limits) {
                    LimitRow(limit: $0, isCurrent: isCurrent, forecast: isCurrent ? $0.forecast(readAt: plan.fetched) : nil)
                }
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
