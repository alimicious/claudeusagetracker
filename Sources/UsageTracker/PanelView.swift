import SwiftUI

/// Hover state shared by the cards. Kept out of the store so pointer moves don't re-render
/// everything that watches usage.
@MainActor
final class PanelUI: ObservableObject {
    @Published var hoveredPart: Int?
    @Published var hoveredDay: Int?
}

/// The panel under the menu bar icon: the live card, the 5-hour window and the forecast, as glass
/// cards on the panel's glass surface. Every card keeps a fixed height whatever its state, so the
/// panel never resizes while it's open.
struct PanelView: View {
    @ObservedObject var store: UsageStore
    @StateObject private var ui = PanelUI()
    @AppStorage("displayUnit") private var unit: DisplayUnit = .cost
    @AppStorage(Prefs.sessionLimit) private var customLimit = 0.0
    @AppStorage(Prefs.limitMatchedAt) private var limitMatchedAt = 0.0
    @AppStorage("hideTemporary") private var hideTemporary = true
    @AppStorage("forecastPeriod") private var period: ForecastPeriod = .month

    static let width: CGFloat = 388

    var body: some View {
        if store.panelVisible { cards } else { Color.clear.frame(width: Self.width, height: 1) }
    }

    private var cards: some View {
        GlassGroup(spacing: 10) {
            stack
        }
        .padding(12)
        .frame(width: Self.width)
    }

    private var stack: some View {
        VStack(spacing: 10) {
            // The clock in the live card ticks every second; the rest updates with each scan.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                LiveCard(store: store, unit: unit, now: context.date)
            }
            TimelineView(.periodic(from: .now, by: 30)) { context in
                SessionCard(store: store, ui: ui, unit: unit, customLimit: customLimit, limitMatchedAt: limitMatchedAt,
                            hideTemporary: hideTemporary, now: context.date)
            }
            ForecastCard(ui: ui, forecast: Forecast.make(period: period, days: store.snapshot.days, unit: unit,
                                                         debuts: store.snapshot.debuts, now: store.snapshot.updated),
                         unit: unit, period: $period)
        }
    }
}

/// Settings, in a popover from the live card's gear.
struct SettingsView: View {
    @ObservedObject var store: UsageStore
    @AppStorage("labelMode") private var labelMode: LabelMode = .todayCost
    @AppStorage("displayUnit") private var unit: DisplayUnit = .cost
    @AppStorage("hideTemporary") private var hideTemporary = true
    @AppStorage(MascotAnimator.modeKey) private var mascotMode: MascotAnimator.Mode = .whileWorking
    @AppStorage(Prefs.sessionLimit) private var customLimit = 0.0
    @AppStorage(Prefs.limitMatchedAt) private var limitMatchedAt = 0.0
    @AppStorage(Prefs.notifications) private var notifications = false
    @AppStorage(Prefs.dailyAlert) private var dailyAlert = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Settings").font(.aui(13, .medium)).foregroundStyle(AUI.title)
            Row("Menu bar shows") {
                Picker("", selection: $labelMode) {
                    ForEach(LabelMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            Row("Show amounts as") {
                Picker("", selection: $unit) {
                    ForEach(DisplayUnit.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            }
            Row("Animate mascot") {
                Picker("", selection: $mascotMode) {
                    ForEach(MascotAnimator.Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().fixedSize()
                .onChange(of: mascotMode) { store.mascot.update() }
            }
            Row("Group temporary folders") {
                Toggle("", isOn: $hideTemporary).toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            Row("Session limit", hint: "0 = auto") {
                // Typing a limit by hand replaces one matched from Claude's usage page.
                TextField("Auto", value: Binding(get: { customLimit }, set: { customLimit = $0; limitMatchedAt = 0 }),
                          format: .currency(code: "USD"))
                    .frame(width: 80).multilineTextAlignment(.trailing)
            }
            Row("Notifications") {
                Toggle("", isOn: Binding(get: { notifications }, set: { store.setNotifications($0) }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            if notifications {
                Row("Alert when today passes", hint: "0 = off") {
                    TextField("Off", value: $dailyAlert, format: .currency(code: "USD"))
                        .frame(width: 80).multilineTextAlignment(.trailing)
                }
            }
            Row("Launch at login") {
                Toggle("", isOn: Binding(get: { store.launchAtLogin }, set: { store.setLaunchAtLogin($0) }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            Rectangle().fill(AUI.hairline).frame(height: 0.5)
            HStack {
                Text("UsageTracker \(UsageStore.version)").font(.aui(12)).foregroundStyle(AUI.muted)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .glassButtonStyle().controlSize(.small)
            }
        }
        .font(.aui(12))
        .padding(14)
        .frame(width: 300)
    }

    private struct Row<Control: View>: View {
        let title: String
        let hint: String?
        let control: Control

        init(_ title: String, hint: String? = nil, @ViewBuilder control: () -> Control) {
            self.title = title
            self.hint = hint
            self.control = control()
        }

        var body: some View {
            HStack {
                Text(title).foregroundStyle(AUI.ink)
                if let hint { Text(hint).foregroundStyle(AUI.faint) }
                Spacer()
                control
            }
        }
    }
}

/// Copy the session figures from Claude's usage page to line the estimate up with them.
struct MatchForm: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Match Claude's usage page").font(.aui(13, .medium)).foregroundStyle(AUI.title)
            Text("Copy the current session from Claude › Settings › Usage. Everyone's reset time is different.")
                .font(.aui(12)).foregroundStyle(AUI.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("% used").foregroundStyle(AUI.ink)
                Text("optional").foregroundStyle(AUI.faint)
                Spacer()
                TextField("0", value: $store.matchPercent, format: .number)
                    .frame(width: 56).multilineTextAlignment(.trailing)
            }
            HStack {
                Text("Resets at").foregroundStyle(AUI.ink)
                Spacer()
                DatePicker("", selection: $store.matchReset, displayedComponents: .hourAndMinute)
                    .labelsHidden().datePickerStyle(.field)
            }
            HStack(alignment: .top) {
                if let message = store.matchMessage {
                    Text(message).font(.aui(12)).foregroundStyle(AUI.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Match") { Task { await store.matchClaude() } }
                    .glassProminentButtonStyle()
            }
        }
        .font(.aui(12))
        .padding(14)
        .frame(width: 290)
    }
}
