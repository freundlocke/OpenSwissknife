import AppKit
import SwiftUI

final class FieldPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
    }
}

/// Drop target for the field. Flipped, so its coordinates match SwiftUI's (and FieldLayout's).
final class FieldDropView: NSView {
    static let filenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    static let draggedTypes: [NSPasteboard.PasteboardType] = [.fileURL, filenamesType]

    /// Called first when a drag comes in, with its files (empty if there are none).
    var onEnter: (([URL]) -> Void)?
    /// Returns the operation to show (.copy over a tile, none over the centre or outside).
    var onUpdate: ((NSPoint) -> NSDragOperation)?
    var onExit: (() -> Void)?
    var onDrop: (([URL], NSPoint) -> Bool)?

    override var isFlipped: Bool { true }

    /// While the field waits unseen, a barely-there fill makes the window catch the drag:
    /// fully transparent pixels let it fall through to the window below.
    var catchesDrags = false {
        didSet {
            wantsLayer = true
            layer?.backgroundColor = catchesDrags ? NSColor.black.withAlphaComponent(0.01).cgColor : nil
        }
    }

    static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty { return urls }
        let paths = pasteboard.propertyList(forType: filenamesType) as? [String] ?? []
        return paths.map { URL(fileURLWithPath: $0) }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let pasteboard = sender.draggingPasteboard
        Log.field.debug("drag entered, types: \(pasteboard.types?.map(\.rawValue) ?? [])")
        onEnter?(Self.fileURLs(on: pasteboard))
        return onUpdate?(convert(sender.draggingLocation, from: nil)) ?? []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        onUpdate?(convert(sender.draggingLocation, from: nil)) ?? []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onExit?()
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onDrop?(Self.fileURLs(on: sender.draggingPasteboard), convert(sender.draggingLocation, from: nil)) ?? false
    }
}

/// Shows the drop field while a file is dragged with the field key (⌃ / ⇧) held.
/// A global mouse monitor notices the drag (mouse events need no permission), and the
/// modifier keys are only polled while the mouse button is down in a drag.
///
/// Most apps (Finder) put their files on the shared drag pasteboard, so the field knows
/// them up front. Others (the Dock's stacks) drag on a private pasteboard: for those the
/// field waits unseen under the cursor and only shows once files actually enter it.
@MainActor
final class DropFieldController {
    private let shelf: ShelfStore
    private let settings: Settings
    private let model = FieldModel()
    private let panel = FieldPanel()
    private let dropView = FieldDropView()
    private var monitor: Any?
    private var dragWatch: Timer?
    private var dragPasteboardCount = NSPasteboard(name: .drag).changeCount
    var onShow: (() -> Void)?

    init(shelf: ShelfStore, settings: Settings) {
        self.shelf = shelf
        self.settings = settings

        // Pinned with constraints: with autoresizing, the host grew on the panel's first
        // resize and only part of the content was visible.
        let host = NSHostingView(rootView: DropFieldView(model: model))
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        dropView.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: dropView.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: dropView.trailingAnchor),
            host.topAnchor.constraint(equalTo: dropView.topAnchor),
            host.bottomAnchor.constraint(equalTo: dropView.bottomAnchor),
        ])
        dropView.registerForDraggedTypes(FieldDropView.draggedTypes)
        dropView.onEnter = { [weak self] urls in self?.dragEntered(with: urls) }
        dropView.onUpdate = { [weak self] point in self?.dragMoved(to: point) ?? [] }
        dropView.onExit = { [weak self] in self?.setTarget(nil) }
        dropView.onDrop = { [weak self] urls, point in self?.dropped(urls, at: point) ?? false }
        panel.contentView = dropView
    }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDragged() }
        }
    }

    /// Switched off in the settings: no more watching for drags.
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        dragWatch?.invalidate()
        dragWatch = nil
        hide()
    }

    // MARK: - Drag detection

    private func mouseDragged() {
        guard dragWatch == nil, !panel.isVisible else { return }
        if let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           settings.excludedDragApps.contains(bundleID) { return }

        // A drag is running: check the modifier until the mouse button is released.
        Log.field.debug("drag detected")
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchDrag() }
        }
        RunLoop.main.add(timer, forMode: .common)
        dragWatch = timer
    }

    private func watchDrag() {
        if NSEvent.pressedMouseButtons & 1 == 0 {
            dragWatch?.invalidate()
            dragWatch = nil
            dragPasteboardCount = NSPasteboard(name: .drag).changeCount
            guard model.visible else { return hide() }
            // Give a drop on the field time to finish before hiding.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                self?.hide()
            }
            return
        }
        guard !model.visible else { return }
        guard settings.fieldKey.isHeld(in: NSEvent.modifierFlags) else {
            if panel.isVisible { hide() }
            return
        }
        let pasteboard = NSPasteboard(name: .drag)
        if pasteboard.changeCount != dragPasteboardCount, pasteboard.types?.contains(.fileURL) == true {
            show(at: NSEvent.mouseLocation, files: DraggedFiles(FieldDropView.fileURLs(on: pasteboard)))
        } else {
            wait(at: NSEvent.mouseLocation)
        }
    }

    /// Files came in while the field waited unseen: now it shows, centred on the cursor again.
    private func dragEntered(with urls: [URL]) {
        guard !model.visible, !urls.isEmpty else { return }
        show(at: NSEvent.mouseLocation, files: DraggedFiles(urls))
    }

    // MARK: - Showing

    /// The cursor lands on the centre circle, so letting go right away cancels.
    private func show(at point: NSPoint, files: DraggedFiles) {
        Log.field.debug("show field for \(files.count) file(s)")
        model.content = FieldContent.make(for: files, settings: settings)
        model.target = nil
        model.expanded = false
        model.visible = false
        dropView.catchesDrags = false

        panel.setFrame(frame(centeredAt: point), display: true)
        panel.orderFrontRegardless()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.76)) { model.visible = true }
        Haptics.tap()
        onShow?()
    }

    /// An unseen field that follows the cursor, so a drag with private files can enter it.
    /// Ordinary drags (selections, window moves) hold on to the mouse and never reach it.
    private func wait(at point: NSPoint) {
        if !panel.isVisible {
            model.content = FieldContent.make(for: DraggedFiles([]), settings: settings)
            model.target = nil
            model.expanded = false
            dropView.catchesDrags = true
        }
        let frame = frame(centeredAt: point)
        if frame != panel.frame { panel.setFrame(frame, display: false) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func frame(centeredAt point: NSPoint) -> NSRect {
        let size = FieldLayout.panelSize(expanded: false, content: model.content)
        let center = FieldLayout.center
        var frame = NSRect(x: point.x - center.x, y: point.y - (size.height - center.y), width: size.width, height: size.height)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            // The transparent margin may hang off the screen, the glass may not.
            let bounds = screen.frame.insetBy(dx: -FieldLayout.margin, dy: -FieldLayout.margin)
            frame.origin.x = min(max(frame.minX, bounds.minX), bounds.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, bounds.minY), bounds.maxY - frame.height)
        }
        return frame
    }

    private func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        dropView.catchesDrags = false
        model.target = nil
        model.visible = false
        model.expanded = false
    }

    /// Grows the window first, then lets the advanced tiles fly in.
    private func expand() {
        let size = FieldLayout.panelSize(expanded: true, content: model.content)
        var frame = panel.frame
        frame.size.width = size.width
        if let screen = panel.screen ?? NSScreen.main {
            let limit = screen.frame.maxX + FieldLayout.margin
            if frame.maxX > limit { frame.origin.x -= frame.maxX - limit }
        }
        panel.setFrame(frame, display: true)
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) { model.expanded = true }
        Haptics.soft()
    }

    // MARK: - Dragging over the field

    private func dragMoved(to point: NSPoint) -> NSDragOperation {
        guard model.visible else { return [] }
        if !model.expanded, FieldLayout.wantsExpansion(at: point, content: model.content) {
            expand()
        }
        let target = FieldLayout.target(at: point, expanded: model.expanded, content: model.content)
        setTarget(target)
        if case .item = target { return .copy }
        return []
    }

    private func setTarget(_ target: FieldTarget?) {
        guard target != model.target else { return }
        model.target = target
        if case .item = target { Haptics.tap() }
    }

    private func dropped(_ urls: [URL], at point: NSPoint) -> Bool {
        guard !urls.isEmpty,
              case .item(let id) = FieldLayout.target(at: point, expanded: model.expanded, content: model.content),
              let item = model.item(id) else { return false }
        let files = DraggedFiles(urls)
        Log.field.debug("drop on \(id)")
        hide()
        // After the drag session has ended: some tools open panels or windows.
        Task { @MainActor [shelf] in ToolRunner.perform(item.action, files: files, shelf: shelf) }
        return true
    }

    // MARK: - Debugging

    /// Opt-in screenshot hook (see AppDelegate): shows the field without a drag.
    func debugShow(urls: [URL], expanded: Bool, target: String?) {
        hide()
        guard let screen = NSScreen.main else { return }
        show(at: NSPoint(x: screen.frame.midX - 200, y: screen.frame.midY), files: DraggedFiles(urls))
        if expanded { expand() }
        if let target { model.target = target == "cancel" ? .cancel : .item(target) }
    }

    func debugHide() { hide() }
}
