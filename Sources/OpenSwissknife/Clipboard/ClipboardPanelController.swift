import AppKit
import Observation
import SwiftUI

enum Board: String, CaseIterable, Identifiable {
    case history = "History"
    case shelf = "Shelf"
    var id: String { rawValue }
}

@MainActor
@Observable
final class ClipboardPanelModel {
    var query = ""
    var selection = 0
    var board: Board = .history
    var focusToken = 0
    /// ⌘ held on its own: the cards show their ⌘1–9 shortcuts.
    var commandHeld = false

    static func commandOnly(_ flags: NSEvent.ModifierFlags) -> Bool {
        let held = flags.intersection([.command, .shift, .option, .control])
        return held == .command
    }
}

/// Card shown in the popup: either a clip or a shelf file.
enum PopupCard: Identifiable {
    case clip(ClipItem)
    case shelf(ShelfStore.Item)

    var id: UUID {
        switch self {
        case .clip(let item): item.id
        case .shelf(let item): item.id
        }
    }
}

/// Non-activating panel: it takes keyboard input, but the app you came from stays
/// frontmost, so ⌘V lands there right after closing.
final class ClipboardPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
        isMovable = false
    }

    override var canBecomeKey: Bool { true }
}

@MainActor
final class ClipboardPanelController: NSObject, NSWindowDelegate {
    private let store: ClipboardStore
    private let shelf: ShelfStore
    private let model = ClipboardPanelModel()
    private let panel = ClipboardPanel()
    private var keyMonitor: Any?
    /// Bumped on every show/hide so a finishing hide animation can't order out a fresh show.
    private var generation = 0
    /// The cards as they were when one was picked. Copying moves the pick to the front of
    /// the history, and without this the row reshuffled while the panel slid away.
    private var frozenCards: [PopupCard]?
    var onShow: (() -> Void)?

    init(store: ClipboardStore, shelf: ShelfStore) {
        self.store = store
        self.shelf = shelf
        super.init()
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: ClipboardView(
            model: model, store: store, shelf: shelf,
            cards: { [weak self] in self?.cards ?? [] },
            activate: { [weak self] index in self?.activate(index) }
        ))
    }

    private var isShown = false

    /// ⌘⇧Y: always opens on the clipboard history.
    func toggle() {
        if isShown, model.board == .history { hide() } else { show(board: .history) }
    }

    /// The shelf shortcut: opens straight on the Shelf tab.
    func toggleShelf() {
        if isShown, model.board == .shelf { hide() } else { show(board: .shelf) }
    }

    static let height: CGFloat = 276

    /// Slides up from the bottom edge of the screen: quick start, soft landing.
    func show(board: Board = .history) {
        model.board = board
        model.selection = 0
        guard !isShown else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let width = min(visible.width - 48, 1600)
        let target = NSRect(x: visible.midX - width / 2, y: visible.minY + 12, width: width, height: Self.height)
        var start = target
        start.origin.y = screen.frame.minY - Self.height * 0.35

        isShown = true
        generation += 1
        frozenCards = nil
        model.query = ""
        model.selection = 0
        model.focusToken += 1
        // Opened with ⌘⇧Y: ⇧ is still down, so the numbers wait until only ⌘ is left.
        model.commandHeld = ClipboardPanelModel.commandOnly(NSEvent.modifierFlags)
        shelf.prune()

        panel.setFrame(start, display: false)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.34
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
        installKeyMonitor()
        onShow?()
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        generation += 1
        let generation = generation
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        model.commandHeld = false

        // Back the way it came: down towards where the show started, fading on the way.
        var end = panel.frame
        end.origin.y -= 12 + Self.height * 0.35
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.8, 0.4)
            panel.animator().setFrame(end, display: true)
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { [weak self] in
                guard let self, self.generation == generation else { return }
                self.panel.orderOut(nil)
            }
        }
    }

    /// Screenshot hook: pretend ⌘ is held.
    func debugCommandHeld(_ held: Bool) { model.commandHeld = held }

    /// Screenshot hook: renders the cards with SwiftUI's own renderer (the glass and the
    /// search field are AppKit views and stay empty).
    func debugRender(to url: URL) {
        let view = ClipboardView.debugCards(cards, commandHeld: model.commandHeld)
            .background(Color(white: 0.12))
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.cgImage else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    // MARK: - Cards

    private var cards: [PopupCard] {
        if let frozenCards { return frozenCards }
        let q = model.query.trimmingCharacters(in: .whitespaces).lowercased()
        switch model.board {
        case .history:
            return store.items
                .filter { q.isEmpty || $0.content.searchText.lowercased().contains(q) || ($0.source?.lowercased().contains(q) ?? false) }
                .map(PopupCard.clip)
        case .shelf:
            return shelf.items
                .filter { q.isEmpty || $0.url.lastPathComponent.lowercased().contains(q) }
                .map(PopupCard.shelf)
        }
    }

    private func put(_ card: PopupCard) {
        switch card {
        case .clip(let item): store.copy(item)
        case .shelf(let item): store.copyFiles([item.url])
        }
    }

    /// Click, Enter or ⌘1–9: copy and close. The picked card stays lit and in place while
    /// the panel slides away.
    private func activate(_ index: Int) {
        let cards = cards
        guard isShown, cards.indices.contains(index) else { return }
        frozenCards = cards
        model.selection = index
        put(cards[index])
        hide()
    }

    // MARK: - Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            if event.type == .flagsChanged {
                let command = ClipboardPanelModel.commandOnly(event.modifierFlags)
                MainActor.assumeIsolated {
                    guard let model = self?.model, model.commandHeld != command else { return }
                    withAnimation(.snappy(duration: 0.18)) { model.commandHeld = command }
                }
                return event
            }
            let keyCode = Int(event.keyCode)
            let command = event.modifierFlags.contains(.command)
            let digit = event.charactersIgnoringModifiers.flatMap { Int($0) }
            let typesText = event.characters?.isEmpty == false
            let consumed = MainActor.assumeIsolated {
                self?.handle(keyCode: keyCode, command: command, digit: digit, typesText: typesText) ?? false
            }
            return consumed ? nil : event
        }
    }

    /// Returns true when the key was handled here and must not reach the search field.
    private func handle(keyCode: Int, command: Bool, digit: Int?, typesText: Bool) -> Bool {
        let cards = cards

        // ⌘1–9: set item N as the current clipboard content; ⌘V then pastes it.
        if command, let n = digit, (1...9).contains(n) {
            activate(n - 1)
            return true
        }

        switch keyCode {
        case 123: // ←
            if command { switchBoard(-1) } else { model.selection = max(0, model.selection - 1) }
            return true
        case 124: // →
            if command { switchBoard(1) } else { model.selection = min(max(cards.count - 1, 0), model.selection + 1) }
            return true
        case 36, 76: // Return, Enter
            activate(model.selection)
            return true
        case 53: // Esc
            if model.query.isEmpty { hide() } else { model.query = "" }
            return true
        default:
            if model.selection != 0, typesText, !command {
                model.selection = 0 // typing filters, so jump back to the first hit
            }
            return false
        }
    }

    private func switchBoard(_ delta: Int) {
        let all = Board.allCases
        guard let index = all.firstIndex(of: model.board) else { return }
        model.board = all[(index + delta + all.count) % all.count]
        model.selection = 0
    }
}
