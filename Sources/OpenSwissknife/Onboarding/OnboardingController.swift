import AppKit
import SwiftUI

/// First launch: the desktop dims, the three tools unfold like a pocket knife, snap into
/// one block and that block opens up into the onboarding window. Can be replayed from
/// the menu, the settings and the welcome page.
@MainActor
final class OnboardingController: NSObject, NSWindowDelegate {
    static let windowSize = NSSize(width: 800, height: 600)

    private let settings: Settings
    private let calendar: CalendarService
    private let pomodoro: PomodoroTimer
    let firstSteps = FirstSteps()
    var onFinish: (() -> Void)?

    private let model = OnboardingModel()
    private var window: GlassWindow?
    private var dim: DimWindow?
    private var introTask: Task<Void, Never>?

    init(settings: Settings, calendar: CalendarService, pomodoro: PomodoroTimer) {
        self.settings = settings
        self.calendar = calendar
        self.pomodoro = pomodoro
    }

    func start(withIntro: Bool) {
        if let window {
            window.present()
            return
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        let playIntro = withIntro && screen != nil && !Self.reduceMotion

        model.go(to: .welcome)
        model.phase = playIntro ? .hidden : .revealed

        let window = GlassWindow(size: Self.windowSize, title: "Welcome", glass: false) {
            OnboardingView(
                model: model, calendar: calendar, pomodoro: pomodoro,
                settings: settings, firstSteps: firstSteps,
                replayIntro: { [weak self] in self?.replayIntro() },
                finish: { [weak self] in self?.finish() }
            )
        }
        window.delegate = self
        if let screen { window.center(on: screen) }
        self.window = window

        guard playIntro, let screen else {
            window.present()
            return
        }
        runIntro(window: window, screen: screen)
    }

    /// Plays the intro again: in the open onboarding window, or with a fresh one.
    /// Debug: opens the tour straight on a page.
    func debugShow(_ page: OnboardingPage) {
        start(withIntro: false)
        model.go(to: page)
    }

    /// Debug: closes the tour without the hello peek.
    func debugClose() {
        let hello = onFinish
        onFinish = nil
        window?.close()
        onFinish = hello
    }

    func replayIntro() {
        guard let window, let screen = window.screen ?? NSScreen.main, !Self.reduceMotion else {
            start(withIntro: true)
            return
        }
        introTask?.cancel()
        dim?.orderOut(nil)
        dim = nil
        // Jump back without animating, the intro takes it from there.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            model.go(to: .welcome)
            model.phase = .hidden
        }
        runIntro(window: window, screen: screen)
    }

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: - Intro

    private func runIntro(window: GlassWindow, screen: NSScreen) {
        model.staggerHeadline = true
        introTask = Task { try? await playIntroSequence(window: window, screen: screen) }
    }

    private func playIntroSequence(window: GlassWindow, screen: NSScreen) async throws {
        // 1. Dim the desktop, slowly.
        let dim = DimWindow(screen: screen)
        dim.orderFrontRegardless()
        dim.fade(to: 0.72, duration: 1.1)
        self.dim = dim

        // The window is there but invisible: no chrome, nothing revealed yet.
        window.setIntroChrome(true)
        window.level = .floating
        window.present()
        try await pause(0.55)

        // 2. A closed little stack fades in.
        withAnimation(.spring(response: 0.8, dampingFraction: 0.84)) { model.phase = .folded }
        try await pause(0.35)
        Haptics.soft()
        try await pause(0.55)

        // 3. It opens like a pocket knife: the tools swing out …
        withAnimation(.spring(response: 0.62, dampingFraction: 0.7)) { model.phase = .fanned }
        try await pause(0.2)
        Haptics.tap()
        try await pause(0.6)

        // 4. … line up …
        withAnimation(.spring(response: 0.6, dampingFraction: 0.82)) { model.phase = .row }
        try await pause(0.6)

        // 5. … and snap into one block.
        withAnimation(.spring(response: 0.34, dampingFraction: 0.66)) { model.phase = .snapped }
        try await pause(0.12)
        Haptics.thud()
        try await pause(0.3)

        // 6. The wordmark builds itself in (letters carry their own stagger).
        model.phase = .wordmark
        try await pause(0.55)
        Haptics.soft()
        try await pause(1.1)

        // 7. The block opens into the window; the tiles fly to their cards.
        withAnimation(.spring(response: 0.9, dampingFraction: 0.86)) { model.phase = .revealed }
        try await pause(0.35)
        Haptics.soft()
        try await pause(0.25)
        window.setIntroChrome(false)

        // 8. Light the desktop up again and become a normal window.
        try await pause(0.4)
        dim.fade(to: 0, duration: 1.4) { [weak self] in
            dim.orderOut(nil)
            if self?.dim === dim { self?.dim = nil }
            self?.window?.level = .normal
        }
    }

    /// Throws when the window was closed mid-intro, which ends the sequence.
    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }

    private func finish() {
        Haptics.thud()
        window?.close() // windowWillClose does the rest
    }

    // MARK: - NSWindowDelegate

    /// Permissions may have been changed in System Settings meanwhile.
    func windowDidBecomeKey(_ notification: Notification) {
        calendar.refreshStatus()
        Task { await calendar.reload() }
    }

    /// Closing counts as done too: it can be replayed from the menu or the settings.
    func windowWillClose(_ notification: Notification) {
        introTask?.cancel()
        dim?.orderOut(nil)
        dim = nil
        settings.onboardingDone = true
        window = nil
        onFinish?()
    }
}
