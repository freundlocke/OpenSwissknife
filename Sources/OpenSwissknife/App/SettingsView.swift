import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: Settings
    private let calendar: CalendarService
    private let pomodoro: PomodoroTimer
    private let replayTour: () -> Void
    private let replayIntro: () -> Void
    private var window: GlassWindow?

    init(
        settings: Settings, calendar: CalendarService, pomodoro: PomodoroTimer,
        replayTour: @escaping () -> Void, replayIntro: @escaping () -> Void
    ) {
        self.settings = settings
        self.calendar = calendar
        self.pomodoro = pomodoro
        self.replayTour = replayTour
        self.replayIntro = replayIntro
    }

    func show() {
        if window == nil {
            let window = GlassWindow(size: NSSize(width: 620, height: 700), title: "Settings") {
                SettingsView(
                    settings: settings, calendar: calendar, pomodoro: pomodoro,
                    replayTour: { [weak self] in
                        self?.window?.close()
                        self?.replayTour()
                    },
                    replayIntro: { [weak self] in
                        self?.window?.close()
                        self?.replayIntro()
                    }
                )
            }
            window.delegate = self
            self.window = window
        }
        window?.present()
    }

    func close() {
        window?.close()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        calendar.refreshStatus()
        Task { await calendar.reload() }
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

struct SettingsView: View {
    @Bindable var settings: Settings
    let calendar: CalendarService
    let pomodoro: PomodoroTimer
    let replayTour: () -> Void
    let replayIntro: () -> Void

    @State private var launchAtLogin = false
    @State private var copied = false
    @State private var timeboxFailed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                Text("Settings")
                    .font(.system(size: 34, weight: .medium))
                    .tracking(-1)
                    .padding(.bottom, 12)

                section("General")
                Tile {
                    SwitchRow(title: "Launch at login", detail: "So everything's there when you need it.", isOn: $launchAtLogin)
                }
                Tile {
                    HStack {
                        label("Tour & intro", "Wanna see it all again? Or just the intro, for the vibes.")
                        Spacer()
                        Button("Intro", action: replayIntro).buttonStyle(.pill)
                        Button("Tour", action: replayTour).buttonStyle(.pill)
                    }
                }

                section("Look")
                AccentTile()

                section("Shortcuts")
                Tile {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            label("Clipboard", "Opens your clipboard history from anywhere.")
                            Spacer()
                            ShortcutRecorder(shortcut: $settings.clipboardShortcut, fallback: .clipboardDefault, settings: settings)
                        }
                        HStack {
                            label("Shelf", "Jumps straight to the files on your shelf.")
                            Spacer()
                            ShortcutRecorder(shortcut: $settings.shelfShortcut, fallback: nil, settings: settings)
                        }
                    }
                }

                section("Notch")
                Tile {
                    HStack {
                        label("Close after", "How long the open notch waits once your pointer has left.")
                        Spacer()
                        Picker("", selection: $settings.notchCloseDelay) {
                            ForEach(Settings.closeDelays, id: \.self) { Text(Self.seconds($0)).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 230)
                    }
                }

                section("Calendar, Reminders & Timeboxes")
                PermissionRow(
                    symbol: "calendar", title: "Calendar", detail: "Your events, in your calendar colors",
                    status: calendar.eventStatus, settingsAnchor: "Privacy_Calendars"
                ) { Task { await calendar.requestEventAccess() } }
                PermissionRow(
                    symbol: "checklist", title: "Reminders", detail: "Due to-dos to tick off",
                    status: calendar.reminderStatus, settingsAnchor: "Privacy_Reminders"
                ) { Task { await calendar.requestReminderAccess() } }
                Tile {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("How timeboxes work").font(.system(size: 14, weight: .medium))
                        Text("A timebox is a date with yourself: an event in your “Timebox” calendar. Start one right in the notch – hover a reminder under Today and hit the timer – or plan blocks in Calendar, also on your iPhone. While one runs, the notch opens on a focus view with the time left, ✓ and +15. Swipe sideways with two fingers for everything else.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Tile {
                    HStack {
                        label("Timebox calendar", timeboxFailed
                              ? "Didn't work – create it in Calendar and name it “Timebox”."
                              : "Its color is the color of your timeboxes.")
                        Spacer()
                        if calendar.hasTimeboxCalendar {
                            DonePill(text: "All set")
                        } else {
                            Button("Create") { timeboxFailed = !calendar.createTimeboxCalendar() }
                                .buttonStyle(.pill)
                                .disabled(!calendar.hasEventAccess)
                        }
                    }
                }

                section("Pomodoro")
                PomodoroSettingsView(pomodoro: pomodoro)
                Tile {
                    SwitchRow(title: "Start with timeboxes", detail: "A timebox kicks off a Pomodoro and its end stops it.", isOn: $settings.pomodoroFollowsTimebox)
                }

                section("Drop field")
                Tile {
                    HStack {
                        label("Which key summons it?", "Hold it while you drag a file – the field opens under your cursor.")
                        Spacer()
                        Picker("", selection: $settings.fieldKey) {
                            ForEach(FieldKey.allCases) { Text($0.symbol).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 170)
                    }
                }

                section("Advanced")
                Text("Extra tools behind the › on the right of the drop field. Only the ones that fit what you drag show up: image tools for images, video tools for videos and so on.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 6)
                ForEach(ToolGroup.allCases) { group in
                    AdvancedGroupTile(group: group, settings: settings)
                }

                section("Exceptions")
                AppListTile(
                    title: "The clipboard forgets everything here",
                    detail: "Password managers are already in. Better safe than sorry.",
                    bundleIDs: $settings.excludedClipboardApps
                )
                AppListTile(
                    title: "No drop field in these apps",
                    detail: "For apps where you drag with \(settings.fieldKey.symbol) all the time.",
                    bundleIDs: $settings.excludedDragApps
                )

                section("Make it yours")
                Tile(padding: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Remix the app with AI").font(.system(size: 15, weight: .medium))
                        Text("Copy the prompt, paste it into Claude Code (or any AI coding tool) and it sets everything up, then asks you what to change – as multiple choice. No Swift needed.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        PromptBox(copied: $copied)
                    }
                }

                section("About")
                Tile(padding: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("OpenSwissknife \(AppInfo.version)").font(.system(size: 15, weight: .medium))
                        Text("Open source under GPL-3.0. Grab the code and build your own version – with AI it's quicker than you think.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Still early days, so things can break now and then – keep backups of important files. Provided as is, without any warranty. Details in the README.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button("Open GitHub") { NSWorkspace.shared.open(AppInfo.repoURL) }.buttonStyle(.pill)
                            Button("Report a bug") { NSWorkspace.shared.open(AppInfo.repoURL.appendingPathComponent("issues")) }.buttonStyle(.pill)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, GlassWindow.chromeHeight)
            .padding(.bottom, 24)
        }
        .onAppear { launchAtLogin = settings.launchAtLogin }
        .onChange(of: launchAtLogin) { _, on in settings.launchAtLogin = on }
    }

    static func seconds(_ value: Double) -> String {
        value < 1 ? "\(value.formatted(.number.precision(.fractionLength(1)))) s" : "\(Int(value)) s"
    }

    private func section(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .medium))
            .tracking(1.2)
            .foregroundStyle(Theme.textSecondary)
            .padding(.top, 16)
            .padding(.bottom, 4)
    }

    private func label(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14, weight: .medium))
            Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One group of advanced drop-field tools: a switch per tool, two columns.
private struct AdvancedGroupTile: View {
    let group: ToolGroup
    let settings: Settings

    var body: some View {
        let tools = group.tools
        let on = tools.filter(settings.isEnabled).count
        Tile {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: group.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 30, height: 30)
                        .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(group.title).font(.system(size: 14, weight: .medium))
                        Text("\(on) of \(tools.count) on")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .contentTransition(.numericText())
                    }
                    Spacer()
                    Button(on == tools.count ? "All off" : "All on") {
                        let enable = on < tools.count
                        withAnimation(.snappy(duration: 0.2)) { tools.forEach { settings.setEnabled($0, enable) } }
                    }
                    .buttonStyle(.pill)
                }
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 12) {
                    ForEach(Array(stride(from: 0, to: tools.count, by: 2)), id: \.self) { index in
                        GridRow(alignment: .top) {
                            toolSwitch(tools[index])
                            if index + 1 < tools.count {
                                toolSwitch(tools[index + 1])
                            } else {
                                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            }
                        }
                    }
                }
            }
        }
    }

    private func toolSwitch(_ tool: DropTool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: tool.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(tool.title).font(.system(size: 13, weight: .medium))
                Text(tool.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(tool.title, isOn: Binding(get: { settings.isEnabled(tool) }, set: { settings.setEnabled(tool, $0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Editable list of apps, stored as bundle identifiers.
private struct AppListTile: View {
    let title: String
    let detail: String
    @Binding var bundleIDs: [String]

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 14, weight: .medium))
                        Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button("Add app", action: addApp).buttonStyle(.pill)
                }
                if bundleIDs.isEmpty {
                    Text("None yet.").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(bundleIDs, id: \.self) { id in
                        HStack(spacing: 8) {
                            Image(nsImage: icon(for: id)).resizable().frame(width: 20, height: 20)
                            Text(name(for: id)).font(.system(size: 13))
                            Spacer()
                            Button {
                                bundleIDs.removeAll { $0 == id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !bundleIDs.contains(id) { bundleIDs.append(id) }
        }
    }

    private func appURL(_ id: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }

    private func name(for id: String) -> String {
        appURL(id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id
    }

    private func icon(for id: String) -> NSImage {
        appURL(id).map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
    }
}

/// Accent colour: a few picks plus any colour you like.
private struct AccentTile: View {
    var body: some View {
        let accent = Accent.shared
        Tile {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Accent color").font(.system(size: 14, weight: .medium))
                    Text("Highlights, switches, done ticks – and your timeboxes until their calendar has its own color.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                HStack(spacing: 8) {
                    ForEach(Accent.presets, id: \.hex) { preset in
                        let selected = accent.hex == preset.hex
                        Circle()
                            .fill(Color(nsColor: NSColor(hex: preset.hex)))
                            .frame(width: 22, height: 22)
                            .padding(3)
                            .overlay(Circle().strokeBorder(Theme.text.opacity(selected ? 0.9 : 0), lineWidth: 2))
                            .contentShape(Circle())
                            .onTapGesture { withAnimation(.snappy(duration: 0.2)) { accent.hex = preset.hex } }
                            .help(preset.name)
                    }
                    ColorPicker("Custom", selection: Binding(
                        get: { Color(nsColor: accent.color) },
                        set: { accent.hex = NSColor($0).hexValue }
                    ), supportsOpacity: false)
                    .labelsHidden()
                    .help("Pick your own")
                }
            }
        }
    }
}

/// The ready-to-go AI prompt, scrollable, with a copy button.
struct PromptBox: View {
    @Binding var copied: Bool
    var height: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                Text(AppInfo.aiPrompt)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(height: height)
            .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous))
            HStack {
                Button(copied ? "Copied ✓ – now paste it into your AI" : "Copy prompt") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AppInfo.aiPrompt, forType: .string)
                    withAnimation(.snappy(duration: 0.2)) { copied = true }
                    Haptics.tap()
                }
                .buttonStyle(.pillProminent)
                Button("Open GitHub") { NSWorkspace.shared.open(AppInfo.repoURL) }.buttonStyle(.pill)
            }
        }
    }
}

/// Click, then press the new combo. Esc cancels; the x goes back to the default (or off).
private struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    /// Shown (and used) while nothing is recorded; nil = off.
    let fallback: Shortcut?
    let settings: Settings
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(action: { recording ? stop() : start() }) {
                Text(recording ? "Press keys …" : (shortcut ?? fallback)?.display ?? "Record")
                    .frame(minWidth: 84)
            }
            .buttonStyle(.pill)
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusBlock)
                    .strokeBorder(Theme.accentColor, lineWidth: recording ? 2 : 0)
            }
            if shortcut != nil {
                Button { shortcut = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .help(fallback == nil ? "Remove" : "Back to \(fallback?.display ?? "")")
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        settings.recordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let code = event.keyCode
            let flags = event.modifierFlags
            MainActor.assumeIsolated {
                if code == 53 { return stop() } // Esc
                if let new = Shortcut(event: code, flags: flags) {
                    shortcut = new
                    stop()
                } else {
                    NSSound.beep() // needs ⌘, ⌃ or ⌥
                }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        if settings.recordingShortcut { settings.recordingShortcut = false }
    }
}
