import Charts
import ServiceManagement
import SwiftUI

struct UsagePanel: View {
    @EnvironmentObject private var store: UsageStore
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        let s = store.summary
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Claude Code usage").font(.headline)
                Spacer()
                if store.isRefreshing { ProgressView().controlSize(.small) }
            }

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

            Divider()

            HStack {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .toggleStyle(.checkbox)
                    .onChange(of: launchAtLogin) { setLaunchAtLogin($0) }
                Spacer()
                Button("Refresh") { store.refresh() }
                Button("Quit") { NSApp.terminate(nil) }
            }

            if let updated = s.updated {
                Text("Updated \(updated.formatted(date: .omitted, time: .shortened)) · from local Claude Code logs")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func row(_ label: String, _ value: Int) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(Format.tokens(value)).monospacedDigit().gridColumnAlignment(.trailing)
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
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
