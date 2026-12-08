import SwiftUI

/// The middle card, after affectUI's Context Window (9d): the current 5-hour window as a field of
/// 216 cells that fill toward your limit, coloured by project, with the projects listed below.
struct SessionCard: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var ui: PanelUI
    let unit: DisplayUnit
    let customLimit: Double
    let limitMatchedAt: Double
    let hideTemporary: Bool
    let now: Date

    static let columns = 36
    static let rows = 6
    private static let partRows = 4

    private var snapshot: UsageSnapshot { store.snapshot }
    private var block: SessionBlock? { snapshot.activeBlock }
    private var limit: SessionLimit? { snapshot.limit(custom: customLimit) }
    private var used: Double {
        guard let block, let limit, limit.cost > 0 else { return 0 }
        return block.totals.cost / limit.cost
    }

    var body: some View {
        let parts = Self.parts(snapshot.blockProjects, hideTemporary: hideTemporary)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                head
                summary.padding(.top, 10)
                field(parts).padding(.vertical, 10)
                list(parts)
            }
            .padding(.horizontal, 16)
            tray.padding(.top, 6)
        }
        .glassCard(top: 14, horizontal: 0, bottom: 0)
    }

    // MARK: Head and summary

    private var head: some View {
        HStack {
            Text("5-hour session").font(.aui(13, .medium)).foregroundStyle(AUI.title)
            Spacer()
            Text(limitTag).font(.aui(11)).foregroundStyle(AUI.secondary)
                .padding(.horizontal, 7).frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(AUI.chip))
                .help("Claude doesn't publish exact limits, so this is an estimate from Claude Code on this Mac. Claude's own usage page also counts chat in the Claude apps.")
        }
        .frame(height: 20)
    }

    private var limitTag: String {
        guard let limit else { return "No limit yet" }
        switch limit.source {
        case .custom where limitMatchedAt > 0:
            return "Matched \(Date(timeIntervalSince1970: limitMatchedAt).formatted(date: .omitted, time: .shortened))"
        case .custom: return "Your limit"
        case .calibrated: return "From a limit hit"
        case .peak: return "vs. busiest window"
        }
    }

    private var summary: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(block.map { unit.format($0.totals) } ?? unit.format(0))
                .font(.aui(24)).tracking(-0.36).monospacedDigit()
                .foregroundStyle(block == nil ? AUI.faint : AUI.title)
            Text(quietLine).font(.aui(12)).foregroundStyle(AUI.muted).lineLimit(1)
            Spacer(minLength: 6)
            Badge(text: "\(Int((used * 100).rounded()))%", tone: tone)
        }
        .frame(height: 32)
    }

    private var quietLine: String {
        guard let block else { return "this window" }
        guard let limit else { return "this window" }
        let of = "of ~\(Format.cost(limit.cost))"
        return unit == .cost ? of : "\(Format.cost(block.totals.cost)) \(of)"
    }

    private var tone: Tone {
        used >= 1 ? .danger : used >= 0.8 ? .warning : .neutral
    }

    // MARK: Field

    /// Cells fill left to right, row by row, up to the share of the limit used; each project
    /// takes cells in proportion to its share of the window. Hovering a project lifts its cells.
    private func field(_ parts: [NamedUsage]) -> some View {
        let total = Self.columns * Self.rows
        let assigned = Self.assign(parts, filled: Int((min(used, 1) * Double(total)).rounded()), total: total)
        let hovered = ui.hoveredPart
        return GeometryReader { geo in
            let cell = (geo.size.width - CGFloat(Self.columns - 1) * 2) / CGFloat(Self.columns)
            VStack(spacing: 2) {
                ForEach(0..<Self.rows, id: \.self) { row in
                    HStack(spacing: 2) {
                        ForEach(0..<Self.columns, id: \.self) { column in
                            let index = row * Self.columns + column
                            let part = assigned[index]
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(part >= 0 ? AUI.parts[part % AUI.parts.count] : AUI.emptyCell)
                                .frame(width: cell, height: cell)
                                .opacity(hovered == nil || part < 0 || part == hovered ? 1 : 0.26)
                                .scaleEffect(hovered != nil && part == hovered ? 1.14 : 1)
                                .animation(.easeOut(duration: 0.3).delay(Double(index) * 0.0024), value: part)
                                .animation(.easeOut(duration: 0.16), value: hovered)
                        }
                    }
                }
            }
        }
        .frame(height: 50)
    }

    /// Which part (or -1 for empty) each cell shows, using largest remainders so the counts add up.
    static func assign(_ parts: [NamedUsage], filled: Int, total: Int) -> [Int] {
        var cells = Array(repeating: -1, count: total)
        let sum = parts.reduce(0) { $0 + $1.totals.cost }
        guard filled > 0, sum > 0 else { return cells }
        let exact = parts.map { Double(filled) * $0.totals.cost / sum }
        var counts = exact.map { Int($0) }
        let order = exact.indices.sorted { exact[$0] - Double(counts[$0]) > exact[$1] - Double(counts[$1]) }
        for i in order.prefix(filled - counts.reduce(0, +)) { counts[i] += 1 }
        var cursor = 0
        for (part, count) in counts.enumerated() {
            for _ in 0..<count where cursor < total {
                cells[cursor] = part
                cursor += 1
            }
        }
        return cells
    }

    /// Up to four rows: the top projects, then everything else as "Other". With temporary folders
    /// hidden, they're grouped into one row instead of listed by name.
    static func parts(_ projects: [NamedUsage], hideTemporary: Bool) -> [NamedUsage] {
        var named = projects.filter { !hideTemporary || !$0.isTemporary }
        if hideTemporary {
            let temp = projects.filter(\.isTemporary).reduce(into: Totals()) { $0.merge($1.totals) }
            if temp.requests > 0 { named.append(NamedUsage(name: "Temporary folders", totals: temp, isTemporary: true)) }
            named.sort { $0.totals.cost > $1.totals.cost }
        }
        guard named.count > partRows else { return named }
        let rest = named.dropFirst(partRows - 1).reduce(into: Totals()) { $0.merge($1.totals) }
        return Array(named.prefix(partRows - 1)) + [NamedUsage(name: "Other", totals: rest)]
    }

    // MARK: List

    private func list(_ parts: [NamedUsage]) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<Self.partRows, id: \.self) { i in
                if i < parts.count {
                    let part = parts[i]
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(AUI.parts[i % AUI.parts.count]).frame(width: 8, height: 8)
                        Text(part.name).font(.aui(13)).foregroundStyle(AUI.ink).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(unit.format(part.totals)).font(.aui(13)).monospacedDigit()
                            .foregroundStyle(ui.hoveredPart == i ? AUI.ink : AUI.secondary)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ui.hoveredPart == i ? AUI.wash : .clear))
                    .opacity(ui.hoveredPart == nil || ui.hoveredPart == i ? 1 : 0.5)
                    .padding(.horizontal, -8)
                    .contentShape(Rectangle())
                    .onHover { ui.hoveredPart = $0 ? i : (ui.hoveredPart == i ? nil : ui.hoveredPart) }
                } else if i == 0 {
                    Text(block == nil ? "No activity in this window yet" : "Nothing to break down yet")
                        .font(.aui(13)).foregroundStyle(AUI.faint)
                        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 28)
                } else {
                    Color.clear.frame(height: 28)
                }
            }
        }
        .animation(.easeOut(duration: 0.16), value: ui.hoveredPart)
    }

    // MARK: Tray

    private var tray: some View {
        VStack(spacing: 0) {
            Rectangle().fill(AUI.hairline).frame(height: 0.5)
            HStack(spacing: 8) {
                Text(status).font(.aui(12)).foregroundStyle(statusColor).lineLimit(1)
                Spacer(minLength: 8)
                Button {
                    store.prepareMatchForm()
                    store.showMatch = true
                } label: {
                    HStack(spacing: 5) {
                        Text("Match")
                        Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold))
                    }
                    .font(.aui(12, .medium))
                }
                .glassProminentButtonStyle()
                .controlSize(.small)
                .help("Match the estimate to the % and reset time on Claude's usage page")
                .popover(isPresented: $store.showMatch, arrowEdge: .bottom) { MatchForm(store: store) }
            }
            .padding(.top, 8).padding(.bottom, 8).padding(.leading, 16).padding(.trailing, 8)
        }
    }

    private var status: String {
        guard let block else { return "A new window starts with your next request" }
        let time = block.end.formatted(date: .omitted, time: .shortened)
        if used >= 1 { return "Over your limit · resets \(time)" }
        if used >= 0.8 { return "Near your limit · resets \(time)" }
        return "Resets in \(Format.duration(block.end.timeIntervalSince(now))) · \(time)"
    }

    private var statusColor: Color {
        used >= 1 ? Tone.danger.text : used >= 0.8 ? Tone.warning.text : AUI.muted
    }
}
