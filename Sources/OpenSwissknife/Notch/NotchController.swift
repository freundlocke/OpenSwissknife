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
    /// What runs: the closed notch shows it in wings beside the camera.
    var activity: NotchActivity = .none
    var notchSize = CGSize(width: 200, height: 32)
    /// Displays without a camera housing have room for content in the middle.
    var hasCamera = true
    /// The Today tile is pulled out sideways (two columns, the agenda narrower). Every
    /// fresh open starts collapsed again.
    var remindersExpanded = false
    /// The Today tile shows its range and lists instead of the to-dos (and is pulled out).
    var pickingLists = false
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

    /// Never key: nothing in the notch takes typing, and AppKit hands the keyboard to any
    /// window that could take it once the clipboard closes – ⌘V then went nowhere.
    override var canBecomeKey: Bool { false }

    /// Finger movement in points (right / down positive), plus whether it's momentum after
    /// the fingers left. Return true when used: the event then never reaches SwiftUI.
    var onScroll: ((_ fingersRight: CGFloat, _ fingersDown: CGFloat, _ momentum: Bool, _ time: TimeInterval) -> Bool)?

    /// Scrolls are handled here, before the view under the pointer gets them: the agenda's
    /// scroll view would swallow a sideways swipe otherwise.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, let onScroll {
            let natural = event.isDirectionInvertedFromDevice
            let right = natural ? event.scrollingDeltaX : -event.scrollingDeltaX
            let down = natural ? event.scrollingDeltaY : -event.scrollingDeltaY
            if onScroll(right, down, !event.momentumPhase.isEmpty, event.timestamp) { return }
        }
        super.sendEvent(event)
    }

    /// The panel pokes out above the screen on purpose (see `NotchMetrics.overhang`).
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Hosting view that reports hover and clicks to the controller (swipes: `NotchPanel`).
/// It has a fixed size (the canvas); the window around it only reveals the part the
/// current state needs.
final class NotchHostingView<Content: View>: NSHostingView<Content> {
    var onHover: ((Bool) -> Void)?
    /// Return true when the click was used (opening the notch) and must not reach SwiftUI.
    var onClick: (() -> Bool)?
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
    /// Each gesture is either sideways (pages) or up/down (open, close, agenda), decided
    /// by its first few points, so a vertical agenda scroll never turns into a page swipe.
    private var swipeAxis: SwipeAxis?
    private var axisProbe = CGSize.zero
    private enum SwipeAxis { case sideways, vertical }
    /// Mouse monitors while a page swipe left the pointer beside the (smaller) notch.
    private var leaveWatch: [Any] = []
    private var closedAt = Date.distantPast
    /// While the notch is open from the shortcut: a click anywhere else closes it again,
    /// since the pointer may never have been on it (so no exit would close it).
    private var outsideClick: Any?
    private var screenObserver: NSObjectProtocol?
    private var stopped = false
    /// Fires when the user opens the notch (used by the onboarding).
    var onOpen: (() -> Void)?

    init(calendar: CalendarService, pomodoro: PomodoroTimer, settings: Settings) {
        self.calendar = calendar
        self.pomodoro = pomodoro
        self.settings = settings
        let host = NotchHostingView(rootView: NotchView(model: model, calendar: calendar, pomodoro: pomodoro, settings: settings, show: { [weak self] in self?.show($0) }) { [weak self] in self?.close() })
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
        panel.onScroll = { [weak self] right, down, momentum, time in
            self?.scrolled(right: right, down: down, momentum: momentum, at: time) ?? false
        }
        let container = NSView()
        container.addSubview(host)
        panel.contentView = container
        layout()
        panel.orderFrontRegardless()
        observeActivity()

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
    }

    // MARK: - Public

    /// Switched off in the settings: the window, every monitor and pending task goes. For good –
    /// switching the notch on again makes a new controller.
    func shutDown() {
        stopped = true
        for task in [collapseTask, exitTask, resizeTask] { task?.cancel() }
        stopLeaveWatch()
        for monitor in [scrollMonitor, outsideClick].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
        scrollMonitor = nil
        outsideClick = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        panel.orderOut(nil)
        panel.contentView = nil
    }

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

    /// The notch shortcut: opens it, or closes it when it's open.
    func toggle() {
        if model.state == .open { return close() }
        open(byUser: true)
        guard outsideClick == nil else { return }
        // Global monitors only see clicks in other apps, so clicks on the notch don't count.
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    /// Opens briefly (Pomodoro phase change, a timebox starting or ending), then closes
    /// unless the pointer is on it.
    func peek(for seconds: Double = 4) {
        open()
        scheduleCollapse(after: seconds)
    }

    /// The last minutes of a timebox begin: one short swell and a tick, no more.
    func nudge() {
        Haptics.thud()
        guard model.state == .closed, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        transition(to: .hovered)
        scheduleCollapse(after: 1.2)
    }

    private func show(_ page: NotchPage) {
        guard model.state == .open, page != model.page else { return }
        transition(to: .open, page: page)
        Haptics.tap()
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

    /// Debug: feeds `count` synthetic trackpad scroll events (pixels per event) through the
    /// panel, the same path real ones take.
    func debugScroll(dx: Int32, dy: Int32, count: Int) {
        for _ in 0..<count {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return }
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            if let event = NSEvent(cgEvent: cg) { panel.sendEvent(event) }
        }
        Log.notch.info("debug scroll done: state \(String(describing: self.model.state)), page \(self.model.page.rawValue), watch \(self.leaveWatch.count)")
    }

    /// Debug: pulls the Today tile out (or back in), as its › button does.
    /// `picking`: with its range and lists open.
    func debugExpandReminders(_ expanded: Bool, picking: Bool = false) {
        withAnimation(NotchMetrics.expandAnimation) {
            model.remindersExpanded = expanded
            model.pickingLists = picking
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
        guard !stopped else { return }
        let active = withObservationTracking {
            calendar.timebox != nil ? NotchActivity.timebox : pomodoro.isRunning ? .pomodoro : .none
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
        guard leaveWatch.isEmpty else { return } // the watch decides on the next move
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

    private func scrolled(right: CGFloat, down: CGFloat, momentum: Bool, at time: TimeInterval) -> Bool {
        // Momentum after the fingers left opens or closes nothing. After a page swipe it is
        // swallowed, so it doesn't drift the agenda.
        if momentum { return model.state == .open && swipeAxis == .sideways }
        if time - lastScroll > 0.35 { // new gesture
            scrollTotal = 0; swipeTotal = 0; swipeAxis = nil; axisProbe = .zero
        }
        lastScroll = time
        if swipeAxis == nil {
            axisProbe.width += abs(right)
            axisProbe.height += abs(down)
            if axisProbe.width + axisProbe.height >= 4 {
                swipeAxis = axisProbe.width > axisProbe.height ? .sideways : .vertical
            }
        }
        switch model.state {
        case .closed, .hovered:
            guard swipeAxis != .sideways else { return true }
            scrollTotal += down
            if scrollTotal > 12 {
                scrollTotal = 0
                open(byUser: true)
            }
            return true
        case .open:
            // Sideways: switch pages (only with a timebox, otherwise there's one page). Works
            // anywhere on the notch, over the agenda too.
            if calendar.timebox != nil, swipeAxis == .sideways {
                swipeTotal += right
                if abs(swipeTotal) > 40 {
                    let next: NotchPage = swipeTotal < 0 ? .overview : .focus
                    swipeTotal = 0
                    if next != model.page {
                        transition(to: .open, page: next)
                        Haptics.tap()
                        if !mouseInside { watchForLeave() }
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
                    _ = self.scrolled(right: right, down: down, momentum: false, at: time)
                }
            }
        } else if !wanted, let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
    }

    /// A page swipe can shrink the notch away from a resting pointer. No exit event comes
    /// then, so wait for the pointer to move: on the notch it stays open, beside it it
    /// closes like after any exit. Mouse events only, no permission needed.
    private func watchForLeave() {
        guard leaveWatch.isEmpty else { return }
        let moved: @MainActor () -> Void = { [weak self] in
            guard let self, !self.leaveWatch.isEmpty else { return }
            self.stopLeaveWatch()
            if !self.mouseInside { self.mouseExited() }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { _ in
            MainActor.assumeIsolated { moved() }
        }) { leaveWatch.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { event in
            MainActor.assumeIsolated { moved() }
            return event
        }) { leaveWatch.append(local) }
    }

    private func stopLeaveWatch() {
        leaveWatch.forEach(NSEvent.removeMonitor)
        leaveWatch = []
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

    private func transition(to state: NotchState, page: NotchPage? = nil, activity: NotchActivity? = nil) {
        guard !stopped else { return }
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
        if oldState != .open, state == .open {
            model.remindersExpanded = false
            model.pickingLists = false
        }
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
        if state != .open {
            stopLeaveWatch()
            if let outsideClick { NSEvent.removeMonitor(outsideClick) }
            outsideClick = nil
        }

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
        model.hasCamera = screen.safeAreaInsets.top > 0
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
