import SwiftUI

/// Pages of the open notch. With a timebox running it opens on `focus`; a two-finger
/// swipe sideways switches to the full `overview`.
enum NotchPage: Int, CaseIterable {
    case focus, overview
}

/// What the closed notch shows. A timebox goes before a Pomodoro (which runs along with it).
enum NotchActivity {
    case none, pomodoro, timebox
}

/// Sizes and springs of the notch, shared by the view and the controller (window size).
enum NotchMetrics {
    /// Concave "ears" where the shape meets the top edge of the screen.
    static let closedEar: CGFloat = 6
    static let openEar: CGFloat = 14
    static let closedBottomRadius: CGFloat = 10
    /// Padding around the tiles in the open notch; the body's corners stay concentric.
    static let inset: CGFloat = 12
    static let openBottomRadius: CGFloat = Theme.radiusTile + inset
    static let hoverGrow = CGSize(width: 28, height: 6)
    /// Invisible strip below the closed notch, so hovering just under it counts too.
    static let catchHeight: CGFloat = 4
    /// The window reaches a little above the screen, so the pointer pressed against the
    /// top edge is still inside it (hover, click and swipe work right at the edge).
    static let overhang: CGFloat = 2
    /// Width of each "wing" beside the hardware notch while a Pomodoro runs.
    static let wing: CGFloat = 46
    /// A timebox gets more: room for its name and the time, but not for half the menu bar.
    static let timeboxWing: CGFloat = 78
    /// …and a strip below the camera for the progress bar.
    static let timeboxBar: CGFloat = 7
    /// Room around the open notch for its shadow.
    static let shadowSide: CGFloat = 34
    static let shadowBottom: CGFloat = 44
    /// Today tile in the overview, and the column with Now and the Pomodoro at the right.
    /// Pulled out, Today covers the agenda's place too (gap included).
    static let todayWidth: CGFloat = 180
    static let sideWidth: CGFloat = 160
    static let todayExpandedWidth = bodySize(.overview).width - 2 * inset - Theme.gap - sideWidth
    /// nil (at once) with Reduce Motion.
    @MainActor static var expandAnimation: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84)
    }

    static func bodySize(_ page: NotchPage) -> CGSize {
        switch page {
        case .overview: CGSize(width: 690, height: 222)
        case .focus: CGSize(width: 690, height: 222)
        }
    }

    /// Menu-bar strip of the open notch (date, Pomodoro phase). At least 32 pt, so the
    /// text has room on screens without a notch too.
    static func stripHeight(_ notch: CGSize) -> CGFloat {
        max(notch.height, 32)
    }

    /// `activity`: a timebox or Pomodoro runs, so the closed notch grows for it.
    static func shapeSize(_ state: NotchState, page: NotchPage, notch: CGSize, activity: NotchActivity = .none) -> CGSize {
        let wings: CGFloat = switch activity {
        case .none: 0
        case .pomodoro: 2 * wing
        case .timebox: 2 * timeboxWing
        }
        let height = notch.height + (activity == .timebox ? timeboxBar : 0)
        return switch state {
        case .closed:
            CGSize(width: notch.width + 2 * closedEar + wings, height: height)
        case .hovered:
            CGSize(width: notch.width + 2 * closedEar + wings + hoverGrow.width, height: height + hoverGrow.height)
        case .open:
            CGSize(width: bodySize(page).width + 2 * openEar, height: stripHeight(notch) + bodySize(page).height)
        }
    }

    /// Window size: only as big as the state needs, so it never blocks clicks below it.
    static func panelSize(_ state: NotchState, page: NotchPage, notch: CGSize, activity: NotchActivity = .none) -> CGSize {
        let shape = shapeSize(state, page: page, notch: notch, activity: activity)
        return state == .open
            ? CGSize(width: shape.width + 2 * shadowSide, height: shape.height + shadowBottom + overhang)
            : CGSize(width: shape.width, height: shape.height + catchHeight + overhang)
    }

    /// The SwiftUI canvas never changes size: the window only reveals part of it. That way
    /// resizing the window can't shift the content mid-animation.
    static func canvasSize(notch: CGSize) -> CGSize {
        NotchPage.allCases.reduce(CGSize.zero) { size, page in
            let panel = panelSize(.open, page: page, notch: notch)
            return CGSize(width: max(size.width, panel.width), height: max(size.height, panel.height))
        }
    }

    static func animation(from old: NotchState, to new: NotchState) -> Animation {
        switch (old, new) {
        case (.open, .open): .spring(response: 0.4, dampingFraction: 0.86) // page switch
        case (_, .open): .spring(response: 0.42, dampingFraction: 0.78)
        case (.open, _): .spring(response: 0.38, dampingFraction: 1)
        case (_, .hovered): .spring(response: 0.28, dampingFraction: 0.6)
        default: .spring(response: 0.3, dampingFraction: 0.85)
        }
    }
}

/// Black notch silhouette: concave ears at the top, rounded bottom corners.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let t = min(topRadius, rect.height, rect.width / 2)
        let b = max(0, min(bottomRadius, (rect.width - 2 * t) / 2, rect.height - t))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.minX + t, y: rect.minY), tangent2End: CGPoint(x: rect.minX + t, y: rect.maxY), radius: t)
        path.addArc(tangent1End: CGPoint(x: rect.minX + t, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - t, y: rect.maxY), radius: b)
        path.addArc(tangent1End: CGPoint(x: rect.maxX - t, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - t, y: rect.minY), radius: b)
        path.addArc(tangent1End: CGPoint(x: rect.maxX - t, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: t)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// Everything around the notch outline (even-odd), so the shadow never darkens the glass.
private struct NotchOutside: Shape {
    var outline: NotchShape

    var animatableData: NotchShape.AnimatableData {
        get { outline.animatableData }
        set { outline.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -80, dy: -80))
        path.addPath(outline.path(in: rect))
        return path
    }
}

struct NotchView: View {
    let model: NotchModel
    let calendar: CalendarService
    let pomodoro: PomodoroTimer
    let settings: Settings
    /// Switches the page while the notch is open.
    let show: (NotchPage) -> Void
    /// Closes the notch, e.g. after a tile opened Calendar.
    let dismiss: () -> Void

    var body: some View {
        let notch = model.notchSize
        let open = model.state == .open
        let shape = NotchMetrics.shapeSize(model.state, page: model.page, notch: notch, activity: model.activity)
        let ear = open ? NotchMetrics.openEar : NotchMetrics.closedEar
        let outline = NotchShape(topRadius: ear, bottomRadius: open ? NotchMetrics.openBottomRadius : NotchMetrics.closedBottomRadius)

        ZStack(alignment: .top) {
            // Soft shadow, only outside the outline and only while open.
            outline
                .fill(.black)
                .shadow(color: Theme.notchShadow, radius: 22, y: 10)
                .mask { NotchOutside(outline: outline).fill(style: FillStyle(eoFill: true)) }
                .opacity(open ? 1 : 0)
                .allowsHitTesting(false)

            // Open, the whole notch is frosted glass, the menu-bar strip included: the
            // menu bar shows through blurred, only the camera housing stays black.
            NotchGlass(outline: outline)
                .opacity(open ? 1 : 0)

            // Closed (and hovered) it's the black silhouette that blends into the hardware notch.
            outline
                .fill(.black)
                .opacity(open ? 0 : 1)

            if !open, model.activity != .none {
                Group {
                    if let timebox = calendar.timebox {
                        ClosedTimebox(state: timebox, notch: notch, hasCamera: model.hasCamera)
                            .frame(width: shape.width, height: notch.height + NotchMetrics.timeboxBar)
                    } else {
                        ClosedPomodoro(pomodoro: pomodoro)
                            .frame(width: shape.width, height: notch.height)
                    }
                }
                .transition(.opacity.animation(.easeOut(duration: 0.2).delay(0.08)))
            }

            if open {
                ExpandedNotch(model: model, page: model.page, notch: notch, calendar: calendar, pomodoro: pomodoro, settings: settings, show: show, dismiss: dismiss)
                    .frame(width: NotchMetrics.bodySize(model.page).width, height: shape.height)
                    // While a page switch resizes the shape, nothing sticks out of it.
                    .frame(width: shape.width, height: shape.height)
                    .clipShape(outline)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .top))
                            .animation(.spring(response: 0.38, dampingFraction: 0.86).delay(0.06)),
                        removal: .opacity.animation(.easeOut(duration: 0.12))
                    ))
            }
        }
        .frame(width: shape.width, height: shape.height)
        // Almost invisible, but it makes the notch (and the catch strip below it) hoverable
        // and clickable – the shadow margin stays click-through.
        .background(alignment: .top) {
            Color.black.opacity(0.01)
                .frame(width: shape.width, height: shape.height + (open ? 0 : NotchMetrics.catchHeight))
        }
        .padding(.top, NotchMetrics.overhang)
        .frame(width: NotchMetrics.canvasSize(notch: notch).width, height: NotchMetrics.canvasSize(notch: notch).height, alignment: .top)
        .foregroundStyle(Theme.text)
        .tint(Theme.accentColor)
    }
}

/// Blur + tint in the notch's outline (concave ears, round bottom), with a faint rim of
/// light along the bottom. Plain blur instead of Liquid Glass: its rim can't follow a
/// custom outline, and a masked NSGlassEffectView doesn't render reliably.
private struct NotchGlass: View {
    let outline: NotchShape

    var body: some View {
        ZStack {
            VisualEffectView()
            Color(nsColor: Theme.glassTint)
        }
        .overlay {
            outline.stroke(
                LinearGradient(colors: [.white.opacity(0), .white.opacity(0.18)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1.5
            )
        }
        .clipShape(outline)
    }
}

private struct ExpandedNotch: View {
    let model: NotchModel
    let page: NotchPage
    let notch: CGSize
    let calendar: CalendarService
    let pomodoro: PomodoroTimer
    let settings: Settings
    let show: (NotchPage) -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            strip
            // Pages cross-fade on top of each other, each at its own fixed size. In the plain
            // VStack the outgoing page sat above the incoming one for a moment and both
            // reflowed to the new size, which made the switch jump.
            ZStack(alignment: .top) {
                Group {
                    switch page {
                    case .focus: focusPage
                    case .overview: overviewPage
                    }
                }
                .padding(NotchMetrics.inset)
                .frame(width: NotchMetrics.bodySize(page).width, height: NotchMetrics.bodySize(page).height)
                .id(page)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.98, anchor: .top))
                        .animation(.spring(response: 0.34, dampingFraction: 0.9).delay(0.08)),
                    removal: .opacity.animation(.easeOut(duration: 0.1))
                ))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    /// Menu-bar strip, frosted like the rest; the camera housing sits in its middle.
    private var strip: some View {
        HStack(spacing: 10) {
            Text(Format.day.string(from: Date()))
            Spacer()
            if pomodoro.isRunning {
                Text(pomodoro.phase.rawValue)
            }
            if calendar.timebox != nil {
                // Two pages: swipe sideways with two fingers, or click.
                HStack(spacing: 4) {
                    ForEach(NotchPage.allCases, id: \.self) { p in
                        Capsule()
                            .fill(p == page ? Theme.text : Theme.textSecondary.opacity(0.5))
                            .frame(width: p == page ? 12 : 5, height: 5)
                    }
                }
                .padding(6)
                .contentShape(Rectangle())
                .onTapGesture { show(page == .focus ? .overview : .focus) }
                .padding(-6)
                .animation(.snappy(duration: 0.2), value: page)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, NotchMetrics.inset + 6)
        .frame(height: NotchMetrics.stripHeight(notch))
    }

    @ViewBuilder private var focusPage: some View {
        if let timebox = calendar.timebox {
            HStack(spacing: Theme.gap) {
                TimeboxTile(state: timebox, calendar: calendar)
                // Everything else steps back into a narrow column.
                VStack(spacing: Theme.gap) {
                    PomodoroTile(pomodoro: pomodoro, color: timebox.item.color)
                    UpNextTile(calendar: calendar) { show(.overview) }
                        .frame(height: 84)
                }
                .frame(width: 160)
            }
        } else {
            overviewPage
        }
    }

    private var overviewPage: some View {
        let expanded = model.remindersExpanded || model.pickingLists
        return HStack(alignment: .top, spacing: Theme.gap) {
            // The agenda keeps its place and size, and Today grows over it.
            ZStack(alignment: .topLeading) {
                // Gone, not just see-through: no clicks or hover under the to-dos. It leaves
                // before Today gets there and comes back once Today is nearly out of the way.
                if !expanded {
                    AgendaTile(calendar: calendar, dismiss: dismiss)
                        .padding(.leading, NotchMetrics.todayWidth + Theme.gap)
                        .transition(.asymmetric(
                            insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.16)),
                            removal: .opacity.animation(.easeOut(duration: 0.12))
                        ))
                }
                TodayTile(calendar: calendar, settings: settings, focusMinutes: pomodoro.focusMinutes, expanded: expanded, picking: model.pickingLists, pick: {
                    withAnimation(NotchMetrics.expandAnimation) { model.pickingLists.toggle() }
                    Haptics.tap()
                }, toggle: {
                    withAnimation(NotchMetrics.expandAnimation) { model.remindersExpanded.toggle() }
                    Haptics.tap()
                }, dismiss: dismiss)
                .frame(width: expanded ? NotchMetrics.todayExpandedWidth : NotchMetrics.todayWidth)
            }
            .frame(width: NotchMetrics.todayExpandedWidth, alignment: .topLeading)
            VStack(spacing: Theme.gap) {
                NowTile(calendar: calendar, showTimebox: { show(.focus) }, dismiss: dismiss)
                PomodoroTile(pomodoro: pomodoro, color: timeboxColor)
            }
            .frame(width: NotchMetrics.sideWidth)
        }
    }

    private var timeboxColor: NSColor {
        calendar.timebox?.item.color ?? calendar.agenda.first(where: \.isTimebox)?.color ?? Theme.accent
    }
}

/// Closed notch while a timebox runs: its name and the time left on solid colour, left and
/// right of the camera, with the progress running along below. Turns red for the last
/// stretch and stays red until you answer. Redraws once a minute.
private struct ClosedTimebox: View {
    let state: TimeboxState
    let notch: CGSize
    let hasCamera: Bool

    var body: some View {
        // Minutes counted from the block's end, so number and colour change on time.
        TimelineView(.periodic(from: state.item.end.addingTimeInterval(-24 * 3600), by: 60)) { context in
            let color = state.color(at: context.date)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    block(state.item.title, color: color)
                        .frame(width: NotchMetrics.timeboxWing + (hasCamera ? 0 : notch.width))
                    Spacer(minLength: 0)
                    block(state.timeLabel(at: context.date), color: color, bold: true)
                        .frame(width: NotchMetrics.timeboxWing)
                }
                .frame(height: notch.height)
                ProgressBar(progress: state.progress(at: context.date), track: .white.opacity(0.24), fill: Color(nsColor: color))
                    .frame(height: 3)
                    .padding(.horizontal, NotchMetrics.closedBottomRadius)
                    .padding(.bottom, NotchMetrics.timeboxBar - 3)
            }
            .animation(.easeOut(duration: 0.4), value: state.isDue(at: context.date))
        }
        .padding(.horizontal, NotchMetrics.closedEar)
        .accessibilityElement(children: .combine)
    }

    private func block(_ text: String, color: NSColor, bold: Bool = false) -> some View {
        Text(text)
            .font(.system(size: bold ? 13 : 12, weight: bold ? .bold : .semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(bold ? 0.8 : 1)
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: bold ? .center : .leading)
            .foregroundStyle(Theme.onSolid(color))
            .background(Color(nsColor: color), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .padding(.horizontal, 4)
            .padding(.top, 4)
            .padding(.bottom, 3)
    }
}

/// How a timebox looks at a given moment, shared by the closed and the open notch.
private extension TimeboxState {
    func color(at date: Date) -> NSColor { isDue(at: date) ? Theme.alertNS : item.color }

    func progress(at date: Date) -> Double {
        let total = max(item.end.timeIntervalSince(item.start), 60)
        return min(max(date.timeIntervalSince(item.start) / total, 0), 1)
    }

    /// "24 min", "1:20 h", and "Done?" once it's over.
    func timeLabel(at date: Date) -> String {
        if case .ended = self { return "Done?" }
        // A redraw lands a hair beside the full minute.
        let minutes = max(0, Int(ceil(item.end.timeIntervalSince(date) / 60 - 0.02)))
        return minutes < 60 ? "\(minutes) min" : String(format: "%d:%02d h", minutes / 60, minutes % 60)
    }
}

private struct ProgressBar: View {
    let progress: Double
    let track: Color
    let fill: Color

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(fill).frame(width: max(space.size.height, space.size.width * progress))
            }
        }
    }
}

/// Closed notch while only a Pomodoro runs: a colour tile with the phase on the left wing, a
/// progress ring and the minutes left on the right one. Redraws once a minute.
private struct ClosedPomodoro: View {
    let pomodoro: PomodoroTimer

    var body: some View {
        let color = Theme.accent
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: color))
                .frame(width: 20, height: 20)
                .overlay {
                    Image(systemName: pomodoro.symbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.onSolid(color))
                }
                .frame(width: NotchMetrics.wing)
            Spacer(minLength: 0)
            TimelineView(.everyMinute) { context in
                let remaining = pomodoro.remaining(at: context.date)
                let progress = min(max(1 - remaining / max(pomodoro.phaseDuration, 1), 0), 1)
                HStack(spacing: 4) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.22), lineWidth: 2.5)
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(Color(nsColor: color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 12, height: 12)
                    Text("\(max(0, Int(ceil(remaining / 60))))'")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(.white)
            .frame(width: NotchMetrics.wing)
        }
        .padding(.horizontal, NotchMetrics.closedEar)
    }
}

// MARK: - Tiles

/// One type scale for all tiles, so labels sit in the same spot and size everywhere.
private enum NotchType {
    static let label = Font.system(size: 13, weight: .medium)
    static let big = Font.system(size: 34, weight: .medium)
}

private struct NotchTile<Content: View>: View {
    var fill: Color = Theme.tile
    var padding = EdgeInsets(top: Theme.tilePadding, leading: Theme.tilePadding, bottom: Theme.tilePadding, trailing: Theme.tilePadding)
    /// Click anywhere on the tile (buttons inside it still get their own clicks).
    var action: (() -> Void)?
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusTile, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(fill, in: shape)
            .contentShape(shape)
            .onTapGesture { action?() }
            .hoverLift(subtle: true)
    }
}

/// The to-dos in the picked range and lists (default: due today or overdue, all lists). The
/// header names both and opens the choice right in the tile.
/// Tick the circle to complete one; the timer button (on hover) blocks time for it right
/// now. › (on hover) or "+N more" pulls the tile out over the agenda: wider rows, a second
/// column once one isn't enough, and it scrolls, so every to-do is within reach.
private struct TodayTile: View {
    let calendar: CalendarService
    @Bindable var settings: Settings
    let focusMinutes: Int
    let expanded: Bool
    /// Shows the range and the lists to pick from instead of the to-dos.
    let picking: Bool
    let pick: () -> Void
    let toggle: () -> Void
    let dismiss: () -> Void
    @State private var hovering = false
    /// Index of the to-do under the pointer (see `PointerTracker`).
    @State private var hovered: Int?

    /// Rows that fit below the header in one column.
    private static let rows = 5
    private static let rowHeight: CGFloat = 18
    private static let rowGap: CGFloat = 7

    var body: some View {
        let todos = calendar.todos
        // Folded, the last slot says how many more there are. Pulled out, all of them scroll,
        // under a heading per group (none if they're all alike).
        let hidden = !expanded && todos.count > Self.rows ? todos.count - (Self.rows - 1) : 0
        let grouped = expanded && Set(todos.map(\.group)).count > 1
        let entries = Self.entries(Array(todos.prefix(todos.count - hidden)), grouped: grouped)
        let columns = Self.columns(entries, split: expanded)
        let scrolls = columns[0].count > Self.rows || columns.count > 1
        let overdue = todos.count { $0.group == .overdue }

        NotchTile(action: {
            if picking { return pick() } // a click beside the lists: done
            CalendarService.openApp("com.apple.reminders")
            dismiss()
        }) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 8) {
                            scopeButton {
                                HStack(spacing: 5) {
                                    Text(settings.todoScope.title)
                                    if !picking {
                                        Text("\(todos.count)")
                                            .monospacedDigit()
                                            .foregroundStyle(Theme.textSecondary)
                                            .contentTransition(.numericText())
                                    }
                                }
                                .font(NotchType.label)
                            }
                            if !picking, expanded || (hovering && !todos.isEmpty) {
                                expandButton
                            }
                        }
                        .frame(height: 18)
                        HStack(spacing: 8) {
                            scopeButton {
                                HStack(spacing: 3) {
                                    Text(listsTitle)
                                    Image(systemName: picking ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
                                }
                                .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer(minLength: 0)
                            // They're on top of the list; the rows stay free for their titles.
                            if !picking, !grouped, overdue > 0 {
                                Text("\(overdue) overdue").foregroundStyle(Theme.alert).fixedSize()
                            }
                        }
                        .font(.system(size: 11))
                    }
                    if picking {
                        PillPicker(selection: $settings.todoScope, options: TodoScope.allCases, label: \.label)
                    }
                }
                if picking {
                    choice
                } else {
                    ScrollView(.vertical, showsIndicators: scrolls) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(columns.indices, id: \.self) { column in
                                let first = column == 0 ? 0 : columns[0].count
                                VStack(alignment: .leading, spacing: Self.rowGap) {
                                    ForEach(Array(columns[column].enumerated()), id: \.element.id) { offset, entry in
                                        switch entry {
                                        case .heading(let group):
                                            Text(group.rawValue)
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(group == .overdue ? Theme.alert : Theme.textSecondary)
                                                .frame(height: Self.rowHeight, alignment: .bottomLeading)
                                        case .todo(let todo):
                                            TodoRow(todo: todo, detailed: expanded, hovering: hovered == first + offset) {
                                                calendar.complete(reminderID: todo.id)
                                            } timebox: {
                                                calendar.startTimebox(title: todo.title, minutes: focusMinutes, reminderID: todo.id)
                                            }
                                        }
                                    }
                                    if hidden > 0 { moreRow(hidden) }
                                    if column == 0, todos.count < Self.rows, calendar.todosOutOfRange > 0 { outOfRangeRow }
                                }
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                // The second column comes in once the tile has nearly grown, and
                                // goes at once when it shrinks.
                                .transition(.asymmetric(
                                    insertion: .opacity.animation(.easeOut(duration: 0.2).delay(column == 0 ? 0 : 0.16)),
                                    removal: .opacity.animation(.easeOut(duration: 0.1))
                                ))
                            }
                        }
                        // Half a gap above and below belongs to each row, so there's no dead strip.
                        .background {
                            GeometryReader { geometry in
                                PointerTracker { point in
                                    let index = point.flatMap { point -> Int? in
                                        let column = columns.count > 1 && point.x > geometry.size.width / 2 ? 1 : 0
                                        let row = Int(point.y / (Self.rowHeight + Self.rowGap))
                                        guard columns[column].indices.contains(row) else { return nil }
                                        return column == 0 ? row : columns[0].count + row
                                    }
                                    guard index != hovered else { return }
                                    Log.notch.debug("to-do under the pointer: \(index.map { $0 + 1 } ?? 0)")
                                    withAnimation(.snappy(duration: 0.15)) { hovered = index }
                                }
                            }
                            .padding(.vertical, -Self.rowGap / 2)
                        }
                        .padding(.bottom, scrolls ? Theme.tilePadding : 0)
                    }
                    .scrollDisabled(!scrolls)
                    // Down to the tile's edge, so the next row peeks in and shows there's more.
                    .padding(.bottom, scrolls ? -Theme.tilePadding : 0)
                }
                if !calendar.hasReminderAccess {
                    Text("Reminders not connected").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
            }
            .animation(.snappy(duration: 0.25), value: todos.map(\.id))
            .foregroundStyle(Theme.text)
        }
        .background(HoverTracker { inside in withAnimation(.snappy(duration: 0.15)) { hovering = inside } })
    }

    /// A line of the list: a to-do or the heading of a group. All equally tall, which keeps
    /// the columns level and the row under the pointer easy to work out.
    private enum Entry: Identifiable {
        case heading(TodoItem.Group), todo(TodoItem)

        var id: String {
            switch self {
            case .heading(let group): "heading." + group.rawValue
            case .todo(let todo): todo.id
            }
        }

        var isHeading: Bool { if case .heading = self { true } else { false } }
    }

    private static func entries(_ todos: [TodoItem], grouped: Bool) -> [Entry] {
        var entries: [Entry] = []
        var group: TodoItem.Group?
        for todo in todos {
            if grouped, todo.group != group { entries.append(.heading(todo.group)) }
            group = todo.group
            entries.append(.todo(todo))
        }
        return entries
    }

    /// Two columns once one isn't enough. A heading never ends up last in the first, and a
    /// group that runs on into the second gets its heading there again.
    private static func columns(_ entries: [Entry], split: Bool) -> [[Entry]] {
        guard split, entries.count > rows else { return [entries] }
        var first = max(rows, (entries.count + 1) / 2)
        if entries[first - 1].isHeading { first -= 1 }
        var second = Array(entries[first...])
        if entries[0].isHeading, case .todo(let todo) = second[0] { second.insert(.heading(todo.group), at: 0) }
        return [Array(entries[..<first]), second]
    }

    /// Range and lists: a click on either opens the choice, another one closes it.
    private func scopeButton(@ViewBuilder label: () -> some View) -> some View {
        Button(action: pick) { label().lineLimit(1).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help(picking ? "Done" : "Pick your lists and how far to look ahead")
    }

    private var listsTitle: String {
        let picked = calendar.pickedLists
        guard let id = picked.first else { return "All lists" }
        return picked.count > 1 ? "\(picked.count) lists" : calendar.reminderLists.first { $0.id == id }?.title ?? ""
    }

    /// The lists (the range sits in the header); stays open, so several can be picked in a row.
    private var choice: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                ReminderListPicker(calendar: calendar).padding(.bottom, Theme.tilePadding)
            }
            // With many lists the picked one can sit further down.
            .onAppear {
                if let first = calendar.reminderLists.first(where: { calendar.pickedLists.contains($0.id) }) {
                    proxy.scrollTo(first.id, anchor: .center)
                }
            }
        }
        // Down to the tile's edge, like the to-dos.
        .padding(.bottom, -Theme.tilePadding)
        .transition(.opacity)
    }

    /// Open to-dos the range leaves out; a click widens it to all of them.
    private var outOfRangeRow: some View {
        Button {
            settings.todoScope = .all
            Haptics.tap()
        } label: {
            HStack(spacing: 4) {
                Text("+\(calendar.todosOutOfRange) later or undated").font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(Theme.textSecondary)
            .frame(height: Self.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show all of them, whenever they're due")
    }

    /// › pulls the tile out, ‹ pushes it back.
    private var expandButton: some View {
        Button(action: toggle) {
            Image(systemName: expanded ? "chevron.left" : "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .frame(width: 20, height: 18)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(expanded ? "Show less" : "Show more")
        .transition(.opacity.combined(with: .scale(scale: 0.8)))
    }

    /// "+N more" pulls the tile out, where all of them are.
    private func moreRow(_ count: Int) -> some View {
        Button(action: toggle) {
            HStack(spacing: 4) {
                Text("+\(count) more").font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(Theme.textSecondary)
            .frame(height: Self.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show them all")
    }
}

private struct TodoRow: View {
    let todo: TodoItem
    /// Pulled out there's room for the day of overdue ones, too; folded, the title gets it.
    let detailed: Bool
    let hovering: Bool
    let complete: () -> Void
    let timebox: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            CheckCircle(color: todo.color, action: complete)
            HStack(spacing: 6) {
                Text(todo.title).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 0)
                if let when = todo.when, detailed || todo.group != .overdue {
                    Text(when)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(todo.group == .overdue ? Theme.alert : Theme.textSecondary)
                        .fixedSize()
                }
            }
            // The timer button lies on top and the text fades out below it, so nothing shifts.
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: hovering ? 14 : 0)
                    Color.clear.frame(width: hovering ? 22 : 0)
                }
            }
            .overlay(alignment: .trailing) {
                if hovering {
                    Button(action: timebox) {
                        Image(systemName: "timer")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 20, height: 18)
                            .background(Theme.tile, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Timebox it – block time for this, starting now")
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
        }
        .frame(height: 18)
        .contentShape(Rectangle())
    }
}

/// Reminder tick: the ring fills with a check, then the reminder is completed.
private struct CheckCircle: View {
    let color: NSColor
    var size: CGFloat = 14
    let action: () -> Void
    @State private var checked = false

    var body: some View {
        Button {
            guard !checked else { return }
            withAnimation(.snappy(duration: 0.2)) { checked = true }
            Haptics.tap()
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                action()
            }
        } label: {
            ZStack {
                Circle().strokeBorder(Color(nsColor: color).opacity(0.7), lineWidth: 1.2)
                Circle().fill(Color(nsColor: color)).scaleEffect(checked ? 1 : 0.2).opacity(checked ? 1 : 0)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.55, weight: .bold))
                    .foregroundStyle(Theme.onSolid(color))
                    .opacity(checked ? 1 : 0)
            }
            .frame(width: size, height: size)
            .contentShape(Circle().inset(by: -4))
        }
        .buttonStyle(.plain)
    }
}

private struct AgendaTile: View {
    let calendar: CalendarService
    let dismiss: () -> Void

    var body: some View {
        // Blocks sit 6 pt from the edge, so their radius (10) stays concentric with the tile (16).
        NotchTile(padding: EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 6), action: openCalendar) {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if !calendar.allDay.isEmpty {
                    AllDayRow(items: calendar.allDay) { show($0) }
                }
                if calendar.agenda.isEmpty {
                    Text(calendar.hasEventAccess ? "Nothing on the calendar today. Enjoy." : "Calendar not connected – hop into Settings")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.top, 8)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: Theme.gap) {
                                ForEach(calendar.agenda) { item in
                                    AgendaRow(item: item, calendar: calendar) { show(item) }
                                        .id(item.id)
                                }
                            }
                        }
                        .onAppear {
                            // Start roughly at "now": first item that hasn't ended yet.
                            if let next = calendar.agenda.first(where: { $0.end > Date().addingTimeInterval(-3600) }) {
                                proxy.scrollTo(next.id, anchor: .top)
                            }
                        }
                    }
                }
            }
        }
    }

    private func show(_ item: AgendaItem) {
        calendar.show(item)
        dismiss()
    }

    private func openCalendar() {
        CalendarService.openApp("com.apple.iCal")
        dismiss()
    }
}

/// All-day events as slim chips above the timeline.
private struct AllDayRow: View {
    let items: [AgendaItem]
    private let limit = 3
    let show: (AgendaItem) -> Void

    var body: some View {
        HStack(spacing: Theme.gap) {
            ForEach(items.prefix(limit)) { item in
                Text(item.title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .foregroundStyle(Theme.calendarText(item.color))
                    .background(Theme.calendarFill(item.color), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .onTapGesture { show(item) }
            }
            if items.count > limit {
                Text("+\(items.count - limit)").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.top, 4)
    }
}

private struct AgendaRow: View {
    let item: AgendaItem
    let calendar: CalendarService
    let show: () -> Void

    var body: some View {
        let now = item.isNow(Date())
        HStack(alignment: .top, spacing: 8) {
            Text(Format.time.string(from: now ? Date() : item.start))
                .font(.system(size: 12))
                .foregroundStyle(now ? Theme.alert : Theme.textSecondary)
                .frame(width: 40, alignment: .leading)
                .padding(.top, item.kind == .reminder ? 5 : topPadding)
            if item.kind == .reminder {
                ReminderRow(item: item, open: show) { calendar.complete(reminderID: item.id) }
            } else {
                EventBlock(item: item, isNow: now)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: show)
            }
        }
    }

    private var topPadding: CGFloat {
        switch Length(minutes: item.minutes) {
        case .xs: 5
        case .s: 9
        case .m, .l: 8
        }
    }
}

/// Height by duration, deliberately not proportional.
enum Length {
    case xs, s, m, l

    init(minutes: Int) {
        switch minutes {
        case ...15: self = .xs
        case ...60: self = .s
        case ...120: self = .m
        default: self = .l
        }
    }

    var height: CGFloat {
        switch self {
        case .xs: 26
        case .s: 34
        case .m: 50
        case .l: 72
        }
    }

    var showsRange: Bool { self == .m || self == .l }
}

private struct EventBlock: View {
    let item: AgendaItem
    let isNow: Bool

    var body: some View {
        let length = Length(minutes: item.minutes)
        let foreground = isNow ? Theme.onSolid(item.color) : Theme.calendarText(item.color)
        HStack(alignment: length.showsRange ? .top : .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13, weight: isNow ? .medium : .regular))
                    .lineLimit(1)
                if length.showsRange {
                    Text("\(Format.time.string(from: item.start))–\(Format.time.string(from: item.end))")
                        .font(.system(size: 12))
                        .opacity(0.7)
                }
            }
            Spacer(minLength: 8)
            Text(isNow ? "now" : "\(item.minutes)'").font(.system(size: 13))
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 10)
        .padding(.vertical, length == .xs ? 4 : 7)
        .frame(maxWidth: .infinity, minHeight: length.height, maxHeight: length.height, alignment: length.showsRange ? .top : .center)
        .background(isNow ? Color(nsColor: item.color) : Theme.calendarFill(item.color), in: RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous))
    }
}

private struct ReminderRow: View {
    let item: AgendaItem
    let open: () -> Void
    let complete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            CheckCircle(color: item.color, size: 12, action: complete)
            Text(item.title).font(.system(size: 13)).lineLimit(1)
            Spacer()
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }
}

private struct NowTile: View {
    let calendar: CalendarService
    let showTimebox: () -> Void
    let dismiss: () -> Void

    var body: some View {
        // Redraws once a minute, and only while the notch is open.
        TimelineView(.everyMinute) { context in
            let current = calendar.agenda.first { $0.isNow(context.date) }
            let color = current?.color ?? Theme.accent
            NotchTile(fill: current == nil ? Theme.tile : Color(nsColor: color), action: {
                if current?.isTimebox == true, calendar.timebox != nil { return showTimebox() }
                if let current { calendar.show(current) } else { CalendarService.openApp("com.apple.iCal") }
                dismiss()
            }) {
                VStack(alignment: .leading, spacing: 6) {
                    if let current {
                        Text("until \(Format.time.string(from: current.end))").font(NotchType.label)
                        Text("\(Int(ceil(current.end.timeIntervalSince(context.date) / 60)))'")
                            .font(NotchType.big)
                            .tracking(-1)
                    } else {
                        Text("Free").font(NotchType.label)
                        Text(nextLabel(at: context.date)).font(.system(size: 13)).lineLimit(2)
                    }
                }
                .foregroundStyle(current == nil ? Theme.text : Theme.onSolid(color))
            }
            .frame(height: 96)
        }
    }

    private func nextLabel(at date: Date) -> String {
        guard let next = calendar.agenda.first(where: { $0.kind == .event && $0.start > date }) else { return "Quitting time in sight" }
        return "\(Format.time.string(from: next.start)) \(next.title)"
    }
}

/// Focus page, beside the timebox: what's next and how many to-dos wait. A click shows it all.
private struct UpNextTile: View {
    let calendar: CalendarService
    let showAll: () -> Void

    var body: some View {
        NotchTile(action: showAll) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Up next").font(NotchType.label)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textSecondary)
                }
                Text(next).font(.system(size: 13))
                Text("\(calendar.todos.count) to-dos").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            .lineLimit(1)
        }
        .help("Agenda and to-dos (or swipe sideways)")
    }

    private var next: String {
        guard let next = calendar.agenda.first(where: { $0.kind == .event && $0.start > Date() }) else { return "Nothing else today" }
        return "\(Format.time.string(from: next.start)) \(next.title)"
    }
}

/// Focus page: the running timebox takes the stage, with the time left as the biggest thing
/// in the notch. ✓ ends it, +15 extends it, → moves it to a free gap later today or tomorrow.
/// Red for the last stretch and once it's over, when the same three wait for you.
private struct TimeboxTile: View {
    let state: TimeboxState
    let calendar: CalendarService
    @State private var moving = false

    var body: some View {
        let item = state.item
        // Seconds, but only while the notch is open.
        TimelineView(.periodic(from: item.start, by: 1)) { context in
            let now = context.date
            let color = state.color(at: now)
            let foreground = Theme.onSolid(color)
            NotchTile(fill: Color(nsColor: color), padding: EdgeInsets(top: 16, leading: 18, bottom: 16, trailing: 18)) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title)
                        .font(.system(size: 20, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle(at: now))
                        .font(.system(size: 12, weight: .medium))
                        .opacity(0.8)
                        .padding(.top, 2)
                    Spacer(minLength: 0)
                    Text(isEnded ? "Time's up!" : clock(item.end.timeIntervalSince(now)))
                        .font(.system(size: 54, weight: .semibold).monospacedDigit())
                        .tracking(isEnded ? -1 : -2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    ProgressBar(progress: state.progress(at: now), track: foreground.opacity(0.24), fill: foreground)
                        .frame(height: 8)
                    HStack(spacing: Theme.gap) {
                        if moving {
                            action("Later today", symbol: "clock.arrow.circlepath", ink: foreground) { move(.laterToday) }
                            action("Tomorrow", symbol: "sunrise", ink: foreground) { move(.tomorrow) }
                            action(nil, symbol: "xmark", ink: foreground) { withAnimation(.snappy(duration: 0.2)) { moving = false } }
                        } else {
                            action("Done", symbol: "checkmark", ink: foreground) { calendar.finishTimebox(item) }
                            action("+15 min", symbol: "goforward.15", ink: foreground) { calendar.extendTimebox(item) }
                            action("Move", symbol: "arrow.right", ink: foreground) { withAnimation(.snappy(duration: 0.2)) { moving = true } }
                        }
                    }
                    .padding(.top, 12)
                    .transition(.opacity)
                }
                .foregroundStyle(foreground)
            }
            .animation(.easeOut(duration: 0.4), value: state.isDue(at: now))
        }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }

    private var isEnded: Bool {
        if case .ended = state { return true }
        return false
    }

    private func move(_ target: CalendarService.MoveTarget) {
        let item = state.item
        guard let start = calendar.moveTimebox(item, to: target) else {
            Toast.shared.failed("Couldn't move “\(item.title)”. Is the Timebox calendar still there?")
            return
        }
        let day = Calendar.current.isDateInToday(start) ? "" : "tomorrow, "
        Toast.shared.done(Outcome(title: "Moved to \(day)\(Format.time.string(from: start))", detail: item.title))
        moving = false
    }

    private func subtitle(at date: Date) -> String {
        let item = state.item
        let times = "\(Format.time.string(from: item.start))–\(Format.time.string(from: item.end))"
        if isEnded { return "Nice one – done, or 15 more?" }
        return state.isDue(at: date) ? "Almost there · \(times)" : "Timebox · \(times)"
    }

    private func help(for symbol: String) -> String {
        switch symbol {
        case "checkmark": "Done – ends the block and ticks off its reminder"
        case "goforward.15": "15 more minutes"
        case "arrow.right": "Move – to a free slot later today or tomorrow"
        default: ""
        }
    }

    private func action(_ title: String?, symbol: String, ink: Color, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                if let title { Text(title).font(.system(size: 12, weight: .medium)) }
            }
            .padding(.horizontal, title == nil ? 0 : 10)
            .frame(minWidth: 30, minHeight: 30)
            .background(ink.opacity(0.18), in: RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help(for: symbol))
    }
}

private struct PomodoroTile: View {
    let pomodoro: PomodoroTimer
    let color: NSColor
    /// Bumped on every click, so the tile answers with a little squeeze.
    @State private var presses = 0

    var body: some View {
        let ink = Theme.calendarText(color)
        // The whole tile starts and pauses it.
        NotchTile(fill: Theme.calendarFill(color), action: {
            pomodoro.toggle()
            presses += 1
            Haptics.tap()
        }) {
            VStack(alignment: .leading) {
                HStack(alignment: .top) {
                    Text(pomodoro.phase.rawValue).font(NotchType.label)
                    Spacer()
                    // A solid button, so it reads as one: the symbol in the tile's own colour.
                    Image(systemName: pomodoro.isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(nsColor: color))
                        .offset(x: pomodoro.isRunning ? 0 : 1) // the triangle looks off-centre otherwise
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 28, height: 28)
                        .background(ink, in: Circle())
                        .symbolEffect(.bounce, value: presses)
                        .alignmentGuide(.top) { $0[.top] + 6 }
                        .help(pomodoro.isRunning ? "Pause" : "Start")
                }
                Spacer(minLength: 0)
                HStack(alignment: .lastTextBaseline) {
                    // Seconds only tick while the notch is open and the timer runs.
                    TimelineView(.animation(minimumInterval: 1, paused: !pomodoro.isRunning)) { context in
                        Text(clock(pomodoro.remaining(at: context.date)))
                            .font(.system(size: 22, weight: .medium).monospacedDigit())
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach(0..<pomodoro.roundsUntilLongBreak, id: \.self) { index in
                            Circle()
                                .fill(index < pomodoro.roundInCycle ? Color(nsColor: color) : .clear)
                                .overlay(Circle().strokeBorder(Theme.calendarText(color), lineWidth: index < pomodoro.roundInCycle ? 0 : 1.5))
                                .frame(width: 8, height: 8)
                        }
                    }
                }
            }
            .foregroundStyle(ink)
        }
        .keyframeAnimator(initialValue: 1.0, trigger: presses) { tile, scale in
            tile.scaleEffect(scale)
        } keyframes: { _ in
            CubicKeyframe(0.95, duration: 0.08)
            SpringKeyframe(1.0, duration: 0.35, spring: .bouncy)
        }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
