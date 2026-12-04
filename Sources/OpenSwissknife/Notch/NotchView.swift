import SwiftUI

/// Pages of the open notch. With a timebox running it opens on `focus`; a two-finger
/// swipe sideways switches to the full `overview`.
enum NotchPage: Int, CaseIterable {
    case focus, overview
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
    /// Width of each "wing" beside the hardware notch while a timebox or Pomodoro runs.
    static let wing: CGFloat = 46
    /// Room around the open notch for its shadow.
    static let shadowSide: CGFloat = 34
    static let shadowBottom: CGFloat = 44

    static func bodySize(_ page: NotchPage) -> CGSize {
        switch page {
        case .overview: CGSize(width: 690, height: 222)
        case .focus: CGSize(width: 520, height: 132)
        }
    }

    /// Menu-bar strip of the open notch (date, Pomodoro phase). At least 32 pt, so the
    /// text has room on screens without a notch too.
    static func stripHeight(_ notch: CGSize) -> CGFloat {
        max(notch.height, 32)
    }

    /// `activity`: a timebox or Pomodoro runs, so the closed notch grows wings for it.
    static func shapeSize(_ state: NotchState, page: NotchPage, notch: CGSize, activity: Bool = false) -> CGSize {
        let wings = activity ? 2 * wing : 0
        return switch state {
        case .closed:
            CGSize(width: notch.width + 2 * closedEar + wings, height: notch.height)
        case .hovered:
            CGSize(width: notch.width + 2 * closedEar + wings + hoverGrow.width, height: notch.height + hoverGrow.height)
        case .open:
            CGSize(width: bodySize(page).width + 2 * openEar, height: stripHeight(notch) + bodySize(page).height)
        }
    }

    /// Window size: only as big as the state needs, so it never blocks clicks below it.
    static func panelSize(_ state: NotchState, page: NotchPage, notch: CGSize, activity: Bool = false) -> CGSize {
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

            if !open, model.activity {
                ClosedActivity(calendar: calendar, pomodoro: pomodoro)
                    .frame(width: shape.width, height: notch.height)
                    .transition(.opacity.animation(.easeOut(duration: 0.2).delay(0.08)))
            }

            if open {
                ExpandedNotch(page: model.page, notch: notch, calendar: calendar, pomodoro: pomodoro, dismiss: dismiss)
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
    let page: NotchPage
    let notch: CGSize
    let calendar: CalendarService
    let pomodoro: PomodoroTimer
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
                // Two pages: swipe sideways with two fingers.
                HStack(spacing: 4) {
                    ForEach(NotchPage.allCases, id: \.self) { p in
                        Capsule()
                            .fill(p == page ? Theme.text : Theme.textSecondary.opacity(0.5))
                            .frame(width: p == page ? 12 : 5, height: 5)
                    }
                }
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
                PomodoroTile(pomodoro: pomodoro, color: timebox.item.color)
                    .frame(width: 150)
            }
        } else {
            overviewPage
        }
    }

    private var overviewPage: some View {
        HStack(alignment: .top, spacing: Theme.gap) {
            TodayTile(calendar: calendar, focusMinutes: pomodoro.focusMinutes, dismiss: dismiss)
                .frame(width: 180)
            AgendaTile(calendar: calendar, dismiss: dismiss)
            VStack(spacing: Theme.gap) {
                NowTile(calendar: calendar, dismiss: dismiss)
                PomodoroTile(pomodoro: pomodoro, color: timeboxColor)
            }
            .frame(width: 160)
        }
    }

    private var timeboxColor: NSColor {
        calendar.timebox?.item.color ?? calendar.agenda.first(where: \.isTimebox)?.color ?? Theme.accent
    }
}

/// Closed notch while a timebox or Pomodoro runs: a colour tile with the phase on the left
/// wing, a progress ring and the minutes left on the right one. Redraws once a minute.
private struct ClosedActivity: View {
    let calendar: CalendarService
    let pomodoro: PomodoroTimer

    var body: some View {
        let timebox = calendar.timebox
        let ended = if case .ended = timebox { true } else { false }
        let color = timebox?.item.color ?? Theme.accent
        let symbol = ended ? "flag.checkered" : (pomodoro.isRunning ? pomodoro.symbol : "timer")
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: color))
                .frame(width: 20, height: 20)
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.onSolid(color))
                }
                .frame(width: NotchMetrics.wing)
            Spacer(minLength: 0)
            Group {
                if ended {
                    Text("Done?").font(.system(size: 12, weight: .medium))
                } else {
                    TimelineView(.everyMinute) { context in
                        let (progress, minutes) = status(at: context.date)
                        HStack(spacing: 4) {
                            ZStack {
                                Circle().stroke(.white.opacity(0.22), lineWidth: 2.5)
                                Circle()
                                    .trim(from: 0, to: progress)
                                    .stroke(Color(nsColor: color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                            }
                            .frame(width: 12, height: 12)
                            Text("\(minutes)'")
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .frame(width: NotchMetrics.wing)
        }
        .padding(.horizontal, NotchMetrics.closedEar)
    }

    /// Progress and minutes left: of the timebox if one runs, else of the Pomodoro phase.
    private func status(at date: Date) -> (Double, Int) {
        if let item = calendar.timebox?.item {
            let total = max(item.end.timeIntervalSince(item.start), 60)
            let progress = min(max(date.timeIntervalSince(item.start) / total, 0), 1)
            return (progress, max(0, Int(ceil(item.end.timeIntervalSince(date) / 60))))
        }
        let remaining = pomodoro.remaining(at: date)
        let progress = 1 - remaining / max(pomodoro.phaseDuration, 1)
        return (min(max(progress, 0), 1), max(0, Int(ceil(remaining / 60))))
    }
}

// MARK: - Tiles

/// One type scale for all tiles, so labels sit in the same spot and size everywhere.
private enum NotchType {
    static let label = Font.system(size: 13, weight: .medium)
    static let big = Font.system(size: 34, weight: .medium)
    /// Lifts a big number so its digits start level with a label's capitals next to it,
    /// not with its taller line box.
    static let bigCapOffset: CGFloat = 5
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

/// Reminders due today (or overdue) without a time. Tick the circle to complete one;
/// the timer button (on hover) blocks time for it right now.
private struct TodayTile: View {
    let calendar: CalendarService
    let focusMinutes: Int
    let dismiss: () -> Void

    var body: some View {
        NotchTile(action: {
            CalendarService.openApp("com.apple.reminders")
            dismiss()
        }) {
            VStack(alignment: .leading, spacing: 8) {
                // Label top left like on every tile, the count up in the top right corner.
                HStack(alignment: .top) {
                    Text("Today").font(NotchType.label)
                    Spacer()
                    Text("\(calendar.todos.count)")
                        .font(NotchType.big)
                        .tracking(-1)
                        .contentTransition(.numericText())
                        .alignmentGuide(.top) { $0[.top] + NotchType.bigCapOffset }
                }
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(calendar.todos.prefix(5)) { todo in
                        TodoRow(todo: todo) {
                            calendar.complete(reminderID: todo.id)
                        } timebox: {
                            calendar.startTimebox(title: todo.title, minutes: focusMinutes, reminderID: todo.id)
                        }
                    }
                    if !calendar.hasReminderAccess {
                        Text("Reminders not connected").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    }
                }
                .animation(.snappy(duration: 0.25), value: calendar.todos.map(\.id))
            }
            .foregroundStyle(Theme.text)
        }
    }
}

private struct TodoRow: View {
    let todo: TodoItem
    let complete: () -> Void
    let timebox: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 7) {
            CheckCircle(color: todo.color, action: complete)
            Text(todo.title)
                .font(.system(size: 13))
                .lineLimit(1)
            Spacer(minLength: 2)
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
            } else if todo.overdue {
                Circle().fill(Theme.alert).frame(width: 5, height: 5)
            }
        }
        .frame(height: 18)
        .contentShape(Rectangle())
        .background(HoverTracker { inside in withAnimation(.snappy(duration: 0.15)) { hovering = inside } })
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
                Circle().strokeBorder(Color(nsColor: color), lineWidth: 1.5)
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
    let show: (AgendaItem) -> Void

    var body: some View {
        HStack(spacing: Theme.gap) {
            ForEach(items.prefix(3)) { item in
                Text(item.title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .foregroundStyle(Theme.calendarText(item.color))
                    .background(Theme.calendarFill(item.color), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .onTapGesture { show(item) }
            }
            if items.count > 3 {
                Text("+\(items.count - 3)").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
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
    let dismiss: () -> Void

    var body: some View {
        // Redraws once a minute, and only while the notch is open.
        TimelineView(.everyMinute) { context in
            let current = calendar.agenda.first { $0.isNow(context.date) }
            let color = current?.color ?? Theme.accent
            NotchTile(fill: current == nil ? Theme.tile : Color(nsColor: color), action: {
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

/// Focus page: the running timebox, big. ✓ ends it, +15 extends it, → moves it to a
/// free gap later today or tomorrow. When it's over the same three wait for you.
private struct TimeboxTile: View {
    let state: TimeboxState
    let calendar: CalendarService
    @State private var moving = false

    var body: some View {
        let item = state.item
        let foreground = Theme.onSolid(item.color)
        TimelineView(.everyMinute) { context in
            let now = context.date
            let total = max(item.end.timeIntervalSince(item.start), 60)
            let progress = min(max(now.timeIntervalSince(item.start) / total, 0), 1)
            let left = max(0, Int(ceil(item.end.timeIntervalSince(now) / 60)))
            NotchTile(fill: Color(nsColor: item.color)) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.title)
                            .font(.system(size: 18, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if case .running = state {
                            Text("\(left)'")
                                .font(.system(size: 26, weight: .medium))
                                .tracking(-1)
                                .contentTransition(.numericText())
                        }
                    }
                    Text(subtitle(left: left))
                        .font(.system(size: 12))
                        .opacity(0.75)
                    Spacer(minLength: 6)
                    HStack(spacing: Theme.gap) {
                        if moving {
                            Spacer(minLength: 0)
                            action("Later today", symbol: "clock.arrow.circlepath") { move(.laterToday) }
                            action("Tomorrow", symbol: "sunrise") { move(.tomorrow) }
                            action(nil, symbol: "xmark") { withAnimation(.snappy(duration: 0.2)) { moving = false } }
                        } else {
                            if case .running = state {
                                ZStack(alignment: .leading) {
                                    Capsule().fill(foreground.opacity(0.22))
                                    Capsule().fill(foreground).frame(maxWidth: .infinity).scaleEffect(x: progress, anchor: .leading)
                                }
                                .frame(height: 6)
                                .padding(.trailing, 4)
                            } else {
                                Spacer(minLength: 0)
                            }
                            action(isEnded ? "Done" : nil, symbol: "checkmark") { calendar.finishTimebox(item) }
                            action(isEnded ? "+15 min" : nil, symbol: "goforward.15") { calendar.extendTimebox(item) }
                            action(isEnded ? "Move" : nil, symbol: "arrow.right") { withAnimation(.snappy(duration: 0.2)) { moving = true } }
                        }
                    }
                    .transition(.opacity)
                }
                .foregroundStyle(foreground)
            }
        }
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

    private func subtitle(left: Int) -> String {
        let item = state.item
        switch state {
        case .running: return "Timebox · \(Format.time.string(from: item.start))–\(Format.time.string(from: item.end))"
        case .ended: return "Time's up! Nice one – done, or 15 more?"
        }
    }

    private func help(for symbol: String) -> String {
        switch symbol {
        case "checkmark": "Done – ends the block and ticks off its reminder"
        case "goforward.15": "15 more minutes"
        case "arrow.right": "Move – to a free slot later today or tomorrow"
        default: ""
        }
    }

    private func action(_ title: String?, symbol: String, perform: @escaping () -> Void) -> some View {
        let foreground = Theme.onSolid(state.item.color)
        return Button(action: perform) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                if let title { Text(title).font(.system(size: 12, weight: .medium)) }
            }
            .padding(.horizontal, title == nil ? 0 : 10)
            .frame(minWidth: 28, minHeight: 26)
            .background(foreground.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
