import Foundation
import Observation

/// Pomodoro without a ticking timer: each phase end is one scheduled point in time.
/// Defaults from the spec: 30 min focus, 5 min break, long break (15 min) after 2 rounds.
@MainActor
@Observable
final class PomodoroTimer {
    enum Phase: String {
        case idle = "Ready?"
        case focus = "Focus"
        case shortBreak = "Break"
        case longBreak = "Long break"
    }

    // Adjustable in the settings, saved right away.
    var focusMinutes = PomodoroTimer.stored("pomodoro.focus", 30) {
        didSet { UserDefaults.standard.set(focusMinutes, forKey: "pomodoro.focus") }
    }
    var shortBreakMinutes = PomodoroTimer.stored("pomodoro.shortBreak", 5) {
        didSet { UserDefaults.standard.set(shortBreakMinutes, forKey: "pomodoro.shortBreak") }
    }
    var longBreakMinutes = PomodoroTimer.stored("pomodoro.longBreak", 15) {
        didSet { UserDefaults.standard.set(longBreakMinutes, forKey: "pomodoro.longBreak") }
    }
    var roundsUntilLongBreak = PomodoroTimer.stored("pomodoro.rounds", 2) {
        didSet { UserDefaults.standard.set(roundsUntilLongBreak, forKey: "pomodoro.rounds") }
    }

    private static func stored(_ key: String, _ fallback: Int) -> Int {
        let value = UserDefaults.standard.integer(forKey: key)
        return value > 0 ? value : fallback
    }

    private(set) var phase: Phase = .idle
    private(set) var completedFocusRounds = 0
    private(set) var phaseEnd: Date?
    private(set) var pausedRemaining: TimeInterval?

    @ObservationIgnored var onPhaseChange: ((Phase) -> Void)?
    @ObservationIgnored private var timer: Timer?

    var isRunning: Bool { phaseEnd != nil }

    /// Length of the current phase, for progress rings.
    var phaseDuration: TimeInterval { duration(of: phase) }

    /// Small symbol for the closed notch.
    var symbol: String {
        switch phase {
        case .focus: "brain.head.profile"
        case .shortBreak, .longBreak: "cup.and.saucer.fill"
        case .idle: "timer"
        }
    }

    /// Position inside the current cycle, for the round dots.
    var roundInCycle: Int { completedFocusRounds % roundsUntilLongBreak }

    func remaining(at date: Date) -> TimeInterval {
        if let phaseEnd { return max(0, phaseEnd.timeIntervalSince(date)) }
        return pausedRemaining ?? duration(of: .focus)
    }

    func toggle() {
        isRunning ? pause() : resume()
    }

    func resume() {
        if phase == .idle {
            begin(.focus)
        } else {
            schedule(end: Date().addingTimeInterval(pausedRemaining ?? duration(of: phase)))
            pausedRemaining = nil
        }
    }

    func pause() {
        pausedRemaining = remaining(at: Date())
        phaseEnd = nil
        timer?.invalidate()
    }

    func reset() {
        timer?.invalidate()
        phase = .idle
        phaseEnd = nil
        pausedRemaining = nil
        completedFocusRounds = 0
    }

    private func begin(_ next: Phase) {
        phase = next
        pausedRemaining = nil
        schedule(end: Date().addingTimeInterval(duration(of: next)))
    }

    private func schedule(end: Date) {
        phaseEnd = end
        timer?.invalidate()
        let t = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance() }
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func advance() {
        switch phase {
        case .focus:
            completedFocusRounds += 1
            begin(completedFocusRounds % roundsUntilLongBreak == 0 ? .longBreak : .shortBreak)
        case .shortBreak, .longBreak:
            begin(.focus)
        case .idle:
            return
        }
        onPhaseChange?(phase)
    }

    private func duration(of phase: Phase) -> TimeInterval {
        switch phase {
        case .focus, .idle: TimeInterval(focusMinutes * 60)
        case .shortBreak: TimeInterval(shortBreakMinutes * 60)
        case .longBreak: TimeInterval(longBreakMinutes * 60)
        }
    }
}
