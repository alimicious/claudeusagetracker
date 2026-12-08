import ServiceManagement
import SwiftUI
import UserNotifications

enum LabelMode: String, CaseIterable, Identifiable {
    case todayCost = "Today's cost"
    case todayTokens = "Today's tokens"
    case todayWater = "Today's water"
    case session = "5-hour session"
    case iconOnly = "Icon only"
    var id: String { rawValue }
}

/// What the panel's numbers are shown in. The session percentage stays cost-based either way,
/// since plan limits track compute cost rather than raw token counts.
enum DisplayUnit: String, CaseIterable, Identifiable {
    case cost = "Cost"
    case tokens = "Tokens"
    case water = "Water"
    var id: String { rawValue }

    func value(_ t: Totals) -> Double {
        switch self {
        case .cost: return t.cost
        case .tokens: return Double(t.tokens)
        case .water: return Water.liters(t)
        }
    }

    func format(_ v: Double) -> String {
        switch self {
        case .cost: return Format.cost(v)
        case .tokens: return Format.tokens(Int(v))
        case .water: return Water.format(v)
        }
    }

    func format(_ t: Totals) -> String { format(value(t)) }
}

/// UserDefaults keys shared between the store and @AppStorage in the views.
enum Prefs {
    static let sessionLimit = "sessionLimit"      // Double, 0 = auto
    static let notifications = "notifications"    // Bool
    static let dailyAlert = "dailyAlert"          // Double, 0 = off
    static let knownReset = "knownReset"          // Double (epoch), a reset time copied from Claude's usage page
    static let limitMatchedAt = "limitMatchedAt"  // Double (epoch), when sessionLimit was matched to Claude's %
}

@MainActor
final class UsageStore: ObservableObject {
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"

    @Published private(set) var snapshot = UsageSnapshot()
    @Published private(set) var isLoading = false
    @Published var showSettings = false
    @Published var showMatch = false
    /// The panel draws its cards only while open, so hidden animations and clocks cost nothing.
    @Published var panelVisible = false
    /// Draft values for the "Match Claude's usage page" form.
    @Published var matchPercent = 0.0
    @Published var matchReset = Date()
    @Published private(set) var matchMessage: String?
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    let mascot = MascotAnimator()
    private let scanner = LogScanner()
    private var hasLoaded = false

    /// Claude is working while its latest turn is still open.
    private var isWorking: Bool { snapshot.live?.state() == .running }

    /// A static store for rendering the panel without a menu bar (see `--render`).
    init(preview: UsageSnapshot) {
        snapshot = preview
        panelVisible = true
    }

    init() {
        Task {
            while !Task.isCancelled {
                await refresh()
                // Keep up with each step while the panel is open; otherwise check often enough
                // for the mascot to notice Claude starting and stopping.
                try? await Task.sleep(for: .seconds(panelVisible ? (isWorking ? 5 : 30) : (isWorking ? 15 : 60)))
            }
        }
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        let previous = snapshot
        snapshot = await scanner.snapshot(knownReset: knownReset)
        if hasLoaded { sendAlerts(previous: previous, current: snapshot) }
        hasLoaded = true
        isLoading = false
        mascot.setWorking(isWorking)
    }

    private var knownReset: Date? {
        let t = UserDefaults.standard.double(forKey: Prefs.knownReset)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    /// What the menu bar shows next to the mascot.
    var labelText: String? {
        let s = snapshot
        switch LabelMode(rawValue: UserDefaults.standard.string(forKey: "labelMode") ?? "") ?? .todayCost {
        case .todayCost: return Format.cost(s.today.cost)
        case .todayTokens: return Format.tokens(s.today.tokens)
        case .todayWater: return Water.format(Water.liters(s.today))
        case .session:
            guard let b = s.activeBlock else { return "idle" }
            return "\(Format.cost(b.totals.cost)) · \(Format.duration(b.end.timeIntervalSinceNow))"
        case .iconOnly: return nil
        }
    }

    /// Shows the live session's transcript in Finder.
    func revealLog() {
        guard let file = snapshot.live?.file else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)])
    }

    // MARK: - Matching Claude's usage page

    /// Fills the form with the current estimate, so only what differs needs changing.
    func prepareMatchForm() {
        matchReset = snapshot.activeBlock?.end ?? Date().addingTimeInterval(SessionBlock.length)
        matchPercent = 0
        matchMessage = nil
    }

    /// Pins the session window to Claude's reset time and, given Claude's "% used", works out
    /// the session limit that this Mac's Claude Code usage corresponds to.
    func matchClaude() async {
        let reset = Self.nextOccurrence(ofTimeIn: matchReset)
        guard reset.timeIntervalSinceNow <= SessionBlock.length else {
            matchMessage = "Claude's reset time should be within the next 5 hours."
            return
        }
        let defaults = UserDefaults.standard
        defaults.set(reset.timeIntervalSince1970, forKey: Prefs.knownReset)
        snapshot = await scanner.snapshot(knownReset: reset)

        guard matchPercent > 0 else {
            matchMessage = "Reset time matched."
            return
        }
        guard matchPercent <= 100, let block = snapshot.activeBlock, block.totals.cost > 0 else {
            matchMessage = "Reset time matched. No Claude Code usage in this window yet, so the % can't be matched."
            return
        }
        let limit = block.totals.cost / (matchPercent / 100)
        defaults.set(limit, forKey: Prefs.sessionLimit)
        defaults.set(Date().timeIntervalSince1970, forKey: Prefs.limitMatchedAt)
        matchMessage = "Matched: \(Format.cost(block.totals.cost)) here = \(Int(matchPercent))%, so your limit is about \(Format.cost(limit))."
        objectWillChange.send()
    }

    /// Claude shows only a time of day; take its next occurrence from now.
    static func nextOccurrence(ofTimeIn date: Date, after now: Date = Date()) -> Date {
        let cal = Calendar.current
        let time = cal.dateComponents([.hour, .minute], from: date)
        return cal.nextDate(after: now, matching: time, matchingPolicy: .nextTime) ?? date
    }

    func setLaunchAtLogin(_ on: Bool) {
        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setNotifications(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Prefs.notifications)
        objectWillChange.send()
        if on { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    }

    // MARK: - Alerts

    private func sendAlerts(previous: UsageSnapshot, current: UsageSnapshot) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Prefs.notifications) else { return }

        // Session crossing 80% / 100% of the limit, once per level per session.
        if let b = current.activeBlock, let limit = current.limit(custom: defaults.double(forKey: Prefs.sessionLimit)) {
            let level = [1.0, 0.8].first { b.totals.cost / limit.cost >= $0 }
            let blockKey = b.start.timeIntervalSince1970
            let alerted = defaults.double(forKey: "alertedBlock") == blockKey ? defaults.double(forKey: "alertedLevel") : 0
            if let level, level > alerted {
                defaults.set(blockKey, forKey: "alertedBlock")
                defaults.set(level, forKey: "alertedLevel")
                notify(level >= 1 ? "You've reached your session limit" : "80% of your session limit used",
                       "\(Format.cost(b.totals.cost)) so far. Resets in \(Format.duration(b.end.timeIntervalSinceNow)).")
            }
        }

        // The previous 5-hour window ended.
        if let old = previous.activeBlock, current.activeBlock?.start != old.start, Date() >= old.end {
            notify("Fresh 5-hour window", "Your last session used \(Format.cost(old.totals.cost)).")
        }

        // Today's spend passed the daily alert amount.
        let daily = defaults.double(forKey: Prefs.dailyAlert)
        let today = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        if daily > 0, current.today.cost >= daily, defaults.double(forKey: "dailyAlertedDay") != today {
            defaults.set(today, forKey: "dailyAlertedDay")
            notify("Daily spend passed \(Format.cost(daily))", "Today so far: \(Format.cost(current.today.cost)).")
        }
    }

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

@main
struct UsageTrackerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // Debug flags: `--dump` prints the current numbers, `--render <file.png>` saves the panel in
        // light and dark, `--selftest` opens the real panel and prints its size.
        // Build flag: `--iconset <dir>` writes the app icon PNGs (see build.sh).
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--iconset"), i + 1 < args.count {
            do {
                try AppIcon.writeIconset(to: URL(fileURLWithPath: args[i + 1]))
                exit(0)
            } catch {
                print("Couldn't write iconset: \(error)")
                exit(1)
            }
        }
        if let i = args.firstIndex(of: "--render"), i + 1 < args.count {
            Self.renderPanel(to: args[i + 1])
            exit(0)
        }
        guard args.contains("--dump") else { return }
        let s = Self.scan()
        print("today: \(Format.cost(s.today.cost)) \(Format.tokens(s.today.tokens)) tokens, \(s.today.requests) requests")
        print("7d:    \(Format.cost(s.week.cost)) \(Format.tokens(s.week.tokens)) tokens")
        print("30d:   \(Format.cost(s.month.cost)) \(Format.tokens(s.month.tokens)) tokens")
        if let b = s.activeBlock { print("session: \(Format.cost(b.totals.cost)), resets in \(Format.duration(b.end.timeIntervalSinceNow))") }
        print("peak past session: \(Format.cost(s.peakBlockCost)), limit hit: \(s.limitHitCost.map(Format.cost) ?? "never")")
        if let live = s.live {
            print("live: \(live.state()) · \(Pricing.displayName(for: live.model)) · \(live.project) · \(live.steps.count) steps since \(live.start.formatted(date: .omitted, time: .shortened)) · \(Format.cost(live.totals.cost))")
            for step in live.steps.suffix(3) { print("  step: \(step.label)") }
        }
        for d in s.debuts { print("  debut \(d.model): \(d.date.formatted(date: .abbreviated, time: .omitted))") }
        for p in s.blockProjects { print("  window project \(p.name)\(p.isTemporary ? " (temp)" : ""): \(Format.cost(p.totals.cost))") }
        exit(0)
    }

    private static func scan() -> UsageSnapshot {
        let done = DispatchSemaphore(value: 0)
        var snapshot = UsageSnapshot()
        let reset = UserDefaults.standard.double(forKey: Prefs.knownReset)
        Task.detached {
            snapshot = await LogScanner().snapshot(knownReset: reset > 0 ? Date(timeIntervalSince1970: reset) : nil)
            done.signal()
        }
        done.wait()
        return snapshot
    }

    /// Draws the panel in light and dark side by side, on stand-in glass over a wallpaper.
    @MainActor private static func renderPanel(to path: String) {
        GlassPreview.render(PanelView(store: UsageStore(preview: scan())), width: PanelView.width, cornerRadius: 24, to: path)
    }

    var body: some Scene {
        Settings { EmptyView() }  // the real UI is the status item's own panel
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: StatusController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            let controller = StatusController(store: UsageStore())
            self.controller = controller
            guard CommandLine.arguments.contains("--selftest") else { return }
            controller.toggle()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                MainActor.assumeIsolated {
                    print(controller.summary)
                    exit(0)
                }
            }
        }
    }
}

enum Format {
    static func cost(_ v: Double) -> String {
        v >= 1000 ? String(format: "$%.0f", v) : String(format: "$%.2f", v)
    }

    static func tokens(_ v: Int) -> String {
        let d = Double(v)
        switch d {
        case 1e9...: return String(format: "%.1fB", d / 1e9)
        case 1e6...: return String(format: "%.1fM", d / 1e6)
        case 1e3...: return String(format: "%.1fK", d / 1e3)
        default: return "\(v)"
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let m = max(0, Int(seconds) / 60)
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }

    /// A running clock: 4:07, or 1:02:07 past an hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// A step's length: 0.4s, 12s, 2m 05s, 3h 12m.
    static func short(_ seconds: TimeInterval) -> String {
        if seconds < 10 { return String(format: "%.1fs", max(0, seconds)) }
        let s = Int(seconds)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return String(format: "%dm %02ds", s / 60, s % 60) }
        return "\(s / 3600)h \(s / 60 % 60)m"
    }

    /// How long ago: 5m ago, 2h ago, 3d ago.
    static func ago(_ seconds: TimeInterval) -> String {
        let m = max(0, Int(seconds) / 60)
        if m < 60 { return "\(max(1, m))m ago" }
        if m < 1440 { return "\(m / 60)h ago" }
        return "\(m / 1440)d ago"
    }
}
