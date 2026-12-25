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
    private let clearClipboard: () -> Void
    private var window: GlassWindow?

    init(
        settings: Settings, calendar: CalendarService, pomodoro: PomodoroTimer,
        replayTour: @escaping () -> Void, replayIntro: @escaping () -> Void, clearClipboard: @escaping () -> Void
    ) {
        self.settings = settings
        self.calendar = calendar
        self.pomodoro = pomodoro
        self.replayTour = replayTour
        self.replayIntro = replayIntro
        self.clearClipboard = clearClipboard
    }

    /// `tab` opens a fresh window on that tab; nil keeps an open window as it is.
    /// Debug: the Advanced editor as a PNG (it sits too far down for a window snapshot).
    static func debugRenderAdvanced(settings: Settings, to url: URL) {
        let renderer = ImageRenderer(content: AdvancedEditor(settings: settings)
            .frame(width: 572)
            .padding(24)
            .background(Color(white: 0.11))
            .environment(\.colorScheme, .dark))
        renderer.scale = 2
        guard let image = renderer.cgImage else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    func show(tab: SettingsTab? = nil) {
        if tab != nil { window?.close() }
        if window == nil {
            let window = GlassWindow(size: NSSize(width: 620, height: 700), title: "Settings") {
                SettingsView(
                    settings: settings, calendar: calendar, pomodoro: pomodoro, initialTab: tab ?? .general,
                    replayTour: { [weak self] in
                        self?.window?.close()
                        self?.replayTour()
                    },
                    replayIntro: { [weak self] in
                        self?.window?.close()
                        self?.replayIntro()
                    },
                    clearClipboard: clearClipboard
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

/// The four tabs: one for the app as a whole, one per tool.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case notch = "Notch"
    case clipboard = "Clipboard"
    case field = "Drop field"

    var id: Self { self }

    var tool: ToolIcon.Tool? {
        switch self {
        case .general: nil
        case .notch: .notch
        case .clipboard: .clipboard
        case .field: .field
        }
    }
}

struct SettingsView: View {
    @Bindable var settings: Settings
    let calendar: CalendarService
    let pomodoro: PomodoroTimer
    let replayTour: () -> Void
    let replayIntro: () -> Void
    let clearClipboard: () -> Void

    @State private var tab: SettingsTab
    @State private var cleared = false
    @State private var launchAtLogin = false
    @State private var copied = false
    @State private var timeboxFailed = false
    @Namespace private var tabs

    init(
        settings: Settings, calendar: CalendarService, pomodoro: PomodoroTimer, initialTab: SettingsTab = .general,
        replayTour: @escaping () -> Void, replayIntro: @escaping () -> Void, clearClipboard: @escaping () -> Void
    ) {
        self.settings = settings
        self.calendar = calendar
        self.pomodoro = pomodoro
        self.replayTour = replayTour
        self.replayIntro = replayIntro
        self.clearClipboard = clearClipboard
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Settings")
                    .font(.system(size: 34, weight: .medium))
                    .tracking(-1)
                tabBar
            }
            .padding(.horizontal, 24)
            .padding(.top, GlassWindow.chromeHeight)
            .padding(.bottom, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    switch tab {
                    case .general: general
                    case .notch: notch
                    case .clipboard: clipboard
                    case .field: field
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(tab) // every tab starts at the top
        }
        .onAppear { launchAtLogin = settings.launchAtLogin }
        .onChange(of: launchAtLogin) { _, on in settings.launchAtLogin = on }
    }

    // MARK: Tab bar

    /// Segments 4 pt inside the bar, so their corners are 4 pt tighter (like the clipboard's).
    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(SettingsTab.allCases) { item in
                let selected = item == tab
                let off = item.tool.map { !settings.isOn($0) } ?? false
                HStack(spacing: 7) {
                    if let tool = item.tool {
                        ToolIcon(tool: tool, size: 20).opacity(off ? 0.4 : 1)
                    } else {
                        Image(systemName: "gearshape")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 20, height: 20)
                    }
                    Text(item.rawValue).font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .opacity(off ? 0.55 : 1)
                    if let tool = item.tool {
                        Spacer(minLength: 0)
                        Toggle(item.rawValue, isOn: isOn(tool))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .help(off ? "Switch it on" : "Switch it off")
                    }
                }
                .padding(.horizontal, 10)
                // The tools share what General leaves: they need room for their switch.
                .frame(maxWidth: item.tool == nil ? nil : .infinity)
                .frame(height: 36)
                .foregroundStyle(selected ? Theme.onSelection : Theme.text)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: Theme.radiusSegment, style: .continuous)
                            .fill(Theme.selection)
                            .matchedGeometryEffect(id: "tab", in: tabs)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.snappy(duration: 0.25)) { tab = item } }
            }
        }
        .padding(4)
        .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusTile, style: .continuous))
    }

    private func isOn(_ tool: ToolIcon.Tool) -> Binding<Bool> {
        Binding { settings.isOn(tool) } set: { on in
            withAnimation(.snappy(duration: 0.2)) { settings.setOn(tool, on) }
        }
    }

    /// First thing on a switched-off tool's tab.
    @ViewBuilder private func offNote(_ tool: ToolIcon.Tool, _ detail: String) -> some View {
        if !settings.isOn(tool) {
            Tile {
                HStack {
                    label("Taking a nap", detail)
                    Spacer(minLength: 12)
                    Button("Wake it up") { isOn(tool).wrappedValue = true }.buttonStyle(.pillProminent)
                }
            }
            .padding(.top, 16)
        }
    }

    // MARK: General

    @ViewBuilder private var general: some View {
        section("App")
        Tile {
            SwitchRow(title: "Launch at login", detail: "So everything's there when you need it.", isOn: $launchAtLogin)
        }
        Tile {
            HStack {
                label("Tour & intro", "Wanna see it all again? Or just the intro, for the vibes.")
                Spacer(minLength: 12)
                Button("Intro", action: replayIntro).buttonStyle(.pill)
                Button("Tour", action: replayTour).buttonStyle(.pill)
            }
        }

        section("Look")
        AccentTile()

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

    // MARK: Notch

    @ViewBuilder private var notch: some View {
        offNote(.notch, "The notch is off: no agenda, no timeboxes, no Pomodoro.")
        section("Notch")
        Tile {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    label("Shortcut", "Opens and closes the notch from anywhere.")
                    Spacer(minLength: 12)
                    ShortcutRecorder(shortcut: $settings.notchShortcut, fallback: nil, settings: settings)
                }
                HStack {
                    label("Close after", "How long the open notch waits once your pointer has left.")
                    Spacer(minLength: 12)
                    PillPicker(selection: $settings.notchCloseDelay, options: Settings.closeDelays, label: Self.seconds)
                }
            }
        }

        section("To-dos")
        Tile {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    label("Which ones?", "Overdue ones always tag along. All brings the ones without a date, too.")
                    Spacer(minLength: 12)
                    PillPicker(selection: $settings.todoScope, options: TodoScope.allCases, label: \.label)
                }
                SwitchRow(
                    title: "Today's with a time, too", detail: "Off: they're only in the agenda.",
                    isOn: $settings.timedTodosInList
                )
            }
        }
        if !calendar.reminderLists.isEmpty {
            Tile {
                VStack(alignment: .leading, spacing: 10) {
                    label("Lists", "All of them, or just the ones you pick. Works right in the notch, too.")
                    ReminderListPicker(calendar: calendar)
                }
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
                Text("A timebox is a date with yourself: an event in your “Timebox” calendar. Start one right in the notch – hover a to-do and hit the timer – or plan blocks in Calendar, also on your iPhone. While one runs, the notch opens on a focus view with the time left, ✓ and +15. Swipe sideways with two fingers for everything else.")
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
                Spacer(minLength: 12)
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
    }

    // MARK: Clipboard

    @ViewBuilder private var clipboard: some View {
        offNote(.clipboard, "The clipboard is off: nothing gets recorded, and the Shelf tile leaves the drop field. What's saved stays.")
        section("Shortcuts")
        Tile {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    label("Clipboard", "Opens your clipboard history from anywhere.")
                    Spacer(minLength: 12)
                    ShortcutRecorder(shortcut: $settings.clipboardShortcut, fallback: .clipboardDefault, settings: settings)
                }
                HStack {
                    label("Shelf", "Jumps straight to the files on your shelf.")
                    Spacer(minLength: 12)
                    ShortcutRecorder(shortcut: $settings.shelfShortcut, fallback: nil, settings: settings)
                }
            }
        }

        section("History")
        Tile {
            SwitchRow(
                title: "Keep it after a restart",
                detail: "History (7 days) and shelf (24 hours) are saved on this Mac, only for you. Off: gone when you quit.",
                isOn: $settings.keepClipboardHistory
            )
        }
        Tile {
            HStack {
                label("Clear history", cleared ? "Poof – all gone. Fresh start!" : "Forgets everything you copied, here and on disk.")
                Spacer(minLength: 12)
                Button("Clear") {
                    clearClipboard()
                    withAnimation(.snappy(duration: 0.2)) { cleared = true }
                    Haptics.tap()
                }
                .buttonStyle(.pill)
            }
        }

        section("Exceptions")
        AppListTile(
            title: "The clipboard forgets everything here",
            detail: "Password managers are already in. Better safe than sorry.",
            bundleIDs: $settings.excludedClipboardApps
        )
    }

    // MARK: Drop field

    @ViewBuilder private var field: some View {
        offNote(.field, "The drop field is off: drag away, nothing pops up.")
        section("Drop field")
        Tile {
            HStack {
                label("Which key summons it?", "Hold it while you drag a file – the field opens under your cursor.")
                Spacer(minLength: 12)
                PillPicker(selection: $settings.fieldKey, options: FieldKey.allCases, label: \.symbol)
            }
        }

        section("Layout")
        FieldLayoutEditor(settings: settings)

        section("Advanced")
        AdvancedEditor(settings: settings)

        section("Exceptions")
        AppListTile(
            title: "No drop field in these apps",
            detail: "For apps where you drag with \(settings.fieldKey.symbol) all the time.",
            bundleIDs: $settings.excludedDragApps
        )
    }

    // MARK: Parts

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

/// The drop field's big tiles, as a small copy of the real thing. Drag functions from the
/// list onto the field and back off it; a lone function gets its whole row, and dropping
/// one beside it splits the row again.
private struct FieldLayoutEditor: View {
    @Bindable var settings: Settings
    @State private var target: Target?
    @State private var hovered: FieldSlot?

    private enum Target: Hashable {
        case tile(row: Int, index: Int)
        case side(row: Int, side: FieldArrangement.Side)
        case palette
    }

    private static let tile = FieldLayout.tile
    private static let gap = Theme.gap
    private static let gridWidth = tile.width * 2 + gap
    private static let center = CGPoint(x: gridWidth / 2, y: tile.height + gap / 2)

    private var arrangement: FieldArrangement { settings.fieldArrangement }

    var body: some View {
        Tile(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("What sits where").font(.system(size: 14, weight: .medium))
                        Text("Drag functions onto the field and back off. Two share a row, a lone one gets the whole row. Clicking one in the list works too.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    if arrangement != .standard {
                        Button("Reset") { change { $0 = .standard } }
                            .buttonStyle(.pill)
                            .transition(.opacity)
                    }
                }
                HStack(alignment: .center, spacing: 16) {
                    preview
                    palette
                }
            }
        }
    }

    // MARK: Field

    /// Two rows around the centre circle, on a darker plate like the field's glass.
    private var preview: some View {
        VStack(spacing: Self.gap) {
            row(0)
            row(1)
        }
        .overlay {
            ZStack {
                Circle().strokeBorder(Theme.textSecondary.opacity(0.3), lineWidth: 1.5)
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(width: FieldLayout.hole * 2, height: FieldLayout.hole * 2)
            .allowsHitTesting(false)
        }
        .padding(Theme.inset)
        .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusOuter, style: .continuous))
    }

    @ViewBuilder private func row(_ r: Int) -> some View {
        let items = arrangement.rows[r]
        Group {
            switch items.count {
            case 2:
                HStack(spacing: Self.gap) {
                    ForEach(Array(items.enumerated()), id: \.element) { index, slot in
                        pairTile(row: r, index: index, slot: slot)
                    }
                }
            case 1:
                loneTile(row: r, slot: items[0])
            default:
                emptyRow(r)
            }
        }
        .frame(width: Self.gridWidth, height: Self.tile.height)
    }

    /// One of two in a row: a function dropped here replaces it (or swaps with it).
    private func pairTile(row r: Int, index: Int, slot: FieldSlot) -> some View {
        face(slot, rect: rect(row: r, column: index), row: r, column: index, highlighted: target == .tile(row: r, index: index))
            .contentShape(Rectangle())
            .draggable(slot.rawValue) { chip(slot) }
            .dropDestination(for: String.self) { items, _ in
                guard let dropped = Self.slot(in: items) else { return false }
                change { $0.replace(row: r, index: index, with: dropped) }
                return true
            } isTargeted: { track(.tile(row: r, index: index), $0) }
            .overlay(alignment: .topTrailing) { removeButton(slot) }
            .onHover { hover(slot, $0) }
    }

    /// Alone in its row: a function dropped on its left or right half lands on that side.
    /// While one hovers there, the row already shows the split.
    private func loneTile(row r: Int, slot: FieldSlot) -> some View {
        let side: FieldArrangement.Side? = switch target {
        case .side(row: r, side: let side): side
        default: nil
        }
        return ZStack {
            switch side {
            case .leading?:
                HStack(spacing: Self.gap) {
                    placeholder(rect(row: r, column: 0))
                    face(slot, rect: rect(row: r, column: 1), row: r, column: 1, highlighted: false)
                }
            case .trailing?:
                HStack(spacing: Self.gap) {
                    face(slot, rect: rect(row: r, column: 0), row: r, column: 0, highlighted: false)
                    placeholder(rect(row: r, column: 1))
                }
            case nil:
                face(slot, rect: rect(row: r, column: nil), row: r, column: nil, highlighted: false)
            }
        }
        .animation(.snappy(duration: 0.22), value: side)
        .overlay {
            HStack(spacing: 0) {
                sideZone(row: r, side: .leading, slot: slot)
                sideZone(row: r, side: .trailing, slot: slot)
            }
        }
        .overlay(alignment: .topTrailing) { removeButton(slot) }
        .onHover { hover(slot, $0) }
    }

    private func sideZone(row r: Int, side: FieldArrangement.Side, slot: FieldSlot) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .draggable(slot.rawValue) { chip(slot) }
            .dropDestination(for: String.self) { items, _ in
                guard let dropped = Self.slot(in: items), dropped != slot else { return false }
                change { $0.insert(dropped, row: r, side: side) }
                return true
            } isTargeted: { track(.side(row: r, side: side), $0) }
    }

    /// A bare row: dashed, waiting for a function.
    private func emptyRow(_ r: Int) -> some View {
        let wide = rect(row: r, column: nil)
        let targeted = target == .side(row: r, side: .trailing)
        return ZStack {
            if targeted {
                placeholder(wide)
            } else {
                shape(wide).stroke(Theme.textSecondary.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                Text("Drop here")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .offset(FieldLayout.contentOffset(row: r, column: nil))
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            guard let dropped = Self.slot(in: items) else { return false }
            change { $0.insert(dropped, row: r, side: .trailing) }
            return true
        } isTargeted: { track(.side(row: r, side: .trailing), $0) }
    }

    /// Icon over an uppercase label, like the field's tiles.
    private func face(_ slot: FieldSlot, rect: CGRect, row: Int, column: Int?, highlighted: Bool) -> some View {
        let accent = Theme.accent
        return VStack(spacing: 7) {
            Image(systemName: slot.symbol)
                .font(.system(size: 21, weight: .medium))
                .frame(height: 24)
            Text(slot.title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .opacity(highlighted ? 1 : 0.7)
        }
        .padding(.horizontal, 4)
        .offset(FieldLayout.contentOffset(row: row, column: column))
        .foregroundStyle(highlighted ? Theme.onSolid(accent) : Theme.text)
        .frame(width: rect.width, height: rect.height)
        .background(shape(rect).fill(highlighted ? Color(nsColor: accent) : Theme.tile))
        .scaleEffect(highlighted ? 1.04 : 1)
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: highlighted)
    }

    /// Where a dropped function will land.
    private func placeholder(_ rect: CGRect) -> some View {
        Image(systemName: "plus")
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(Theme.onSolid(Theme.accent))
            .frame(width: rect.width, height: rect.height)
            .background(shape(rect).fill(Theme.accentColor.opacity(0.85)))
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }

    @ViewBuilder private func removeButton(_ slot: FieldSlot) -> some View {
        if hovered == slot, target == nil, arrangement.canRemove {
            Button { change { $0.remove(slot) } } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.textInverse)
                    .frame(width: 18, height: 18)
                    .background(Theme.text, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(6)
            .help("Take it off the field")
            .transition(.opacity)
        }
    }

    // MARK: List

    /// Everything that can go on the field. Click to put it on or take it off; drop a tile
    /// here to take it off.
    private var palette: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(FieldSlot.allCases) { slot in
                let placed = arrangement.position(of: slot) != nil
                HStack(spacing: 8) {
                    Image(systemName: slot.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(slot.title).font(.system(size: 12, weight: .medium))
                        Text(slot.detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: placed ? "checkmark.circle.fill" : "plus.circle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(placed ? Theme.accentColor : Theme.textSecondary)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusBlock - 2, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { change { placed ? $0.remove(slot) : $0.add(slot) } }
                .draggable(slot.rawValue) { chip(slot) }
                .help(placed ? "On the field – click or drag it here to take it off" : "Click to add, or drag it onto the field")
            }
        }
        .padding(4)
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusBlock + 2, style: .continuous)
                .strokeBorder(Theme.accentColor, lineWidth: 2)
                .opacity(target == .palette ? 1 : 0)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let dropped = Self.slot(in: items), arrangement.position(of: dropped) != nil else { return false }
            change { $0.remove(dropped) }
            return true
        } isTargeted: { track(.palette, $0) }
        .frame(maxWidth: .infinity)
    }

    // MARK: Helpers

    private func change(_ edit: (inout FieldArrangement) -> Void) {
        var next = settings.fieldArrangement
        edit(&next)
        guard next != settings.fieldArrangement else { return }
        hovered = nil
        withAnimation(.snappy(duration: 0.28)) { settings.fieldArrangement = next }
        Haptics.tap()
    }

    private func track(_ zone: Target, _ inside: Bool) {
        if inside { target = zone } else if target == zone { target = nil }
    }

    private func hover(_ slot: FieldSlot, _ inside: Bool) {
        withAnimation(.easeOut(duration: 0.12)) {
            if inside { hovered = slot } else if hovered == slot { hovered = nil }
        }
    }

    private static func slot(in items: [String]) -> FieldSlot? {
        items.first.flatMap(FieldSlot.init(rawValue:))
    }

    /// In the editor's own grid: column nil is the whole row.
    private func rect(row: Int, column: Int?) -> CGRect {
        let y = row == 0 ? 0 : Self.tile.height + Self.gap
        guard let column else { return CGRect(x: 0, y: y, width: Self.gridWidth, height: Self.tile.height) }
        return CGRect(x: column == 0 ? 0 : Self.tile.width + Self.gap, y: y, width: Self.tile.width, height: Self.tile.height)
    }

    private func shape(_ rect: CGRect) -> MainTileShape {
        MainTileShape(rect: rect, center: Self.center, radius: Theme.radiusTile, knockout: FieldLayout.knockout)
    }

    private func chip(_ slot: FieldSlot) -> some View {
        Label(slot.title, systemImage: slot.symbol)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .foregroundStyle(Theme.onSolid(Theme.accent))
            .background(Theme.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// The tools behind the ›, laid out like the field shows them: a block of columns per
/// group, three tiles to a column, blocks left to right in the order of the list. Drag a
/// tile onto another to take its place, onto "Off" to switch it off and back to switch it
/// on; drag a group by its handle onto another to swap their places.
private struct AdvancedEditor: View {
    @Bindable var settings: Settings
    @State private var target: Target?
    @State private var hovered: DropTool?

    private enum Target: Hashable {
        case tool(DropTool), empty(ToolGroup), off(ToolGroup), group(ToolGroup)
    }

    private static let tile = FieldLayout.small
    private static let gap = Theme.gap
    private static let rows = FieldLayout.rows

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            HStack(alignment: .top) {
                Text("Extra tools behind the ›, first group closest to the grid. Only the ones that fit what you drag show up. Drag tiles to reorder, onto Off to switch them off – and groups by their handle.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                if settings.toolOrder != .standard || !settings.disabledTools.isEmpty {
                    Button("Reset") {
                        change {
                            settings.toolOrder = .standard
                            settings.disabledTools = []
                        }
                    }
                    .buttonStyle(.pill)
                    .help("Default order, everything on")
                    .transition(.opacity)
                }
            }
            .padding(.bottom, 4)
            ForEach(settings.toolOrder.groups) { group in
                groupTile(group)
            }
        }
    }

    // MARK: Group

    private func groupTile(_ group: ToolGroup) -> some View {
        let all = settings.toolOrder.tools(in: group)
        let on = all.filter(settings.isEnabled)
        let off = all.filter { !settings.isEnabled($0) }
        return Tile {
            VStack(alignment: .leading, spacing: 12) {
                header(group, on: on.count, total: all.count)
                HStack(alignment: .top, spacing: 14) {
                    columns(group, on)
                    offShelf(group, off)
                }
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusTile, style: .continuous)
                .strokeBorder(Theme.accentColor, lineWidth: 2)
                .opacity(target == .group(group) ? 1 : 0)
        }
    }

    /// The handle: drag it onto another group's header to swap places.
    private func header(_ group: ToolGroup, on: Int, total: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 14)
            Image(systemName: group.symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 30)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(group.title).font(.system(size: 14, weight: .medium))
                Text("\(on) of \(total) on")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .contentTransition(.numericText())
            }
            Spacer()
            Button(on == total ? "All off" : "All on") {
                let enable = on < total
                change { settings.toolOrder.tools(in: group).forEach { settings.setEnabled($0, enable) } }
            }
            .buttonStyle(.pill)
        }
        .contentShape(Rectangle())
        .draggable("group.\(group.rawValue)") {
            Label(group.title, systemImage: group.symbol).modifier(DragChip())
        }
        .dropDestination(for: String.self) { items, _ in
            guard case .group(let dropped)? = Self.payload(items), dropped != group else { return false }
            change { settings.toolOrder.place(dropped, at: group) }
            return true
        } isTargeted: { track(.group(group), $0) }
        .help("Drag the handle onto another group to swap places")
    }

    /// The switched-on tools, top to bottom, then the next column – as in the field.
    @ViewBuilder private func columns(_ group: ToolGroup, _ tools: [DropTool]) -> some View {
        if tools.isEmpty {
            let targeted = target == .empty(group)
            Text(targeted ? "Let go to switch it on" : "All off – drag tools here")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(targeted ? Theme.onSolid(Theme.accent) : Theme.textSecondary)
                .frame(width: Self.tile.width * 2 + Self.gap, height: Self.tile.height)
                .background {
                    RoundedRectangle(cornerRadius: FieldLayout.radiusSmall, style: .continuous)
                        .fill(targeted ? Theme.accentColor.opacity(0.85) : .clear)
                    RoundedRectangle(cornerRadius: FieldLayout.radiusSmall, style: .continuous)
                        .stroke(Theme.textSecondary.opacity(targeted ? 0 : 0.35), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                }
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { items, _ in
                    guard case .tool(let dropped)? = Self.payload(items), dropped.group == group else { return false }
                    change { settings.setEnabled(dropped, true) }
                    return true
                } isTargeted: { track(.empty(group), $0) }
        } else {
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(0..<((tools.count + Self.rows - 1) / Self.rows), id: \.self) { column in
                    VStack(spacing: Self.gap) {
                        ForEach(tools.dropFirst(column * Self.rows).prefix(Self.rows)) { tool in
                            toolTile(tool)
                        }
                    }
                }
            }
        }
    }

    /// Small field tile. A tool dropped on it takes its place.
    private func toolTile(_ tool: DropTool) -> some View {
        let highlighted = target == .tool(tool)
        let accent = Theme.accent
        let onBigTile = settings.fieldArrangement.all.contains { $0.tool == tool }
        return VStack(spacing: 4) {
            Image(systemName: tool.symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(height: 17)
            Text(tool.label.uppercased())
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.6)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .opacity(highlighted ? 1 : 0.7)
        }
        .padding(.horizontal, 4)
        .foregroundStyle(highlighted ? Theme.onSolid(accent) : Theme.text)
        .frame(width: Self.tile.width, height: Self.tile.height)
        .background(
            highlighted ? Color(nsColor: accent) : Theme.tile,
            in: RoundedRectangle(cornerRadius: FieldLayout.radiusSmall, style: .continuous)
        )
        .opacity(onBigTile ? 0.45 : 1)
        .scaleEffect(highlighted ? 1.04 : 1)
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: highlighted)
        .contentShape(Rectangle())
        .draggable("tool.\(tool.rawValue)") { Label(tool.title, systemImage: tool.symbol).modifier(DragChip()) }
        .dropDestination(for: String.self) { items, _ in
            guard case .tool(let dropped)? = Self.payload(items), dropped.group == tool.group, dropped != tool else { return false }
            change {
                settings.setEnabled(dropped, true)
                settings.toolOrder.place(dropped, at: tool)
            }
            return true
        } isTargeted: { track(.tool(tool), $0) }
        .overlay(alignment: .topTrailing) {
            if hovered == tool, target == nil {
                Button { change { settings.setEnabled(tool, false) } } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(Theme.textInverse)
                        .frame(width: 14, height: 14)
                        .background(Theme.text, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .help("Switch it off")
                .transition(.opacity)
            }
        }
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) {
                if inside { hovered = tool } else if hovered == tool { hovered = nil }
            }
        }
        .help(onBigTile ? "\(tool.detail) Sits on a big tile, so it doesn't show up behind the › too." : tool.detail)
    }

    /// Switched-off tools: click one (or drag it onto the tiles) to switch it on, drop a
    /// tile here to switch it off.
    private func offShelf(_ group: ToolGroup, _ tools: [DropTool]) -> some View {
        let targeted = target == .off(group)
        return VStack(alignment: .leading, spacing: 4) {
            Text("OFF")
                .font(.system(size: 10, weight: .medium))
                .tracking(1.1)
                .foregroundStyle(Theme.textSecondary)
                .padding(.leading, 4)
                .padding(.bottom, 2)
            if tools.isEmpty {
                Text(targeted ? "Let go to switch it off" : "Nothing – drag a tile here to switch it off")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            ForEach(tools) { tool in
                HStack(spacing: 7) {
                    Image(systemName: tool.symbol)
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 16)
                    Text(tool.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "plus.circle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusBlock - 2, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { change { settings.setEnabled(tool, true) } }
                .draggable("tool.\(tool.rawValue)") { Label(tool.title, systemImage: tool.symbol).modifier(DragChip()) }
                .help("\(tool.detail) Click to switch it on.")
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, minHeight: Self.tile.height + 12, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: Theme.radiusBlock + 2, style: .continuous)
                .strokeBorder(targeted ? Theme.accentColor : Theme.textSecondary.opacity(0.25),
                              style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: targeted ? [] : [4, 4]))
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            guard case .tool(let dropped)? = Self.payload(items), dropped.group == group, settings.isEnabled(dropped) else { return false }
            change { settings.setEnabled(dropped, false) }
            return true
        } isTargeted: { track(.off(group), $0) }
    }

    // MARK: Helpers

    /// "tool.compressImage" or "group.image"; the prefix keeps these apart from the
    /// layout editor's functions (Copy, Move and Terminal exist in both).
    private static func payload(_ items: [String]) -> Target? {
        guard let item = items.first else { return nil }
        if item.hasPrefix("tool."), let tool = DropTool(rawValue: String(item.dropFirst(5))) { return .tool(tool) }
        if item.hasPrefix("group."), let group = ToolGroup(rawValue: String(item.dropFirst(6))) { return .group(group) }
        return nil
    }

    private func change(_ edit: () -> Void) {
        hovered = nil
        withAnimation(.snappy(duration: 0.28)) { edit() }
        Haptics.tap()
    }

    private func track(_ zone: Target, _ inside: Bool) {
        if inside { target = zone } else if target == zone { target = nil }
    }
}

/// What hangs under the pointer while dragging in the editors.
private struct DragChip: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .foregroundStyle(Theme.onSolid(Theme.accent))
            .background(Theme.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
