import AppKit
import Observation
import ServiceManagement

/// Key held while dragging a file to call the drop field. ⌥ is out: in Finder it means "copy".
enum FieldKey: String, CaseIterable, Identifiable {
    case either, control, shift

    var id: Self { self }

    /// Short label for pickers.
    var symbol: String {
        switch self {
        case .either: "⌃ or ⇧"
        case .control: "⌃"
        case .shift: "⇧"
        }
    }

    /// Used in sentences ("hold ⌃ or ⇧").
    var keyName: String {
        switch self {
        case .either: "⌃ or ⇧"
        case .control: "⌃ (Control)"
        case .shift: "⇧ (Shift)"
        }
    }

    func isHeld(in flags: NSEvent.ModifierFlags) -> Bool {
        switch self {
        case .either: flags.contains(.control) || flags.contains(.shift)
        case .control: flags.contains(.control)
        case .shift: flags.contains(.shift)
        }
    }
}

/// User settings, saved in UserDefaults on every change.
@MainActor
@Observable
final class Settings {
    @ObservationIgnored private let defaults = UserDefaults.standard

    static let defaultExcludedClipboardApps = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
    ]

    /// Nothing copied in these apps is recorded.
    var excludedClipboardApps: [String] {
        didSet { defaults.set(excludedClipboardApps, forKey: "excludedClipboardApps") }
    }

    /// The drop field never appears while one of these apps is frontmost.
    var excludedDragApps: [String] {
        didSet { defaults.set(excludedDragApps, forKey: "excludedDragApps") }
    }

    /// Stored under its old name, from when the drop field was a ring.
    var fieldKey: FieldKey {
        didSet { defaults.set(fieldKey.rawValue, forKey: "ringModifier") }
    }

    /// Advanced drop-field tools that are switched off. Stored as the switched-off ones,
    /// so tools added in an update start out on.
    var disabledTools: Set<String> {
        didSet { defaults.set(disabledTools.sorted(), forKey: "disabledTools") }
    }

    func isEnabled(_ tool: DropTool) -> Bool { !disabledTools.contains(tool.rawValue) }

    func setEnabled(_ tool: DropTool, _ on: Bool) {
        if on { disabledTools.remove(tool.rawValue) } else { disabledTools.insert(tool.rawValue) }
    }

    var onboardingDone: Bool {
        didSet { defaults.set(onboardingDone, forKey: "onboardingDone") }
    }

    /// The big tiles of the drop field, row by row.
    var fieldArrangement: FieldArrangement {
        didSet { defaults.set(fieldArrangement.raw, forKey: "fieldRows") }
    }

    /// The three tools can be switched off one by one (Settings, at the top of each tab).
    var notchEnabled: Bool {
        didSet { defaults.set(notchEnabled, forKey: "notchEnabled"); onToolsChange?() }
    }

    var clipboardEnabled: Bool {
        didSet { defaults.set(clipboardEnabled, forKey: "clipboardEnabled"); onToolsChange?() }
    }

    var fieldEnabled: Bool {
        didSet { defaults.set(fieldEnabled, forKey: "fieldEnabled"); onToolsChange?() }
    }

    /// Seconds the open notch waits after the pointer left before it closes.
    var notchCloseDelay: Double {
        didSet { defaults.set(notchCloseDelay, forKey: "notchCloseDelay") }
    }

    static let closeDelays: [Double] = [0.2, 0.5, 1, 2, 4]

    /// A running timebox starts the Pomodoro, and its end stops it.
    var pomodoroFollowsTimebox: Bool {
        didSet { defaults.set(pomodoroFollowsTimebox, forKey: "pomodoroFollowsTimebox") }
    }

    /// nil = ⌘⇧Y (Y looked up in the current layout).
    var clipboardShortcut: Shortcut? {
        didSet {
            defaults.set(clipboardShortcut?.dictionary, forKey: "clipboardShortcut")
            onShortcutsChange?()
        }
    }

    /// Opens the popup on the Shelf tab. Off until the user records one.
    var shelfShortcut: Shortcut? {
        didSet {
            defaults.set(shelfShortcut?.dictionary, forKey: "shelfShortcut")
            onShortcutsChange?()
        }
    }

    /// Opens and closes the notch from the keyboard. Off until the user records one.
    var notchShortcut: Shortcut? {
        didSet {
            defaults.set(notchShortcut?.dictionary, forKey: "notchShortcut")
            onShortcutsChange?()
        }
    }

    /// While a shortcut is being recorded the global ones are off, so pressing an
    /// existing combo records it instead of firing it.
    var recordingShortcut = false {
        didSet { onShortcutsChange?() }
    }

    @ObservationIgnored var onShortcutsChange: (() -> Void)?
    @ObservationIgnored var onToolsChange: (() -> Void)?

    init() {
        excludedClipboardApps = defaults.stringArray(forKey: "excludedClipboardApps") ?? Self.defaultExcludedClipboardApps
        excludedDragApps = defaults.stringArray(forKey: "excludedDragApps") ?? []
        // Old values ("option") fall back to the new default.
        fieldKey = FieldKey(rawValue: defaults.string(forKey: "ringModifier") ?? "") ?? .either
        disabledTools = Set(defaults.stringArray(forKey: "disabledTools") ?? [])
        onboardingDone = defaults.bool(forKey: "onboardingDone")
        notchCloseDelay = defaults.object(forKey: "notchCloseDelay") as? Double ?? 0.5
        // New keys: everything stays on for people who update.
        notchEnabled = defaults.object(forKey: "notchEnabled") as? Bool ?? true
        clipboardEnabled = defaults.object(forKey: "clipboardEnabled") as? Bool ?? true
        fieldEnabled = defaults.object(forKey: "fieldEnabled") as? Bool ?? true
        pomodoroFollowsTimebox = defaults.object(forKey: "pomodoroFollowsTimebox") as? Bool ?? true
        clipboardShortcut = Shortcut(dictionary: defaults.dictionary(forKey: "clipboardShortcut"))
        shelfShortcut = Shortcut(dictionary: defaults.dictionary(forKey: "shelfShortcut"))
        notchShortcut = Shortcut(dictionary: defaults.dictionary(forKey: "notchShortcut"))
        // 1.1.0 stored exactly four slots under "fieldSlots"; they become two rows of two.
        fieldArrangement = FieldArrangement(
            stored: defaults.array(forKey: "fieldRows") as? [[String]],
            legacy: defaults.stringArray(forKey: "fieldSlots")
        )
        if defaults.object(forKey: "fieldSlots") != nil {
            defaults.set(fieldArrangement.raw, forKey: "fieldRows")
            defaults.removeObject(forKey: "fieldSlots")
        }
    }

    /// Login item via SMAppService. The system owns this state, so it is read live.
    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Login item: \(error.localizedDescription)")
            }
        }
    }
}

/// Links and version shown in onboarding and settings.
enum AppInfo {
    static let repoURL = URL(string: "https://github.com/freundlocke/OpenSwissknife")!
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// Ready-to-go prompt for remixing the app with an AI coding tool: paste it and the AI
    /// sets things up, then interviews you with multiple-choice questions.
    static var aiPrompt: String {
        """
        Help me customize OpenSwissknife, an open-source macOS menu bar app (drop field for dragged files, clipboard history, notch with calendar, reminders and Pomodoro). Code: \(repoURL.absoluteString)

        1. Setup: If the repo isn't in the current folder yet, clone it. Read CLAUDE.md first – it has the build commands, the hard rules (no new permissions, no ticking timers, energy first) and the design language. Check that the Xcode Command Line Tools are installed (`xcode-select -p`); if not, tell me how to get them.
        2. Interview me before you write any code. Ask one question at a time, always as multiple choice: use your multiple-choice / question widget if you have one, otherwise a numbered list with an "Other" option. Start with: which part do I want to change? (Drop field · Clipboard · Notch · Pomodoro & timeboxes · Look & feel · Something new). Then ask 2–4 follow-ups to pin down what exactly should happen, how it should look and feel, and where it lives. Suggest sensible options and mark the one you'd recommend.
        3. Sum up the plan in 3–5 short bullets and wait for my OK.
        4. Build it the way CLAUDE.md describes, then run `make install`, so the new version starts right away. Tell me in one or two sentences how to try it.
        5. Ask whether I want to tweak anything – again as multiple choice.

        Keep it short and friendly, and answer in the language I write in.
        """
    }
}
