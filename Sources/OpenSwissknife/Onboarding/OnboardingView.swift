import AppKit
import SwiftUI

enum OnboardingPage: Int, CaseIterable {
    case welcome, privacy, permissions, timebox, firstSteps, extras, openSource
}

/// What the user already tried in the "Give it a spin" step.
@MainActor
@Observable
final class FirstSteps {
    var notch = false
    var clipboard = false
    var field = false
    var allDone: Bool { notch && clipboard && field }
}

@MainActor
@Observable
final class OnboardingModel {
    var page: OnboardingPage = .welcome
    var forward = true
    /// Intro progress; `.revealed` right away when there is no intro.
    var phase: IntroPhase = .revealed
    var revealed: Bool { phase == .revealed }
    /// The letter-by-letter headline is a one-off for the intro's welcome. Every other
    /// headline (and the welcome when you come back to it) just fades up.
    var staggerHeadline = false

    func go(to page: OnboardingPage) {
        forward = page.rawValue > self.page.rawValue
        if page != .welcome { staggerHeadline = false }
        self.page = page
    }
}

struct OnboardingView: View {
    let model: OnboardingModel
    let calendar: CalendarService
    let pomodoro: PomodoroTimer
    let settings: Settings
    let firstSteps: FirstSteps
    let replayIntro: () -> Void
    let finish: () -> Void

    @Namespace private var introNamespace

    var body: some View {
        GeometryReader { geometry in
            let open = IntroLayout.revealRect(model.phase, in: geometry.size)
            ZStack(alignment: .topLeading) {
                // The glass is sized, not masked: it grows from the snapped block to the window.
                GlassBackground(cornerRadius: IntroLayout.radius)
                    .frame(width: open.width, height: open.height)
                    .position(x: open.midX, y: open.midY)
                ZStack {
                    AuroraBackground()
                    content
                }
                .mask {
                    RoundedRectangle(cornerRadius: IntroLayout.radius, style: .continuous)
                        .frame(width: open.width, height: open.height)
                        .position(x: open.midX, y: open.midY)
                }
                if !model.revealed {
                    IntroStage(phase: model.phase, size: geometry.size)
                        .transition(.opacity)
                }
            }
        }
        .environment(model)
        .environment(\.introNamespace, introNamespace)
    }

    private var content: some View {
        VStack(spacing: 0) {
            ZStack {
                // Pages simply cross-fade; nothing flies in.
                page
                    .id(model.page)
                    .transition(.opacity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()

            bottomBar.rise(model.revealed, delay: 0.75)
        }
        .padding(.horizontal, 24)
        .padding(.top, GlassWindow.chromeHeight) // room for the window buttons
        .padding(.bottom, 20)
        .animation(.easeInOut(duration: 0.32), value: model.page)
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .welcome: WelcomePage(fieldKey: settings.fieldKey.symbol)
        case .privacy: PrivacyPage()
        case .permissions: PermissionsPage(calendar: calendar)
        case .timebox: TimeboxPage(calendar: calendar)
        case .firstSteps: FirstStepsPage(steps: firstSteps, fieldKey: settings.fieldKey.keyName)
        case .extras: ExtrasPage(settings: settings, pomodoro: pomodoro)
        case .openSource: OpenSourcePage()
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(OnboardingPage.allCases, id: \.self) { page in
                    Capsule()
                        .fill(page == model.page ? Theme.text : Theme.textSecondary.opacity(0.35))
                        .frame(width: page == model.page ? 22 : 7, height: 7)
                }
            }
            if model.page == .welcome {
                Button(action: replayIntro) {
                    Label("Replay intro", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 10)
            }
            Spacer()
            if model.page != .welcome {
                Button("Back") { step(-1) }.buttonStyle(.pill)
            }
            if model.page == .openSource {
                Button("Done – let's go!", action: finish).buttonStyle(.pillProminent)
            } else {
                Button(primaryTitle) { step(1) }
                    .buttonStyle(.pillProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.top, 14)
    }

    private var primaryTitle: String {
        switch model.page {
        case .welcome: "Let's go"
        case .permissions: calendar.hasEventAccess && calendar.hasReminderAccess ? "Next" : "Skip for now"
        case .timebox: calendar.hasTimeboxCalendar ? "Next" : "Skip"
        case .firstSteps: firstSteps.allDone ? "Next" : "I'll do it later"
        default: "Next"
        }
    }

    private func step(_ delta: Int) {
        guard let next = OnboardingPage(rawValue: model.page.rawValue + delta) else { return }
        model.go(to: next)
    }
}

// MARK: - Page scaffold

private struct PageHeader: View {
    let title: String
    let text: String
    @Environment(OnboardingModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if model.staggerHeadline {
                    StaggerText(text: title, active: model.revealed)
                } else {
                    Text(title)
                        .font(.system(size: 34, weight: .medium))
                        .tracking(-1)
                        .rise(model.revealed)
                }
            }
            // id: a changed title (e.g. "Nailed it!") fades in again.
            .id(title)
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 580, alignment: .leading)
                .rise(model.revealed, delay: 0.18)
        }
        .padding(.bottom, 18)
    }
}

// MARK: - 1 Welcome

private struct WelcomePage: View {
    let fieldKey: String
    @Environment(OnboardingModel.self) private var model
    @Environment(\.introNamespace) private var namespace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(
                title: "Hey, great to have you here!",
                text: "OpenSwissknife packs three little helpers into your Mac. No account, no tracking, no fuss – just tools that save you time."
            )
            HStack(spacing: Theme.gap) {
                feature(.notch, 0, "Notch", "Your day at a glance: events, to-dos and a Pomodoro. Hover the notch and click.")
                feature(.clipboard, 1, "Clipboard", "Everything you copy waits here for you. ⌘⇧Y – and start typing.")
                feature(.field, 2, "Drop field", "Drag a file, hold \(fieldKey), drop it on a tile: shelf, AirDrop, convert, compress …")
            }
        }
    }

    /// The icon isn't part of the rise: during the intro it arrives from the snapped block.
    private func feature(_ tool: ToolIcon.Tool, _ index: Int, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if model.revealed {
                    ToolGlyph(tool: tool).introMatch(tool, in: namespace)
                } else {
                    Color.clear
                }
            }
            .frame(width: 44, height: 44)
            Spacer(minLength: 20)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 17, weight: .medium))
                // Same number of lines everywhere, so the titles line up across the cards.
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(3, reservesSpace: true)
            }
            .rise(model.revealed, delay: 0.5 + Double(index) * 0.07)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: Theme.radiusTile, style: .continuous)
                .fill(Theme.tile)
                .rise(model.revealed, delay: 0.3 + Double(index) * 0.06)
        }
    }
}

// MARK: - 2 Privacy

/// Comes before any permission is asked, so the promise is made first.
private struct PrivacyPage: View {
    @Environment(OnboardingModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            PageHeader(
                title: "Your data stays on your Mac.",
                text: "OpenSwissknife does everything right here. No servers, no account, no analytics – nothing leaves your Mac."
            )
            HStack(spacing: Theme.gap) {
                promise(0, "lock.laptopcomputer", "All local",
                        "Clipboard, shelf, calendar view and settings live only on this Mac. History and shelf are saved there for you – switch that off anytime in Settings.")
                promise(1, "wifi.slash", "Works offline",
                        "Converting, compressing, OCR, removing backgrounds: done on your Mac with Apple's own frameworks.")
                promise(2, "eye.slash", "No tracking",
                        "No account, no analytics, no crash reports. The app never even goes online.")
            }
            Label("Your timeboxes go into your own calendar, so they sync wherever your calendars do. AirDrop only sends what you drop on it.", systemImage: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .rise(model.revealed, delay: 0.5)
        }
    }

    private func promise(_ index: Int, _ symbol: String, _ title: String, _ text: String) -> some View {
        Tile(padding: 18) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Theme.accentColor)
                    .frame(height: 28)
                Spacer(minLength: 18)
                Text(title).font(.system(size: 17, weight: .medium))
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(4, reservesSpace: true)
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
        }
        .rise(model.revealed, delay: 0.3 + Double(index) * 0.06)
    }
}

// MARK: - 3 Permissions

private struct PermissionsPage: View {
    let calendar: CalendarService

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            PageHeader(
                title: "Quick formalities",
                text: "To show your day, the notch needs access to Calendar and Reminders. Everything stays on your Mac – promise."
            )
            PermissionRow(
                symbol: "calendar", title: "Calendar",
                detail: "Your events – in your real calendar colors",
                status: calendar.eventStatus, settingsAnchor: "Privacy_Calendars"
            ) { Task { await calendar.requestEventAccess() } }
            PermissionRow(
                symbol: "checklist", title: "Reminders",
                detail: "Due to-dos – tick them off right in the notch",
                status: calendar.reminderStatus, settingsAnchor: "Privacy_Reminders"
            ) { Task { await calendar.requestReminderAccess() } }

            Label("That's all we need. No accessibility access, no reading your keyboard.", systemImage: "lock")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 12)
        }
    }
}

// MARK: - 4 Timebox calendar

private struct TimeboxPage: View {
    let calendar: CalendarService
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            PageHeader(
                title: "Your timebox calendar",
                text: "Timeboxes are dates with yourself – for deep work, sports or just some quiet time. They live in their own calendar called “Timebox”. Its color is the color of your blocks; change it anytime in the Calendar app."
            )
            HStack(alignment: .top, spacing: Theme.gap) {
                preview
                Tile(padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        if !calendar.hasEventAccess {
                            Text("This needs the calendar access from the last step. Just hop back one step.")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.textSecondary)
                        } else if calendar.hasTimeboxCalendar {
                            DonePill(text: "Calendar's there")
                            Text("Perfect. Anything you put in there shows up in the notch as a timebox.")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.textSecondary)
                        } else {
                            Button("Create calendar") {
                                failed = !calendar.createTimeboxCalendar()
                                if !failed { Haptics.tap() }
                            }
                            .buttonStyle(.pillProminent)
                            Text(failed
                                 ? "Hmm, that didn't work. Just create it in the Calendar app and name it “Timebox”."
                                 : "One click and it's in your default account (usually iCloud).")
                                .font(.system(size: 13))
                                .foregroundStyle(failed ? Theme.alert : Theme.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .frame(height: 184)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: calendar.hasTimeboxCalendar)
        }
    }

    /// Mini agenda that shows what a timebox looks like.
    private var preview: some View {
        let green = Theme.accent
        let blue = NSColor(hex: 0x7F77DD)
        // 6 pt padding keeps the blocks' radius (10) concentric with the tile (16).
        return Tile(padding: 6) {
            VStack(spacing: Theme.gap) {
                block("Deep work", "09:00–10:30", fill: Color(nsColor: green), text: Theme.onSolid(green), height: 72)
                block("Team call", "10:30–11:00", fill: Theme.calendarFill(blue), text: Theme.calendarText(blue), height: 38)
                block("Run", "12:00–12:45", fill: Theme.calendarFill(green), text: Theme.calendarText(green), height: 50)
            }
        }
    }

    private func block(_ title: String, _ range: String, fill: Color, text: Color, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 13, weight: .medium))
            if height > 40 { Text(range).font(.system(size: 11)).opacity(0.8) }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
        .foregroundStyle(text)
        .background(fill, in: RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous))
    }
}

// MARK: - 5 First steps

private struct FirstStepsPage: View {
    let steps: FirstSteps
    let fieldKey: String
    private let hasNotch = NSScreen.screens.contains { $0.safeAreaInsets.top > 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            PageHeader(
                title: steps.allDone ? "Nailed it! 🎉" : "Give it a spin",
                text: "Three moves and you've got it. Just go for it – the checkmarks tick themselves."
            )
            check(steps.notch, ToolIcon.Tool.notch,
                  hasNotch ? "Hover the notch and click" : "Hover the top middle of the menu bar and click",
                  "Or swipe down with two fingers. Your day unfolds.")
            check(steps.clipboard, .clipboard, "Press ⌘⇧Y", "Your clipboard pops up. Typing searches, Esc closes it.")
            check(steps.field, .field, "Drag a file and hold \(fieldKey)", "The drop field shows up under your cursor. Drop the file on a tile.") {
                Button("Show test file", action: revealTestFile).buttonStyle(.pill)
            }
        }
    }

    private func check(
        _ done: Bool, _ tool: ToolIcon.Tool, _ title: String, _ detail: String,
        @ViewBuilder trailing: () -> some View = { EmptyView() }
    ) -> some View {
        Tile {
            HStack(spacing: 12) {
                ToolIcon(tool: tool, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .medium))
                    Text(detail).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if !done { trailing() }
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(done ? Color(nsColor: Theme.accent) : Theme.textSecondary.opacity(0.5))
                    .scaleEffect(done ? 1 : 0.85)
                    .animation(.spring(response: 0.3, dampingFraction: 0.5), value: done)
            }
        }
        .onChange(of: done) { _, isDone in if isDone { Haptics.tap() } }
    }

    /// A harmless text file in the app's cache folder, shown in Finder to drag around.
    private func revealTestFile() {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenSwissknife", isDirectory: true)
        let file = folder.appendingPathComponent("Drag me.txt")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) {
            try? "Hi! Drag me while holding \(fieldKey) and drop me on a tile. 👋\n".write(to: file, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }
}

// MARK: - 6 Extras

private struct ExtrasPage: View {
    let settings: Settings
    let pomodoro: PomodoroTimer
    @State private var launchAtLogin = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            PageHeader(
                title: "Two more little things",
                text: "Then you're done. You can change all of this later in Settings."
            )
            Tile {
                SwitchRow(title: "Launch at login", detail: "So everything's there when you need it.", titleSize: 15, isOn: $launchAtLogin)
            }
            Text("POMODORO")
                .font(.system(size: 11, weight: .medium))
                .tracking(1.2)
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 12)
                .padding(.bottom, 4)
            PomodoroSettingsView(pomodoro: pomodoro)
        }
        .onAppear { launchAtLogin = settings.launchAtLogin }
        .onChange(of: launchAtLogin) { _, on in settings.launchAtLogin = on }
    }
}

// MARK: - 7 Open source

private struct OpenSourcePage: View {
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            PageHeader(
                title: "Make it yours.",
                text: "The full code is on GitHub – and it's built so you can remix it with AI. Even if you've never written a line of Swift."
            )
            HStack(spacing: Theme.gap) {
                step("1", "Copy the prompt", "It's ready to go – nothing to fill in.")
                step("2", "Paste it into an AI", "Claude Code, Cursor, whatever you like.")
                step("3", "Pick your answers", "It asks what to change, multiple choice.")
            }
            PromptBox(copied: $copied, height: 104)
            Text("Built something cool? Send a pull request – others will love it.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 4)
        }
    }

    private func step(_ number: String, _ title: String, _ text: String) -> some View {
        Tile(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(number).font(.system(size: 28, weight: .medium)).tracking(-1)
                Text(title).font(.system(size: 14, weight: .medium))
                Text(text).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
        }
    }
}
