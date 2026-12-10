import AgentIslandKit
import Charts
import SwiftUI

/// Stacked daily cost bars, one color per agent.
struct DailyCostChart: View {
    let points: [DailyCost]
    let days: Int
    let now: Date
    var compact = false

    var body: some View {
        Chart(points) { point in
            BarMark(
                x: .value("Day", point.day, unit: .day),
                y: .value("Cost", point.cost)
            )
            .foregroundStyle(by: .value("Agent", point.agent.displayName))
            .cornerRadius(compact ? 2 : 3)
        }
        .chartForegroundStyleScale(domain: AgentKind.allCases.map(\.displayName), range: AgentKind.allCases.map(\.tint))
        .chartXScale(domain: xDomain)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: strideCount)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day(), centered: true)
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let dollars = value.as(Double.self) { Text(Format.cost(dollars)) }
                }
            }
        }
        .chartLegend(compact ? .hidden : .visible)
        .chartLegend(position: .top, alignment: .leading)
        .accessibilityLabel("Daily cost chart")
    }

    private var strideCount: Int {
        switch days {
        case ...7: return 1
        case ...14: return compact ? 2 : 1
        case ...31: return 5
        default: return 14
        }
    }

    private var xDomain: ClosedRange<Date> {
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let start = calendar.date(byAdding: .day, value: -days, to: end) ?? now
        return start...end
    }
}

struct CostsView: View {
    let model: AppModel
    var fixedNow: Date?
    @State private var days = 30

    var body: some View {
        let now = fixedNow ?? Date()
        let points = model.dailyCosts(days: days, now: now)
        let total = points.reduce(0) { $0 + $1.cost }
        let byDay = Dictionary(grouping: points, by: \.day).mapValues { $0.reduce(0) { $0 + $1.cost } }
        let peak = byDay.max { $0.value < $1.value }
        let models = model.modelCosts(days: days, now: now)

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Picker("Range", selection: $days) {
                        Text("7 days").tag(7)
                        Text("30 days").tag(30)
                        Text("90 days").tag(90)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                    .labelsHidden()
                    Spacer()
                    Text("Estimated from your local pricing table")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    StatTile(title: "Total", value: Format.cost(total), caption: "last \(days) days", symbol: "sum")
                    StatTile(title: "Per day", value: Format.cost(total / Double(days)), caption: "average", symbol: "divide")
                    StatTile(title: "Busiest day", value: peak.map { Format.cost($0.value) } ?? "—", caption: peak.map { $0.key.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) } ?? "no spend yet", symbol: "flame")
                    StatTile(title: "Top model", value: models.first.map { ModelNames.displayName(for: $0.model) } ?? "—", caption: models.first.map { Format.cost($0.cost) } ?? "", symbol: "cpu")
                }

                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Daily cost", subtitle: "By agent")
                    Group {
                        if points.isEmpty {
                            EmptyStateView(symbol: "chart.bar", title: "No spend in this range", message: "Costs appear here as soon as an agent reports token usage.")
                        } else {
                            DailyCostChart(points: points, days: days, now: now)
                        }
                    }
                    .frame(height: 280)
                    .cardStyle()
                }

                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "By model", subtitle: nil)
                    if models.isEmpty {
                        Text("Nothing yet.").foregroundStyle(.secondary).cardStyle()
                    } else {
                        VStack(spacing: 8) {
                            ForEach(models.prefix(12), id: \.model) { entry in
                                ModelCostRow(model: entry.model, cost: entry.cost, share: total > 0 ? entry.cost / total : 0, isEstimate: model.pricing.price(for: entry.model)?.estimate ?? false)
                            }
                        }
                        .cardStyle()
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1100, alignment: .leading)
        }
        .navigationTitle("Costs")
    }
}

private struct ModelCostRow: View {
    let model: String
    let cost: Double
    let share: Double
    let isEstimate: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(ModelNames.displayName(for: model)).font(.system(size: 13, weight: .medium))
                Text(model + (isEstimate ? " · estimated price" : "")).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 230, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.06))
                    Capsule().fill(Color.accentColor.gradient).frame(width: max(4, proxy.size.width * share))
                }
            }
            .frame(height: 8)
            Text(Format.cost(cost))
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .frame(width: 80, alignment: .trailing)
            Text(share.formatted(.percent.precision(.fractionLength(0))))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
    }
}
