import AppKit
import EventKit
import Observation

struct AgendaItem: Identifiable, Equatable {
    enum Kind { case event, reminder }

    let id: String
    let title: String
    let start: Date
    let end: Date
    let color: NSColor
    let calendarTitle: String
    let kind: Kind
    /// EventKit's event id, for "show in Calendar" and for editing timeboxes.
    var eventID: String?
    /// A timebox planned from a reminder links back to it.
    var url: URL?
    var isAllDay = false

    var minutes: Int { max(0, Int(end.timeIntervalSince(start) / 60)) }
    var isTimebox: Bool { calendarTitle.localizedCaseInsensitiveCompare("Timebox") == .orderedSame }

    func isNow(_ date: Date) -> Bool { kind == .event && !isAllDay && start <= date && date < end }

    /// The reminder a timebox was planned from (see `CalendarService.startTimebox`).
    var linkedReminderID: String? {
        guard let url, url.scheme == CalendarService.reminderLinkScheme else { return nil }
        return url.lastPathComponent
    }
}

/// A timebox that runs right now, or one that just ended and waits for ✓ or +15.
enum TimeboxState: Equatable {
    case running(AgendaItem)
    case ended(AgendaItem)

    var item: AgendaItem {
        switch self {
        case .running(let item), .ended(let item): item
        }
    }
}

struct TodoItem: Identifiable {
    let id: String
    let title: String
    let overdue: Bool
    let color: NSColor
}

/// Snapshot that can safely leave EventKit's background queue.
private struct ReminderSnapshot: Sendable {
    let id: String
    let title: String
    let due: Date?
    let hasTime: Bool
    let rgba: [Double]
}

/// Reads today's events and reminders straight from EventKit, colours included.
/// Event-driven: reloads only when `EKEventStoreChanged` fires.
@MainActor
@Observable
final class CalendarService {
    private(set) var agenda: [AgendaItem] = []
    private(set) var todos: [TodoItem] = []
    private(set) var eventStatus = EKEventStore.authorizationStatus(for: .event)
    private(set) var reminderStatus = EKEventStore.authorizationStatus(for: .reminder)
    private(set) var hasTimeboxCalendar = false
    /// All-day events, shown as a slim row above the agenda.
    private(set) var allDay: [AgendaItem] = []
    private(set) var timebox: TimeboxState?
    /// Called when a timebox starts or ends (notch peek, Pomodoro coupling).
    @ObservationIgnored var onTimeboxChange: ((TimeboxState?) -> Void)?
    @ObservationIgnored private var boundaryTimer: Timer?
    /// How long a finished timebox keeps offering ✓ · +15.
    private static let endedGrace: TimeInterval = 15 * 60
    nonisolated static let reminderLinkScheme = "x-apple-reminderkit"

    var hasEventAccess: Bool { eventStatus == .fullAccess }
    var hasReminderAccess: Bool { reminderStatus == .fullAccess }

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var changeObserver: NSObjectProtocol?
    @ObservationIgnored private var dayObserver: NSObjectProtocol?

    /// `prompt: false` on the very first launch: the onboarding asks for access
    /// with some context instead of a system dialog popping up out of nowhere.
    func start(prompt: Bool) async {
        if prompt {
            _ = await requestAccess(to: .event)
            _ = await requestAccess(to: .reminder)
        }
        refreshStatus()

        changeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.reload() }
        }
        dayObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.reload() }
        }
        await reload()
    }

    func refreshStatus() {
        eventStatus = EKEventStore.authorizationStatus(for: .event)
        reminderStatus = EKEventStore.authorizationStatus(for: .reminder)
    }

    /// Called from the onboarding / settings. Returns whether access was granted.
    @discardableResult
    func requestEventAccess() async -> Bool {
        let granted = await requestAccess(to: .event)
        refreshStatus()
        await reload()
        return granted
    }

    @discardableResult
    func requestReminderAccess() async -> Bool {
        let granted = await requestAccess(to: .reminder)
        refreshStatus()
        await reload()
        return granted
    }

    /// Creates the "Timebox" calendar in the account new events go to (usually iCloud).
    /// Some accounts (e.g. Google) don't allow new calendars, so other sources are tried too.
    func createTimeboxCalendar() -> Bool {
        guard hasEventAccess else { return false }
        if store.calendars(for: .event).contains(where: \.isTimebox) {
            hasTimeboxCalendar = true
            return true
        }
        var sources: [EKSource] = []
        if let preferred = store.defaultCalendarForNewEvents?.source { sources.append(preferred) }
        sources += store.sources.filter { $0.sourceType == .calDAV && !sources.contains($0) }
        sources += store.sources.filter { $0.sourceType == .local && !sources.contains($0) }
        for source in sources {
            let calendar = EKCalendar(for: .event, eventStore: store)
            calendar.title = "Timebox"
            calendar.cgColor = Theme.accent.cgColor
            calendar.source = source
            if (try? store.saveCalendar(calendar, commit: true)) != nil {
                hasTimeboxCalendar = true
                return true
            }
        }
        return false
    }

    func reload() async {
        hasTimeboxCalendar = hasEventAccess && store.calendars(for: .event).contains(where: \.isTimebox)
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: Date())
        guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { return }

        var items: [AgendaItem] = []
        var allDay: [AgendaItem] = []
        if hasEventAccess {
            let predicate = store.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: nil)
            for event in store.events(matching: predicate) {
                let item = AgendaItem(
                    id: "\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSince1970)",
                    title: event.title ?? "Untitled",
                    start: event.startDate,
                    end: event.endDate,
                    color: NSColor(cgColor: event.calendar.cgColor) ?? .systemBlue,
                    calendarTitle: event.calendar.title,
                    kind: .event,
                    eventID: event.eventIdentifier,
                    url: event.url,
                    isAllDay: event.isAllDay
                )
                if event.isAllDay { allDay.append(item) } else { items.append(item) }
            }
        }

        var todos: [TodoItem] = []
        if hasReminderAccess {
            let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: dayEnd, calendars: nil)
            for reminder in await fetchReminders(predicate) {
                guard let due = reminder.due else { continue }
                let color = NSColor(
                    srgbRed: reminder.rgba[0], green: reminder.rgba[1], blue: reminder.rgba[2], alpha: 1
                )
                if reminder.hasTime && due >= dayStart {
                    items.append(AgendaItem(
                        id: reminder.id, title: reminder.title, start: due, end: due,
                        color: color, calendarTitle: "", kind: .reminder
                    ))
                } else {
                    todos.append(TodoItem(id: reminder.id, title: reminder.title, overdue: due < dayStart, color: color))
                }
            }
        }

        agenda = items.sorted { $0.start < $1.start }
        self.allDay = allDay
        self.todos = todos.sorted { $0.overdue && !$1.overdue }
        updateTimebox()
        Log.calendar.debug("reload: events=\(self.hasEventAccess) reminders=\(self.hasReminderAccess) agenda=\(self.agenda.count) todos=\(self.todos.count)")
    }

    /// Two-way: ticking a reminder in the notch completes it in the Reminders app.
    func complete(reminderID: String) {
        guard let reminder = store.calendarItem(withIdentifier: reminderID) as? EKReminder else { return }
        reminder.isCompleted = true
        try? store.save(reminder, commit: true)
    }

    // MARK: - Timeboxes

    /// Screenshot hook: a pretend timebox ("running", "ended" or anything else for none).
    /// Nothing is written to the calendar.
    func debugTimebox(_ mode: String) {
        let now = Date()
        let item = AgendaItem(
            id: "debug", title: "Deep work: notch polish", start: now.addingTimeInterval(-20 * 60),
            end: now.addingTimeInterval(mode == "ended" ? -60 : 25 * 60), color: Theme.accent,
            calendarTitle: "Timebox", kind: .event
        )
        timebox = switch mode {
        case "running": .running(item)
        case "ended": .ended(item)
        default: nil
        }
    }

    /// Blocks time from now in the "Timebox" calendar (created if needed). From a reminder,
    /// the event links back to it, so ✓ at the end ticks the reminder off too.
    @discardableResult
    func startTimebox(title: String, minutes: Int, reminderID: String? = nil) -> Bool {
        guard hasEventAccess, createTimeboxCalendar(),
              let calendar = store.calendars(for: .event).first(where: \.isTimebox) else { return false }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = title
        // Whole minutes, so the block reads 10:15–10:45 and not 10:15:37.
        let now = Date()
        let start = Calendar.current.dateInterval(of: .minute, for: now)?.start ?? now
        event.startDate = start
        event.endDate = start.addingTimeInterval(TimeInterval(max(minutes, 5) * 60))
        if let reminderID { event.url = URL(string: "\(Self.reminderLinkScheme)://REMCDReminder/\(reminderID)") }
        do {
            try store.save(event, span: .thisEvent, commit: true)
            Task { await reload() }
            return true
        } catch {
            Log.calendar.error("timebox not saved: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// ✓: ends a running block now and ticks off the reminder it came from.
    func finishTimebox(_ item: AgendaItem) {
        if let event = event(for: item), event.endDate > Date() {
            event.endDate = max(Date(), event.startDate.addingTimeInterval(60))
            try? store.save(event, span: .thisEvent, commit: true)
        }
        if let reminderID = item.linkedReminderID { complete(reminderID: reminderID) }
        timebox = nil
        Task { await reload() }
    }

    /// +15: a running block gets 15 more minutes, a finished one runs again for 15.
    func extendTimebox(_ item: AgendaItem, minutes: Int = 15) {
        guard let event = event(for: item) else { return }
        event.endDate = max(event.endDate, Date()).addingTimeInterval(TimeInterval(minutes * 60))
        try? store.save(event, span: .thisEvent, commit: true)
        Task { await reload() }
    }

    enum MoveTarget { case laterToday, tomorrow }

    /// →: puts the block somewhere later, in the next free gap. A finished block keeps its
    /// length, a running one ends now and the time it had left moves. Returns the new start.
    @discardableResult
    func moveTimebox(_ item: AgendaItem, to target: MoveTarget) -> Date? {
        guard hasEventAccess, let calendar = store.calendars(for: .event).first(where: \.isTimebox) else { return nil }
        let now = Date()
        let running = item.isNow(now)
        let length = max(15 * 60, running ? item.end.timeIntervalSince(now) : item.end.timeIntervalSince(item.start))
        // The time already spent stays in the calendar.
        if running, let event = event(for: item) {
            event.endDate = max(now, event.startDate.addingTimeInterval(60))
            // Committed right away, so the gap search below sees the shortened block.
            try? store.save(event, span: .thisEvent, commit: true)
        }

        let cal = Calendar.current
        func at(_ hour: Int, on day: Date) -> Date {
            cal.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        }
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now) ?? now
        var start: Date?
        if target == .laterToday {
            // "Later" means a real break first: at least half an hour from now.
            start = freeSlot(length: length, from: now.addingTimeInterval(30 * 60), until: at(22, on: now))
        }
        if start == nil {
            // Tomorrow, around the time it was planned for today.
            let time = cal.dateComponents([.hour, .minute], from: item.start)
            let sameTime = cal.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: tomorrow) ?? at(9, on: tomorrow)
            start = freeSlot(length: length, from: sameTime, until: at(22, on: tomorrow))
                ?? freeSlot(length: length, from: at(8, on: tomorrow), until: at(22, on: tomorrow))
                ?? sameTime
        }
        guard let start else { return nil }

        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = item.title
        event.url = item.url
        event.startDate = start
        event.endDate = start.addingTimeInterval(length)
        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            Log.calendar.error("timebox not moved: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        timebox = nil
        Task { await reload() }
        return start
    }

    /// First gap of `length` between `from` and `until` that no (busy, timed) event covers,
    /// on 5-minute steps.
    private func freeSlot(length: TimeInterval, from: Date, until: Date) -> Date? {
        guard from < until else { return nil }
        func roundUp(_ date: Date) -> Date {
            let step: TimeInterval = 5 * 60
            return Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / step).rounded(.up) * step)
        }
        let busy = store.events(matching: store.predicateForEvents(withStart: from, end: until, calendars: nil))
            .filter { !$0.isAllDay && $0.availability != .free }
            .sorted { $0.startDate < $1.startDate }
        var start = roundUp(from)
        for event in busy {
            if event.endDate <= start { continue }
            if event.startDate >= start.addingTimeInterval(length) { break }
            start = roundUp(event.endDate)
        }
        return start.addingTimeInterval(length) <= until ? start : nil
    }

    /// Opens the item in Calendar (events) or Reminders.
    func show(_ item: AgendaItem) {
        if item.kind == .reminder { return Self.openApp("com.apple.reminders") }
        if let id = item.eventID?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let url = URL(string: "ical://ekevent/\(id)?method=show&options=more"),
           NSWorkspace.shared.open(url) { return }
        Self.openApp("com.apple.iCal")
    }

    static func openApp(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func event(for item: AgendaItem) -> EKEvent? {
        let window = store.predicateForEvents(withStart: item.start.addingTimeInterval(-60), end: item.end.addingTimeInterval(60), calendars: nil)
        return store.events(matching: window).first {
            $0.eventIdentifier == item.eventID && abs($0.startDate.timeIntervalSince(item.start)) < 1
        }
    }

    /// Works out the timebox state and schedules one wake-up for the next change
    /// (a block starting or ending). No ticking.
    private func updateTimebox() {
        let now = Date()
        let old = timebox
        var new: TimeboxState?
        if let running = agenda.first(where: { $0.isTimebox && $0.isNow(now) }) {
            new = .running(running)
        } else if let old, old.item.end <= now, now < old.item.end.addingTimeInterval(Self.endedGrace),
                  agenda.contains(where: { $0.id == old.item.id }) {
            // It ran out (or was already waiting): keep offering ✓ · +15 for a while.
            new = .ended(old.item)
        }
        timebox = new

        var boundaries = agenda.filter(\.isTimebox).flatMap { [$0.start, $0.end] }
        if case .ended(let item) = new { boundaries.append(item.end.addingTimeInterval(Self.endedGrace)) }
        boundaryTimer?.invalidate()
        if let next = boundaries.filter({ $0 > now }).min() {
            let timer = Timer(fire: next.addingTimeInterval(0.5), interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateTimebox() }
            }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            boundaryTimer = timer
        }
        if new != old {
            Log.calendar.debug("timebox: \(String(describing: new.map(\.item.title)), privacy: .private)")
            onTimeboxChange?(new)
        }
    }

    // MARK: - Private

    private func requestAccess(to type: EKEntityType) async -> Bool {
        await withCheckedContinuation { continuation in
            let done: @Sendable (Bool, (any Error)?) -> Void = { granted, _ in
                continuation.resume(returning: granted)
            }
            if type == .event {
                store.requestFullAccessToEvents(completion: done)
            } else {
                store.requestFullAccessToReminders(completion: done)
            }
        }
    }

    private func fetchReminders(_ predicate: NSPredicate) async -> [ReminderSnapshot] {
        await withCheckedContinuation { continuation in
            // @Sendable: EventKit calls this on a background queue. Without it the closure
            // inherits the main actor and Swift traps at runtime.
            store.fetchReminders(matching: predicate) { @Sendable reminders in
                let snapshots = (reminders ?? []).map { reminder -> ReminderSnapshot in
                    let components = reminder.dueDateComponents
                    return ReminderSnapshot(
                        id: reminder.calendarItemIdentifier,
                        title: reminder.title ?? "",
                        due: components.flatMap { Calendar.current.date(from: $0) },
                        hasTime: components?.hour != nil,
                        rgba: Self.rgba(reminder.calendar?.cgColor)
                    )
                }
                continuation.resume(returning: snapshots)
            }
        }
    }

    private nonisolated static func rgba(_ color: CGColor?) -> [Double] {
        guard let color,
              let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = color.converted(to: srgb, intent: .defaultIntent, options: nil),
              let c = converted.components, c.count >= 3
        else { return [1, 0.58, 0, 1] }
        return [Double(c[0]), Double(c[1]), Double(c[2]), 1]
    }
}

private extension EKCalendar {
    var isTimebox: Bool { title.localizedCaseInsensitiveCompare("Timebox") == .orderedSame }
}
