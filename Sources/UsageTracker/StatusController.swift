import AppKit
import Combine
import SwiftUI

/// The menu bar item and its panel, built by hand instead of with MenuBarExtra, whose window
/// resizes badly and can't be controlled from code. Left-click toggles the panel, a click in
/// another app or Esc closes it, and right-click shows the version and Quit.
@MainActor
final class StatusController: NSObject {
    let store: UsageStore
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let hosting: NSHostingView<PanelView>
    private let panel: UsagePanel
    private var clickMonitor: Any?
    /// The panel's last measured size, for opening before SwiftUI has laid out the cards again.
    private var lastSize = NSSize(width: PanelView.width, height: 860)
    private var keyMonitor: Any?
    private var subscriptions: Set<AnyCancellable> = []

    init(store: UsageStore) {
        self.store = store
        hosting = NSHostingView(rootView: PanelView(store: store))
        panel = UsagePanel(contentView: GlassKit.surface(hosting, cornerRadius: 24), size: hosting.fittingSize)
        super.init()

        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.imagePosition = .imageLeading

        // Keep the menu bar icon and label in step with the mascot, the numbers and the settings.
        store.mascot.$frame.combineLatest(store.$snapshot)
            .sink { [weak self] _, _ in MainActor.assumeIsolated { self?.updateButton() } }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateButton() } } }
            .store(in: &subscriptions)
        updateButton()
    }

    private func updateButton() {
        guard let button = item.button else { return }
        button.image = ClaudeIcon.image(frame: store.mascot.frame)
        let text = store.labelText.map { " " + $0 } ?? ""
        if button.attributedTitle.string != text {
            button.attributedTitle = NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            ])
        }
    }

    @objc private func statusItemClicked() {
        guard let event = NSApp.currentEvent,
              event.type == .rightMouseUp || event.modifierFlags.contains(.control) else {
            toggle()
            return
        }
        showMenu()
    }

    private func showMenu() {
        guard let button = item.button else { return }
        close()
        let menu = NSMenu()
        let version = NSMenuItem(title: "UsageTracker \(UsageStore.version)", action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit UsageTracker", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        button.highlight(true)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
        button.highlight(false)
    }

    func toggle() {
        panel.isVisible ? close() : show()
    }

    private func show() {
        guard let button = item.button else { return }
        store.panelVisible = true
        Task { await store.refresh() }
        hosting.layoutSubtreeIfNeeded()
        place()
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        button.highlight(true)
        // SwiftUI draws the cards on its next pass; re-measure then in case the size moved.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard self.panel.isVisible else { return }
                self.place()
                self.panel.invalidateShadow()
            }
        }
        // A click in another app closes the panel, the way menus behave. Clicks in our own
        // windows (the panel and its popovers) don't reach a global monitor.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }  // Esc
            let window = event.window
            let closed = MainActor.assumeIsolated { () -> Bool in
                guard let self, window === self.panel else { return false }
                self.close()
                return true
            }
            return closed ? nil : event
        }
    }

    /// Hangs the panel 6pt under the icon, centred on it and kept 8pt inside the screen.
    private func place() {
        guard let button = item.button, let buttonWindow = button.window,
              let screen = buttonWindow.screen ?? NSScreen.main else { return }
        let measured = hosting.fittingSize
        if measured.height > 100 { lastSize = measured }
        let size = lastSize
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = screen.visibleFrame
        let x = min(max(anchor.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        panel.setFrame(NSRect(x: x, y: anchor.minY - 6 - size.height, width: size.width, height: size.height), display: true)
    }

    func close() {
        store.showSettings = false
        store.showMatch = false
        panel.orderOut(nil)
        store.panelVisible = false
        item.button?.highlight(false)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        clickMonitor = nil
        keyMonitor = nil
    }

    /// For `--selftest`: the panel's size and whether the content fills it.
    var summary: String {
        "panel \(Int(panel.frame.width))×\(Int(panel.frame.height)), content \(Int(hosting.fittingSize.width))×\(Int(hosting.fittingSize.height))"
    }
}

/// A borderless panel that takes key presses without stealing focus from the app in front. Its
/// content sits on a glass surface; the window itself is clear.
final class UsagePanel: NSPanel {
    init(contentView: NSView, size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        self.contentView = contentView
        isOpaque = false
        backgroundColor = .clear
        // No window shadow with glass: macOS computes it from the rectangle (before the glass draws,
        // on first open), leaving hard square corners. The glass supplies the edge. The frosted
        // fallback on older systems keeps the normal shadow.
        hasShadow = !GlassKit.hasGlass
        ignoresMouseEvents = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
}
