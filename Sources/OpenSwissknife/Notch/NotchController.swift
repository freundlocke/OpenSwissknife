import AppKit
import Observation
import SwiftUI

enum NotchState: Int, Comparable {
    case closed, hovered, open

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

@MainActor
@Observable
final class NotchModel {
    var state: NotchState = .closed
    var page: NotchPage = .overview
    /// A timebox or Pomodoro runs: the closed notch shows it in two small wings.
    var activity = false
    var notchSize = CGSize(width: 200, height: 32)
}

final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }

    /// The panel pokes out above the screen on purpose (see `NotchMetrics.overhang`).
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Hosting view that reports hover, clicks and two-finger swipes to the controller.
/// It has a fixed size (the canvas); the window around it only reveals the part the
/// current state needs.
final class NotchHostingView<Content: View>: NSHostingView<Content> {
    var onHover: ((Bool) -> Void)?
    /// Return true when the click was used (opening the notch) and must not reach SwiftUI.
    var onClick: (() -> Bool)?
    /// Finger movement in points (right / down positive). Return true when used.
    var onScroll: ((_ fingersRight: CGFloat, _ fingersDown: CGFloat, _ time: TimeInterval) -> Bool)?
    /// The notch outline (plus catch strip) in screen coordinates: hover tracks only
    /// this, not the shadow margin around it.
    var hoverRect: NSRect = .zero {
        didSet { if hoverRect != oldValue { updateTrackingAreas() } }
    }
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        guard let window else { return }
        let local = convert(window.convertFromScreen(hoverRect), from: nil)
        let area = NSTrackingArea(rect: local, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    /// The panel never becomes active, so the very first click has to count.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if onClick?() == true { return }
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        // Momentum after the fingers left the trackpad shouldn't open or close anything.
        if event.momentumPhase.isEmpty {
            let natural = event.isDirectionInvertedFromDevice
            let right = natural ? event.scrollingDeltaX : -event.scrollingDeltaX
            let down = natural ? event.scrollingDeltaY : -event.scrollingDeltaY
            if onScroll?(right, down, event.timestamp) == true { return }
        }
        super.scrollWheel(with: event)
    }
}

/// boring.notch-style interaction: hover makes the notch swell a little (with a
/// trackpad tick), a click or a two-finger swipe down opens it, leaving it (after the
/// delay from the settings) or swiping up on the menu-bar strip closes it. With a
/// timebox running it opens on the focus page; swipe sideways for the overview.
/// The window is only as big as the current state needs, so it never blocks clicks
/// below it; it grows before an opening animation and shrinks after a closing one.
@MainActor
final class NotchController {
    private let model = NotchModel()
    private let panel = NotchPanel()
    private let calendar: CalendarService
    private let pomodoro: PomodoroTimer
    private let settings: Settings
    private var host: NotchHostingView<NotchView>!
    private var collapseTask: Task<Void, Never>?
    private var exitTask: Task<Void, Never>?
    private var resizeTask: Task<Void, Never>?
    private var scrollMonitor: Any?
    private var scrollTotal: CGFloat = 0
    private var swipeTotal: CGFloat = 0
    private var lastScroll: TimeInterval = 0
    private var closedAt = Date.distantPast
    /// Fires when the user opens the notch (used by the onboarding).
    var onOpen: (() -> Void)?

    init(calendar: CalendarService, pomodoro: PomodoroTimer, settings: Settings) {
        self.calendar = calendar
        self.pomodoro = pomodoro
        self.settings = settings
        let host = NotchHostingView(rootView: NotchView(model: model, calendar: calendar, pomodoro: pomodoro) { [weak self] in self?.close() })
        self.host = host
        host.sizingOptions = []
        host.onHover = { [weak self] inside in
            inside ? self?.mouseEntered() : self?.mouseExited()
        }
        host.onClick = { [weak self] in
            guard let self, self.model.state != .open else { return false }
            self.open(byUser: true)
            return true
        }
        host.onScroll = { [weak self] right, down, time in
            self?.scrolled(right: right, down: down, at: time) ?? false
        }
        let container = NSView()
        container.addSubview(host)
        panel.contentView = container
        layout()
        panel.orderFrontRegardless()
        observeActivity()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
    }

    // MARK: - Public

    func open(byUser: Bool = false) {
        collapseTask?.cancel()
        // A running (or just finished) timebox gets the focus page first.
        let page: NotchPage = model.state == .open ? model.page : (calendar.timebox == nil ? .overview : .focus)
        transition(to: .open, page: page)
        if byUser {
            onOpen?()
            Task { await calendar.reload() } // cheap, and catches anything a notification missed
        }
    }

    func close() {
        collapseTask?.cancel()
        transition(to: .closed)
    }

    /// Opens briefly (Pomodoro phase change, a timebox starting or ending), then closes
    /// unless the pointer is on it.
    func peek() {
        open()
        scheduleCollapse(after: 4)
    }

    /// Debug: a close followed by a stray hover 120 ms later, as when the pointer still
    /// rests on the notch after a swipe-up.
    func debugCloseIntoHover() {
        close()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            self?.transition(to: .hovered)
        }
    }

    /// A timebox started or ended: switch the page if the notch is open.
    func timeboxChanged() {
        guard model.state == .open else { return }
        transition(to: .open, page: calendar.timebox == nil ? .overview : .focus)
    }

    /// Follows timebox and Pomodoro (Observation, no polling) and resizes the closed notch
    /// for its wings.
    private func observeActivity() {
        let active = withObservationTracking {
            calendar.timebox != nil || pomodoro.isRunning
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeActivity() }
        }
        if active != model.activity { transition(to: model.state, activity: active) }
    }

    // MARK: - Input

    private func mouseEntered() {
        exitTask?.cancel()
        collapseTask?.cancel()
        guard model.state == .closed else { return }
        transition(to: .hovered)
        Haptics.tap()
    }

    private func mouseExited() {
        // Re-creating the tracking area (state change) can fire a stray exit.
        exitTask?.cancel()
        exitTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard let self, !Task.isCancelled, !self.mouseInside else { return }
            switch self.model.state {
            case .hovered: self.transition(to: .closed)
            case .open: self.scheduleCollapse(after: self.settings.notchCloseDelay)
            case .closed: break
            }
        }
    }

    private func scrolled(right: CGFloat, down: CGFloat, at time: TimeInterval) -> Bool {
        if time - lastScroll > 0.35 { scrollTotal = 0; swipeTotal = 0 } // new gesture
        lastScroll = time
        switch model.state {
        case .closed, .hovered:
            scrollTotal += down
            if scrollTotal > 12 {
                scrollTotal = 0
                open(byUser: true)
            }
            return true
        case .open:
            // Sideways: switch pages (only with a timebox, otherwise there's one page).
            if calendar.timebox != nil, abs(right) > abs(down) {
                swipeTotal += right
                if abs(swipeTotal) > 40 {
                    let next: NotchPage = swipeTotal < 0 ? .overview : .focus
                    swipeTotal = 0
                    if next != model.page {
                        transition(to: .open, page: next)
                        Haptics.tap()
                    }
                }
                return true
            }
            // Swiping up on the menu-bar strip closes; everywhere else the agenda scrolls.
            let stripBottom = screenTop - NotchMetrics.stripHeight(model.notchSize)
            guard NSEvent.mouseLocation.y >= stripBottom else { return false }
            scrollTotal += down
            if scrollTotal < -16 {
                scrollTotal = 0
                // The pointer usually still rests on the notch: land on the hover size in
                // one smooth motion instead of closing and bouncing back into hover.
                let onNotch = hoverRect(for: .hovered, page: model.page).contains(NSEvent.mouseLocation)
                transition(to: onNotch ? .hovered : .closed)
            }
            return true
        }
    }

    /// Scrolls right at the top edge may go to the menu bar instead of the panel. While
    /// the pointer is on the notch, a global monitor (mouse events only, no permission
    /// needed) catches those too.
    private func updateScrollMonitor() {
        let wanted = model.state != .closed
        if wanted, scrollMonitor == nil {
            scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard event.momentumPhase.isEmpty else { return }
                let natural = event.isDirectionInvertedFromDevice
                let right = natural ? event.scrollingDeltaX : -event.scrollingDeltaX
                let down = natural ? event.scrollingDeltaY : -event.scrollingDeltaY
                let time = event.timestamp
                MainActor.assumeIsolated {
                    guard let self, self.mouseInside else { return }
                    _ = self.scrolled(right: right, down: down, at: time)
                }
            }
        } else if !wanted, let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
    }

    private var mouseInside: Bool {
        hoverRect(for: model.state, page: model.page).insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation)
    }

    // MARK: - State

    private func scheduleCollapse(after seconds: Double) {
        collapseTask?.cancel()
        collapseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, !self.mouseInside else { return }
            self.transition(to: .closed)
        }
    }

    private func transition(to state: NotchState, page: NotchPage? = nil, activity: Bool? = nil) {
        let oldState = model.state
        let oldPage = model.page
        let oldActivity = model.activity
        let newPage = page ?? oldPage
        let newActivity = activity ?? oldActivity
        guard state != oldState || newPage != oldPage || newActivity != oldActivity else { return }
        resizeTask?.cancel()

        // Grow the window first, so the shape has room to animate into. Measured against the
        // real window, not the old state: a shape still shrinking from .open must not be
        // clipped by a hover that arrives mid-animation.
        let notch = model.notchSize
        let new = NotchMetrics.panelSize(state, page: newPage, notch: notch, activity: newActivity)
        let current = panel.frame.size
        let union = CGSize(width: max(current.width, new.width), height: max(current.height, new.height))
        setPanelFrame(union)

        var animation = NotchMetrics.animation(from: oldState, to: state)
        if oldState == .open, state != .open { closedAt = Date() }
        // Hover right after a close (pointer still on the notch): keep the calm closing
        // spring, the bouncy hover spring would wobble the shape that is still shrinking.
        if oldState == .closed, state == .hovered, Date().timeIntervalSince(closedAt) < 0.6 {
            animation = NotchMetrics.animation(from: .open, to: .hovered)
        }
        withAnimation(animation) {
            model.state = state
            model.page = newPage
            model.activity = newActivity
        }
        host.hoverRect = hoverRect(for: state, page: newPage)
        updateScrollMonitor()

        // …and shrink it only once the shape has settled (the closing spring needs ~0.6 s).
        if union != new {
            resizeTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(650))
                guard let self, !Task.isCancelled, self.model.state == state, self.model.page == newPage,
                      self.model.activity == newActivity else { return }
                self.setPanelFrame(new)
            }
        }
        Log.notch.debug("state \(String(describing: oldState)) → \(String(describing: state)), page \(newPage.rawValue)")
    }

    private func layout() {
        guard let screen = NotchGeometry.screen() else { return }
        model.notchSize = NotchGeometry.notchSize(on: screen)
        let canvas = NotchMetrics.canvasSize(notch: model.notchSize)
        host.setFrameSize(canvas)
        setPanelFrame(NotchMetrics.panelSize(model.state, page: model.page, notch: model.notchSize, activity: model.activity))
        host.hoverRect = hoverRect(for: model.state, page: model.page)
    }

    /// Top edge of the screen with the notch.
    private var screenTop: CGFloat { NotchGeometry.screen()?.frame.maxY ?? 0 }

    /// Window of the given size, centred on the notch, poking `overhang` above the screen.
    /// The canvas inside stays put on screen, so resizing never moves the content.
    private func setPanelFrame(_ size: CGSize) {
        guard let screen = NotchGeometry.screen() else { return }
        let frame = NSRect(
            x: screen.frame.midX - size.width / 2,
            y: screen.frame.maxY + NotchMetrics.overhang - size.height,
            width: size.width,
            height: size.height
        )
        let canvas = host.frame.size
        panel.setFrame(frame, display: false)
        host.setFrameOrigin(NSPoint(x: (size.width - canvas.width) / 2, y: size.height - canvas.height))
        panel.displayIfNeeded()
    }

    /// The notch outline in screen coordinates (plus the catch strip below a closed notch
    /// and the overhang above the screen).
    private func hoverRect(for state: NotchState, page: NotchPage) -> NSRect {
        guard let screen = NotchGeometry.screen() else { return .zero }
        let shape = NotchMetrics.shapeSize(state, page: page, notch: model.notchSize, activity: model.activity)
        let below = state == .open ? 0 : NotchMetrics.catchHeight
        return NSRect(
            x: screen.frame.midX - shape.width / 2,
            y: screen.frame.maxY - shape.height - below,
            width: shape.width,
            height: shape.height + below + NotchMetrics.overhang
        )
    }
}

@MainActor
enum NotchGeometry {
    static func screen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
    }

    static func notchSize(on screen: NSScreen) -> CGSize {
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            return CGSize(width: screen.frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
        }
        // No notch: a slim hover zone at the top centre of the menu bar.
        return CGSize(width: 200, height: NSStatusBar.system.thickness)
    }
}
