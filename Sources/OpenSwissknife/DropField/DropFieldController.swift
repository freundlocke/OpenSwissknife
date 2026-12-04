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
    /// Returns the operation to show (.copy over a tile, none over the centre or outside).
    var onUpdate: ((NSPoint) -> NSDragOperation)?
    var onExit: (() -> Void)?
    var onDrop: (([URL], NSPoint) -> Bool)?

    override var isFlipped: Bool { true }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        onUpdate?(convert(sender.draggingLocation, from: nil)) ?? []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        onUpdate?(convert(sender.draggingLocation, from: nil)) ?? []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onExit?()
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return onDrop?(urls, convert(sender.draggingLocation, from: nil)) ?? false
    }
}

/// Shows the drop field while a file is dragged with the field key (⌃ / ⇧) held.
/// A global mouse monitor notices the drag (mouse events need no permission), and the
/// modifier keys are only polled while a file drag is actually running.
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
        dropView.registerForDraggedTypes([.fileURL])
        dropView.onUpdate = { [weak self] point in self?.dragMoved(to: point) ?? [] }
        dropView.onExit = { [weak self] in self?.setTarget(nil) }
        dropView.onDrop = { [weak self] urls, point in self?.dropped(urls, at: point) ?? false }
        panel.contentView = dropView
    }

    func start() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDragged() }
        }
    }

    // MARK: - Drag detection

    private func mouseDragged() {
        guard dragWatch == nil, !panel.isVisible else { return }
        let pasteboard = NSPasteboard(name: .drag)
        guard pasteboard.changeCount != dragPasteboardCount,
              pasteboard.types?.contains(.fileURL) == true else { return }
        if let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           settings.excludedDragApps.contains(bundleID) { return }

        // A file drag is running: check the modifier until the mouse button is released.
        Log.field.debug("file drag detected")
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
            // Give a drop on the field time to finish before hiding.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                self?.hide()
            }
            return
        }
        if !panel.isVisible, settings.fieldKey.isHeld(in: NSEvent.modifierFlags) {
            let urls = NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            show(at: NSEvent.mouseLocation, files: DraggedFiles(urls))
        }
    }

    // MARK: - Showing

    /// The cursor lands on the centre circle, so letting go right away cancels.
    private func show(at point: NSPoint, files: DraggedFiles) {
        Log.field.debug("show field for \(files.count) file(s)")
        model.content = FieldContent.make(for: files, settings: settings)
        model.target = nil
        model.expanded = false
        model.visible = false

        let size = FieldLayout.panelSize(expanded: false, content: model.content)
        let center = FieldLayout.center
        var frame = NSRect(x: point.x - center.x, y: point.y - (size.height - center.y), width: size.width, height: size.height)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            // The transparent margin may hang off the screen, the glass may not.
            let bounds = screen.frame.insetBy(dx: -FieldLayout.margin, dy: -FieldLayout.margin)
            frame.origin.x = min(max(frame.minX, bounds.minX), bounds.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, bounds.minY), bounds.maxY - frame.height)
        }
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.76)) { model.visible = true }
        Haptics.tap()
        onShow?()
    }

    private func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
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
