import AppKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings()
    private let calendar = CalendarService()
    private let pomodoro = PomodoroTimer()
    private let shelf = ShelfStore()
    private lazy var clipboard = ClipboardStore(settings: settings)

    private var statusItem: NSStatusItem?
    private var notch: NotchController?
    private var clipboardPanel: ClipboardPanelController?
    private var dropField: DropFieldController?
    private var hotKey: HotKey?
    private var shelfHotKey: HotKey?
    private var notchHotKey: HotKey?
    /// The Pomodoro was started by a timebox, so the timebox's end stops it again.
    private var pomodoroFromTimebox = false
    private var onboarding: OnboardingController?
    private var settingsWindow: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()

        notch = NotchController(calendar: calendar, pomodoro: pomodoro, settings: settings)
        clipboardPanel = ClipboardPanelController(store: clipboard, shelf: shelf)
        dropField = DropFieldController(shelf: shelf, settings: settings)

        applyTools()
        settings.onToolsChange = { [weak self] in self?.applyTools() }
        settings.onShortcutsChange = { [weak self] in self?.registerHotKeys() }
        // The physical key behind "Y" depends on the layout, so follow layout switches.
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.registerHotKeys() }
        }

        calendar.onTimeboxChange = { [weak self] state in self?.timeboxChanged(state) }

        pomodoro.onPhaseChange = { [weak self] _ in
            NSSound(named: "Tink")?.play()
            self?.notch?.peek()
        }

        let onboarding = OnboardingController(settings: settings, calendar: calendar, pomodoro: pomodoro)
        onboarding.onFinish = { [weak self] in self?.notch?.peek() } // say hi once it's done
        notch?.onOpen = { [weak onboarding] in onboarding?.firstSteps.notch = true }
        clipboardPanel?.onShow = { [weak onboarding] in onboarding?.firstSteps.clipboard = true }
        dropField?.onShow = { [weak onboarding] in onboarding?.firstSteps.field = true }
        self.onboarding = onboarding

        settingsWindow = SettingsWindowController(
            settings: settings, calendar: calendar, pomodoro: pomodoro,
            replayTour: { [weak self] in self?.onboarding?.start(withIntro: true) },
            replayIntro: { [weak self] in self?.onboarding?.replayIntro() }
        )

        installDebugHooks()

        // First launch: no system dialogs out of nowhere. The onboarding asks with context.
        Task { await calendar.start(prompt: settings.onboardingDone) }
        if !settings.onboardingDone {
            onboarding.start(withIntro: true)
        }
    }

    /// Starts or stops each tool as the settings say. A tool that is off keeps nothing alive:
    /// no poll, no monitor, no hotkey, no window.
    private func applyTools() {
        if settings.clipboardEnabled {
            clipboard.start()
        } else {
            clipboard.stop()
            clipboardPanel?.hide()
        }
        if settings.fieldEnabled { dropField?.start() } else { dropField?.stop() }
        notch?.setEnabled(settings.notchEnabled)
        registerHotKeys()
    }

    /// Clipboard (default ⌘⇧Y, Y looked up in the current layout) and, if recorded, the
    /// shelf and notch shortcuts. Off while a new shortcut is being recorded in the settings.
    private func registerHotKeys() {
        hotKey?.unregister()
        shelfHotKey?.unregister()
        notchHotKey?.unregister()
        hotKey = nil
        shelfHotKey = nil
        notchHotKey = nil
        guard !settings.recordingShortcut else { return }
        let clipboardKey = settings.clipboardShortcut ?? .clipboardDefault
        if settings.clipboardEnabled {
            hotKey = HotKey(keyCode: clipboardKey.keyCode, modifiers: clipboardKey.modifiers) { [weak self] in
                self?.clipboardPanel?.toggle()
            }
            if let shelfKey = settings.shelfShortcut, shelfKey != clipboardKey {
                shelfHotKey = HotKey(keyCode: shelfKey.keyCode, modifiers: shelfKey.modifiers) { [weak self] in
                    self?.clipboardPanel?.toggleShelf()
                }
            }
        }
        if settings.notchEnabled, let notchKey = settings.notchShortcut, notchKey != clipboardKey, notchKey != settings.shelfShortcut {
            notchHotKey = HotKey(keyCode: notchKey.keyCode, modifiers: notchKey.modifiers) { [weak self] in
                self?.notch?.toggle()
            }
        }
    }

    /// A timebox started or ended: peek with the notch and couple the Pomodoro.
    private func timeboxChanged(_ state: TimeboxState?) {
        switch state {
        case .running:
            if settings.pomodoroFollowsTimebox, !pomodoro.isRunning, pomodoro.phase == .idle {
                pomodoro.resume()
                pomodoroFromTimebox = true
            }
        case .ended, nil:
            if pomodoroFromTimebox {
                pomodoro.reset()
                pomodoroFromTimebox = false
            }
        }
        notch?.timeboxChanged()
        if state != nil { notch?.peek() }
    }

    /// Opening the app again (Finder, Spotlight) while it runs shows the settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { settingsWindow?.show() }
        return true
    }

    // MARK: - Debug hooks

    /// Opt-in, for screenshots while developing (see CLAUDE.md):
    /// `defaults write app.openswissknife.OpenSwissknife DebugHooks -bool YES`, then post the
    /// distributed notification "app.openswissknife.debug" with a command string as object,
    /// e.g. "notch-open", "clipboard-cmd", "field|expanded|tool.resize|/path/a.jpg" or
    /// "run|convert.png|/path/a.jpg". Does nothing unless the default is set.
    private func installDebugHooks() {
        guard UserDefaults.standard.bool(forKey: "DebugHooks") else { return }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("app.openswissknife.debug"), object: nil, queue: .main
        ) { [weak self] note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated { self?.debug(command) }
        }
        Log.app.debug("debug hooks on")
    }

    private func debug(_ command: String) {
        let parts = command.components(separatedBy: "|")
        switch parts.first ?? "" {
        case "notch-open": notch?.open()
        case "notch-close": notch?.close()
        case "notch-close-hover": notch?.debugCloseIntoHover()
        case "notch-scroll" where parts.count >= 4:
            notch?.debugScroll(dx: Int32(parts[1]) ?? 0, dy: Int32(parts[2]) ?? 0, count: Int(parts[3]) ?? 1)
        case "clipboard": clipboardPanel?.show()
        case "clipboard-cmd":
            clipboardPanel?.show()
            clipboardPanel?.debugCommandHeld(true)
        case "settings": settingsWindow?.show(tab: parts.count > 1 ? SettingsTab.allCases.first { "\($0)" == parts[1] } : nil)
        case "onboarding" where parts.count >= 2:
            if let page = OnboardingPage.allCases.first(where: { "\($0)" == parts[1] }) { onboarding?.debugShow(page) }
        case "timebox" where parts.count >= 2:
            calendar.debugTimebox(parts[1])
            notch?.timeboxChanged()
        case "toast": Toast.shared.done(Outcome(title: "Converted", detail: "Holiday photo.png", files: [URL(fileURLWithPath: NSHomeDirectory())]))
        case "field" where parts.count >= 3:
            let urls = parts.dropFirst(3).map { URL(fileURLWithPath: $0) }
            dropField?.debugShow(urls: urls, expanded: parts[1] == "expanded", target: parts[2] == "-" ? nil : parts[2])
        case "run" where parts.count >= 3:
            let files = DraggedFiles(parts.dropFirst(2).map { URL(fileURLWithPath: $0) })
            let content = FieldContent.make(for: files, settings: settings)
            if let item = (content.main + content.groups.flatMap { $0 }).first(where: { $0.id == parts[1] }) {
                ToolRunner.perform(item.action, files: files, shelf: shelf)
            } else {
                Log.app.debug("debug: no tile \(parts[1], privacy: .public) for these files")
            }
        case "snap" where parts.count >= 2:
            // Renders the visible panels into PNGs, also while the display sleeps.
            for (index, window) in NSApp.windows.enumerated() where window.isVisible {
                guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                let url = URL(fileURLWithPath: parts[1]).appendingPathComponent("\(type(of: window))-\(index).png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
                // Whole scroll content too (Settings), not just the visible part.
                for (n, scroll) in Self.scrollViews(in: view).enumerated() {
                    guard let document = scroll.documentView,
                          let full = document.bitmapImageRepForCachingDisplay(in: document.bounds) else { continue }
                    document.cacheDisplay(in: document.bounds, to: full)
                    try? full.representation(using: .png, properties: [:])?.write(to: url.deletingPathExtension().appendingPathExtension("scroll\(n).png"))
                }
            }
        case "render-clipboard" where parts.count >= 2:
            clipboardPanel?.debugRender(to: URL(fileURLWithPath: parts[1]))
        case "hide":
            ToolWindows.closeAll()
            settingsWindow?.close()
            onboarding?.debugClose()
            dropField?.debugHide()
            clipboardPanel?.hide()
            notch?.close()
        default:
            Log.app.debug("debug: unknown command \(command, privacy: .public)")
        }
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
    }

    // MARK: - Menu bar

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "OpenSwissknife")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    /// Just the essentials; everything else lives in the notch and the settings.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if settings.clipboardEnabled {
            add(menu, "Open clipboard", #selector(openClipboard), shortcut: settings.clipboardShortcut ?? .clipboardDefault)
            add(menu, "Open shelf", #selector(openShelf), shortcut: settings.shelfShortcut)
            menu.addItem(.separator())
        }
        add(menu, "Settings …", #selector(openSettings), key: ",")
        add(menu, "Bye! (Quit)", #selector(NSApplication.terminate(_:)), key: "q", target: NSApp)
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "", target: AnyObject? = nil) {
        menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = target ?? self
    }

    /// Shows a global shortcut right-aligned, like a normal menu shortcut.
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, shortcut: Shortcut?) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        guard let shortcut, let character = KeyboardLayout.character(for: shortcut.keyCode)?.lowercased() else { return }
        item.keyEquivalent = character
        var mask: NSEvent.ModifierFlags = []
        if shortcut.modifiers & UInt32(cmdKey) != 0 { mask.insert(.command) }
        if shortcut.modifiers & UInt32(shiftKey) != 0 { mask.insert(.shift) }
        if shortcut.modifiers & UInt32(optionKey) != 0 { mask.insert(.option) }
        if shortcut.modifiers & UInt32(controlKey) != 0 { mask.insert(.control) }
        item.keyEquivalentModifierMask = mask
    }

    @objc private func openClipboard() { clipboardPanel?.show(board: .history) }
    @objc private func openShelf() { clipboardPanel?.show(board: .shelf) }
    @objc private func openSettings() { settingsWindow?.show() }
}
