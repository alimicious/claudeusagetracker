import AppKit
import SwiftUI

/// The top card, after affectUI's Agent Monitor (6d): Claude at work right now. The mascot types
/// in its tile, the well shows the current step with a clock, the strip shows each step's length,
/// and the list shows the last finished steps.
struct LiveCard: View {
    @ObservedObject var store: UsageStore
    let unit: DisplayUnit
    let now: Date

    private var run: LiveRun? { store.snapshot.live }
    private var state: LiveRun.State { run?.state(at: now) ?? .idle }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            well.padding(.top, 12)
            strip.padding(.top, 12).padding(.bottom, 12)
            steps
            foot.padding(.top, 10)
        }
        .glassCard(top: 16, horizontal: 14, bottom: 12)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            MascotTile(mascot: store.mascot)
            VStack(alignment: .leading, spacing: 1) {
                Text(modelName).font(.aui(13, .medium)).foregroundStyle(AUI.title).lineLimit(1)
                Text(role).font(.aui(11)).foregroundStyle(AUI.muted).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 6)
            if let run {
                Text(unit.format(run.totals)).font(.aui(11)).monospacedDigit().foregroundStyle(AUI.ink)
                    .shimmer(state == .running)
            }
            Pill(text: pillText, tone: pillTone, breathing: state == .running)
        }
        .frame(height: 28)
    }

    private var modelName: String {
        guard let model = run?.model, !model.isEmpty else { return "Claude Code" }
        return "Claude " + Pricing.displayName(for: model)
    }

    private var role: String {
        guard let run else { return "Waiting for your first session" }
        let parts = [run.title, run.project.isEmpty ? nil : run.project].compactMap { $0 }
        return parts.isEmpty ? "Claude Code" : parts.joined(separator: " · ")
    }

    private var pillText: String {
        switch state {
        case .running: return "Running"
        case .done: return "Done"
        case .idle: return "Idle"
        }
    }

    private var pillTone: Tone {
        switch state {
        case .running: return .info
        case .done: return .success
        case .idle: return .neutral
        }
    }

    // MARK: Well

    private var well: some View {
        HStack(spacing: 8) {
            switch state {
            case .running:
                let current = run?.steps.last
                ToolTile(symbol: current?.symbol ?? "sparkles", size: 24)
                Text(current?.label ?? "Thinking").font(.aui(12, .medium)).foregroundStyle(AUI.ink)
                    .lineLimit(1).shimmer(true)
                Spacer(minLength: 8)
                Text(Format.clock(now.timeIntervalSince(run?.start ?? now)))
                    .font(.aui(12)).monospacedDigit().foregroundStyle(AUI.muted)
            case .done:
                ToolTile(symbol: "checkmark", size: 24, tint: Tone.success.text)
                Text("Finished in \(Format.short(run.map { $0.last.timeIntervalSince($0.start) } ?? 0))")
                    .font(.aui(12, .medium)).foregroundStyle(AUI.ink).lineLimit(1)
                Spacer(minLength: 8)
                Text("Waiting for you").font(.aui(12)).foregroundStyle(AUI.muted)
            case .idle:
                ToolTile(symbol: "moon.zzz", size: 24, tint: AUI.faint)
                Text(run.map { "Idle · last active \(Format.ago(now.timeIntervalSince($0.last)))" } ?? "No task yet")
                    .font(.aui(12)).foregroundStyle(AUI.faint).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, 6).padding(.trailing, 12)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AUI.well))
    }

    // MARK: Strip

    /// One bar per recent step, as wide as the step was long. The live step is blue; a finished
    /// run turns green.
    private var strip: some View {
        let shown = Array((run?.steps ?? []).suffix(24))
        let offset = (run?.steps.count ?? 0) - shown.count
        let durations = shown.indices.map { max(1, run?.duration(of: offset + $0, now: now) ?? 1) }
        let total = durations.reduce(0, +)
        return GeometryReader { geo in
            let gaps = CGFloat(max(0, shown.count - 1)) * 2
            HStack(spacing: 2) {
                ForEach(Array(shown.enumerated()), id: \.offset) { i, _ in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(barColor(i, last: shown.count - 1))
                        .frame(width: max(3, (geo.size.width - gaps) * CGFloat(durations[i] / total)))
                }
            }
            .frame(width: geo.size.width, alignment: .leading)
        }
        .frame(height: 6)
        .background(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(AUI.stripTrack))
        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
    }

    private func barColor(_ index: Int, last: Int) -> Color {
        switch state {
        case .running: return index == last ? AUI.stripRunning : AUI.stripStep
        case .done: return AUI.stripDone
        case .idle: return AUI.stripStep
        }
    }

    // MARK: Steps

    /// The last two finished steps, newest first; always two rows tall so the card never resizes.
    private var steps: some View {
        let all = run?.steps ?? []
        let finished = state == .running ? Array(all.dropLast()) : all
        let rows = Array(finished.suffix(2).reversed())
        return VStack(spacing: 0) {
            ForEach(0..<2, id: \.self) { slot in
                if slot < rows.count {
                    let step = rows[slot]
                    HStack(spacing: 8) {
                        ToolTile(symbol: step.symbol, size: 18)
                        Text(step.label).font(.aui(12)).foregroundStyle(AUI.secondary).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(Format.short(run?.duration(of: step.id, now: now) ?? 0))
                            .font(.aui(12)).monospacedDigit().foregroundStyle(AUI.faint)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 26)
                } else if slot == 0 {
                    Text(all.isEmpty ? "No steps yet" : "Nothing finished yet").font(.aui(12)).foregroundStyle(AUI.faint)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).frame(height: 26)
                } else {
                    Color.clear.frame(height: 26)
                }
            }
        }
    }

    // MARK: Foot

    private var foot: some View {
        HStack(spacing: 4) {
            Button { Task { await store.refresh() } } label: {
                Label("Refresh", systemImage: "arrow.clockwise").labelStyle(TightLabel())
            }
            .glassButtonStyle().controlSize(.small)
            .opacity(store.isLoading ? 0.5 : 1)
            Button { store.showSettings.toggle() } label: {
                Label("Settings", systemImage: "gearshape").labelStyle(TightLabel())
            }
            .glassButtonStyle().controlSize(.small)
            .popover(isPresented: $store.showSettings, arrowEdge: .bottom) { SettingsView(store: store) }
            Spacer(minLength: 8)
            Text(stepCount).font(.aui(12)).monospacedDigit().foregroundStyle(AUI.faint)
            Button { store.revealLog() } label: {
                HStack(spacing: 3) {
                    Text("Log")
                    Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold))
                }
                .font(.aui(12, .medium)).foregroundStyle(AUI.secondary)
                .padding(.horizontal, 6).frame(height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(run?.file == nil)
            .help("Show this session's transcript in Finder")
        }
    }

    private var stepCount: String {
        let n = run?.steps.count ?? 0
        return n == 1 ? "1 step" : "\(n) steps"
    }
}

/// The mascot on a small accent-tinted glass tile; typing while Claude works, blinking otherwise.
/// Its own view so animation frames only redraw the tile.
struct MascotTile: View {
    @ObservedObject var mascot: MascotAnimator

    var body: some View {
        Image(nsImage: ClaudeIcon.image(size: 18, frame: mascot.frame))
            .interpolation(.none)
            .frame(width: 28, height: 28)
            .glass(in: RoundedRectangle(cornerRadius: 8, style: .continuous), tint: GlassKit.accentColor.opacity(0.18))
    }
}

/// A tool's symbol on a small tinted tile with a hairline edge.
struct ToolTile: View {
    let symbol: String
    let size: CGFloat
    var tint: Color = AUI.secondary

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(AUI.chip))
            .overlay { RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(AUI.ring, lineWidth: 0.5) }
    }
}

/// Icon and title 4pt apart, with a small icon, for the 24pt foot buttons.
struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 10, weight: .semibold))
            configuration.title
        }
    }
}
