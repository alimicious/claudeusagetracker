import Charts
import SwiftUI

/// The bottom card, after affectUI's Token Forecast (9l): usage so far this week or month as a
/// line, a dashed forecast to the period's end with likely and possible ranges, markers where a
/// model first appeared, and three tiles.
struct ForecastCard: View {
    @ObservedObject var ui: PanelUI
    let forecast: Forecast
    let unit: DisplayUnit
    @Binding var period: ForecastPeriod

    private static let orangeText = AUI.color(AUI.hex(0xb25e00), AUI.hex(0xffb35c))
    private static let orangeFill = AUI.color(AUI.hex(0xf28a2e, 0.12), AUI.hex(0xf2a15c, 0.14))

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Usage forecast").font(.aui(15, .medium)).foregroundStyle(AUI.title)
                Spacer()
                PeriodSwitch(options: ForecastPeriod.allCases, label: \.rawValue, selection: $period)
                    .padding(.trailing, -6)
            }
            .frame(height: 26)
            chart.frame(height: 150).padding(.top, 12)
            tiles.padding(.top, 12)
        }
        .glassCard(top: 14, horizontal: 16, bottom: 16)
    }

    // MARK: Chart

    private var yMax: Double {
        let top = forecast.points.compactMap { $0.possible?.upperBound ?? $0.used }.max() ?? 0
        return max(top * 1.12, unit == .cost ? 1 : unit == .water ? 0.1 : 1000)
    }

    private var chart: some View {
        let past = forecast.points.filter { $0.used != nil }
        let ahead = forecast.points.filter { $0.forecast != nil }
        let top = yMax
        return Chart {
            ForEach(ahead) { p in
                AreaMark(x: .value("Day", p.index), yStart: .value("Low", p.possible!.lowerBound),
                         yEnd: .value("High", p.possible!.upperBound), series: .value("Band", "possible"))
                    .foregroundStyle(AUI.pink.opacity(0.07))
            }
            ForEach(ahead) { p in
                AreaMark(x: .value("Day", p.index), yStart: .value("Low", p.likely!.lowerBound),
                         yEnd: .value("High", p.likely!.upperBound), series: .value("Band", "likely"))
                    .foregroundStyle(AUI.lavender.opacity(0.2))
            }
            ForEach(past) { p in
                AreaMark(x: .value("Day", p.index), y: .value("Used", p.used!), series: .value("Area", "used"))
                    .foregroundStyle(LinearGradient(colors: [AUI.lavender.opacity(0.28), AUI.lavender.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
            }
            ForEach(past) { p in
                LineMark(x: .value("Day", p.index), y: .value("Used", p.used!), series: .value("Line", "used"))
                    .foregroundStyle(LinearGradient(colors: [AUI.lavender, AUI.plum], startPoint: .leading, endPoint: .trailing))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            ForEach(ahead) { p in
                LineMark(x: .value("Day", p.index), y: .value("Forecast", p.forecast!), series: .value("Line", "forecast"))
                    .foregroundStyle(AUI.forecast)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
            ForEach(forecast.events) { event in
                RuleMark(x: .value("Day", event.index), yStart: .value("Zero", 0), yEnd: .value("Top", top))
                    .foregroundStyle(AUI.lavender.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Day", event.index), y: .value("Top", top))
                    .symbol { EventTile(model: event.model) }
            }
            RuleMark(x: .value("Day", forecast.todayIndex), yStart: .value("Zero", 0), yEnd: .value("Top", top))
                .foregroundStyle(AUI.lavender.opacity(0.45))
                .lineStyle(StrokeStyle(lineWidth: 1))
            PointMark(x: .value("Day", forecast.todayIndex), y: .value("Top", top))
                .symbol { NowFlag() }
            PointMark(x: .value("Day", forecast.todayIndex), y: .value("Used", forecast.usedSoFar))
                .symbolSize(170).foregroundStyle(AUI.pink.opacity(0.16))
            PointMark(x: .value("Day", forecast.todayIndex), y: .value("Used", forecast.usedSoFar))
                .symbolSize(46).foregroundStyle(AUI.pink)
            if let hovered = ui.hoveredDay, let point = forecast.points.first(where: { $0.index == hovered }),
               let value = point.used ?? point.forecast {
                RuleMark(x: .value("Day", hovered))
                    .foregroundStyle(AUI.muted.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                PointMark(x: .value("Day", hovered), y: .value("Value", value))
                    .symbol { Circle().strokeBorder(AUI.plum, lineWidth: 1.5).background(Circle().fill(AUI.band)).frame(width: 11, height: 11) }
                    .annotation(position: .trailing, alignment: .center, spacing: 10,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartTooltip(point: point, unit: unit)
                    }
            }
        }
        .chartXScale(domain: 0...max(1, forecast.points.count - 1))
        .chartYScale(domain: 0...top)
        .chartXAxis {
            AxisMarks(values: tickIndexes) { value in
                AxisValueLabel {
                    if let i = value.as(Int.self) { Text(dayLabel(i)).font(.aui(11.5)).foregroundStyle(AUI.muted) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(AUI.gridline)
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text(axisLabel(v)).font(.aui(11)).foregroundStyle(AUI.muted) }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let frame = proxy.plotFrame else { return }
                            let x = location.x - geo[frame].origin.x
                            if let day: Double = proxy.value(atX: x) {
                                ui.hoveredDay = min(forecast.points.count - 1, max(0, Int(day.rounded())))
                            }
                        case .ended:
                            ui.hoveredDay = nil
                        }
                    }
            }
        }
    }

    private var tickIndexes: [Int] {
        switch forecast.period {
        case .week: return Array(0..<forecast.points.count)
        case .month: return stride(from: 0, to: forecast.points.count, by: 7).map { $0 }
        }
    }

    private func dayLabel(_ index: Int) -> String {
        guard let point = forecast.points.first(where: { $0.index == index }) else { return "" }
        switch forecast.period {
        case .week: return point.date.formatted(.dateTime.weekday(.abbreviated))
        // Day numbers, with the month only on the first, so the labels never collide.
        case .month: return index == 0 ? point.date.formatted(.dateTime.day().month(.abbreviated)) : point.date.formatted(.dateTime.day())
        }
    }

    private func axisLabel(_ value: Double) -> String {
        guard value > 0 else { return "0" }
        switch unit {
        case .cost: return value >= 10 ? "$\(Int(value))" : String(format: "$%.1f", value)
        case .tokens: return Format.tokens(Int(value)).replacingOccurrences(of: ".0", with: "")
        case .water: return Water.format(value).replacingOccurrences(of: ".0 ", with: " ")
        }
    }

    // MARK: Tiles

    private var tiles: some View {
        HStack(spacing: 8) {
            Tile(label: "Today", value: unit.format(forecast.today))
            Tile(label: forecast.period == .week ? "By Sunday" : "By month end", value: unit.format(forecast.projected),
                 pill: growthPill)
            if let growth = forecast.growth {
                Tile(label: "Since \(growth.model)", value: Self.signed(growth.change), valueColor: AUI.pink)
            } else {
                Tile(label: "Daily average", value: unit.format(forecast.dailyRate))
            }
        }
    }

    private var growthPill: String? {
        guard forecast.usedSoFar > 0, forecast.projected > forecast.usedSoFar * 1.005 else { return nil }
        return Self.signed(forecast.projected / forecast.usedSoFar - 1)
    }

    static func signed(_ change: Double) -> String {
        let percent = Int((change * 100).rounded())
        return percent >= 0 ? "+\(percent)%" : "\(percent)%"
    }

    private struct Tile: View {
        let label: String
        let value: String
        var pill: String? = nil
        var valueColor: Color = AUI.title

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.aui(12)).foregroundStyle(AUI.muted).lineLimit(1).minimumScaleFactor(0.85)
                HStack(alignment: .center, spacing: 4) {
                    Text(value).font(.aui(18, .medium)).monospacedDigit().foregroundStyle(valueColor)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    if let pill {
                        Text(pill).font(.aui(10, .medium)).monospacedDigit().foregroundStyle(ForecastCard.orangeText)
                            .padding(.horizontal, 4).frame(height: 15)
                            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(ForecastCard.orangeFill))
                            .fixedSize()
                    }
                }
                .frame(height: 24)
            }
            .padding(.vertical, 10).padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AUI.wash))
        }
    }
}

/// A model's first day: a small tile with the model's initial.
private struct EventTile: View {
    let model: String

    var body: some View {
        Text(String(model.prefix(1)))
            .font(.aui(10, .medium)).foregroundStyle(AUI.plum)
            .frame(width: 18, height: 17)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(AUI.band.opacity(0.9)))
            .overlay { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(AUI.ring, lineWidth: 0.5) }
            .offset(y: -10)
            .help("\(model) first used")
    }
}

/// The hollow triangle that marks today.
private struct NowFlag: View {
    var body: some View {
        Triangle()
            .stroke(AUI.plum, lineWidth: 1.2)
            .frame(width: 9, height: 7)
            .offset(y: -6)
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

private struct ChartTooltip: View {
    let point: Forecast.Point
    let unit: DisplayUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(point.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                .font(.aui(12)).foregroundStyle(AUI.muted)
            if let used = point.used {
                Text(unit.format(used)).font(.aui(13, .medium)).monospacedDigit().foregroundStyle(AUI.title)
            } else if let f = point.forecast {
                Text(unit.format(f)).font(.aui(13, .medium)).monospacedDigit().foregroundStyle(AUI.title)
                Rectangle().fill(AUI.hairline).frame(height: 0.5).padding(.vertical, 2)
                if let likely = point.likely {
                    Text("Likely \(unit.format(likely.lowerBound))–\(unit.format(likely.upperBound))")
                        .font(.aui(11)).monospacedDigit().foregroundStyle(AUI.secondary)
                }
            }
        }
        .padding(.vertical, 8).padding(.horizontal, 10)
        .frame(minWidth: 100, alignment: .leading)
        .glass(in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
