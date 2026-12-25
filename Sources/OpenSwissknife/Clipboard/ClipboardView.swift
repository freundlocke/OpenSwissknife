import SwiftUI

struct ClipboardView: View {
    @Bindable var model: ClipboardPanelModel
    let store: ClipboardStore
    let shelf: ShelfStore
    let cards: () -> [PopupCard]
    let activate: (Int) -> Void
    let toggleStack: (UUID) -> Void

    @FocusState private var searchFocused: Bool

    var body: some View {
        // Reading store/shelf/model here keeps the view in sync with them.
        let _ = (store.items.count, shelf.items.count, model.query, model.board, model.commandHeld, model.openStacks)
        let cards = cards()

        VStack(spacing: Theme.gap) {
            HStack(spacing: Theme.gap) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    TextField("Search …", text: $model.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 17))
                        .focused($searchFocused)
                }
                .padding(.horizontal, Theme.tilePadding)
                .frame(width: 360, height: Self.barHeight)
                .background(Theme.tile, in: tileShape)

                // Segments sit 4 pt inside the tile, so their corners are 4 pt tighter.
                HStack(spacing: 2) {
                    ForEach(Board.allCases) { board in
                        let selected = board == model.board
                        HStack(spacing: 6) {
                            Text(board.rawValue)
                            // Files waiting on the shelf, so they're not forgotten.
                            if board == .shelf, !shelf.items.isEmpty {
                                Text("\(shelf.fileCount)")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .padding(.horizontal, 5)
                                    .frame(minWidth: 18, minHeight: 18)
                                    .foregroundStyle(Theme.onSolid(Theme.accent))
                                    .background(Theme.accentColor, in: Capsule())
                                    .contentTransition(.numericText())
                            }
                        }
                            .font(.system(size: 13, weight: .medium))
                            .padding(.horizontal, 14)
                            .frame(height: Self.barHeight - 8)
                            .foregroundStyle(selected ? Theme.onSelection : Theme.text)
                            .background(selected ? Theme.selection : .clear, in: RoundedRectangle(cornerRadius: Theme.radiusSegment, style: .continuous))
                            .contentShape(Rectangle())
                            .onTapGesture { model.board = board; model.selection = 0 }
                    }
                }
                .padding(4)
                .background(Theme.tile, in: tileShape)
                .animation(.snappy(duration: 0.22), value: model.board)

                Spacer()
            }

            if cards.isEmpty {
                Text(model.query.isEmpty ? emptyText : "Nothing found. Try another word?")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.tile, in: tileShape)
            } else {
                let positions = Dictionary(uniqueKeysWithValues: cards.enumerated().map { ($1.id, $0) })
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        // One identity per card (its id). A second `.id(index)` on the cards made
                        // the lazy stack reuse stale cards: same text everywhere, missing ⌘ numbers.
                        LazyHStack(spacing: Theme.gap) {
                            ForEach(cards) { card in
                                let index = positions[card.id] ?? 0
                                CardView(
                                    card: card, selected: index == model.selection,
                                    shortcut: model.commandHeld && index < 9 ? index + 1 : nil
                                )
                                // A click picks the card: copied, panel closes.
                                .onTapGesture { activate(index) }
                                // Files, text and links can be dragged out, e.g. into Finder or Mail.
                                .draggableCard(card) { activate(index) }
                                .overlay(alignment: .bottomTrailing) {
                                    // The ⌘ badge takes its place while ⌘ is held.
                                    if case .shelf(let item) = card, item.isStack, !model.commandHeld || index >= 9 {
                                        StackButton(open: model.openStacks.contains(item.id)) { toggleStack(item.id) }
                                    }
                                }
                            }
                        }
                    }
                    // Lifted cards and their shadows may reach into the panel's padding.
                    .scrollClipDisabled()
                    .onChange(of: model.selection) { _, new in
                        guard cards.indices.contains(new) else { return }
                        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(cards[new].id, anchor: .center) }
                    }
                }
            }
        }
        .padding(Theme.inset)
        .foregroundStyle(Theme.text)
        .tint(Theme.accentColor)
        .background(GlassBackground(cornerRadius: Theme.radiusOuter))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusOuter, style: .continuous))
        .onChange(of: model.focusToken) { searchFocused = true }
        .onAppear { searchFocused = true }
    }

    static let barHeight: CGFloat = 44
    private var tileShape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.radiusTile, style: .continuous) }

    private var emptyText: String {
        model.board == .shelf
            ? "Drop a file on Shelf in the drop field and it parks here for 24 hours."
            : "Nothing here yet. Go copy something!"
    }
}

extension ClipboardView {
    /// Screenshot hook: the first cards in a plain row (ImageRenderer can't draw scroll views).
    static func debugCards(_ cards: [PopupCard], commandHeld: Bool) -> some View {
        HStack(spacing: Theme.gap) {
            ForEach(Array(cards.prefix(5).enumerated()), id: \.element.id) { index, card in
                CardView(card: card, selected: index == 0, shortcut: commandHeld ? index + 1 : nil)
            }
        }
        .padding(Theme.inset)
    }
}

extension PopupCard {
    /// Several files behind one card: they're all dragged out together (`MultiFileDrag`).
    var stackedFiles: [URL]? {
        switch self {
        case .shelf(let item) where item.isStack: return item.urls
        case .clip(let item):
            if case .files(let urls) = item.content, urls.count > 1 { return urls }
            return nil
        default: return nil
        }
    }

    /// What a card hands over when it's dragged out of the popup: its file, text or link.
    var dragProvider: NSItemProvider? {
        switch self {
        case .shelf(let item):
            return item.urls.first.map(Self.provider)
        case .shelfFile(let file, _):
            return Self.provider(for: file.url)
        case .clip(let item):
            switch item.content {
            case .files(let urls): return urls.first.map(Self.provider)
            case .text(let text): return NSItemProvider(object: text as NSString)
            case .link(let url): return NSItemProvider(object: url as NSURL)
            case .image, .color: return nil
            }
        }
    }

    private static func provider(for url: URL) -> NSItemProvider {
        let provider = NSItemProvider(object: url as NSURL)
        provider.suggestedName = url.lastPathComponent
        return provider
    }
}

private extension View {
    @ViewBuilder func draggableCard(_ card: PopupCard, click: @escaping () -> Void) -> some View {
        if let files = card.stackedFiles {
            overlay(MultiFileDrag(files: files, click: click))
        } else if card.dragProvider != nil {
            onDrag { card.dragProvider ?? NSItemProvider() }
        } else {
            self
        }
    }
}

/// Drags several files at once: SwiftUI's `onDrag` hands over a single item only, so this
/// starts an AppKit drag with one item per file. It covers the card, so clicks come here too.
private struct MultiFileDrag: NSViewRepresentable {
    let files: [URL]
    let click: () -> Void

    func makeNSView(context: Context) -> SourceView { SourceView() }

    func updateNSView(_ nsView: SourceView, context: Context) {
        nsView.files = files
        nsView.click = click
    }

    final class SourceView: NSView, NSDraggingSource {
        var files: [URL] = []
        var click: (() -> Void)?
        private var down: NSEvent?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) { down = event }

        override func mouseUp(with event: NSEvent) {
            if down != nil { click?() }
            down = nil
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = down else { return }
            let distance = hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y)
            guard distance > 4 else { return }
            down = nil
            // Files deleted in the meantime stay behind.
            let present = files.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !present.isEmpty else { return }
            beginDraggingSession(with: Self.items(for: present, at: convert(start.locationInWindow, from: nil)), event: start, source: self)
        }

        static func items(for files: [URL], at point: NSPoint) -> [NSDraggingItem] {
            files.enumerated().map { index, url in
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                let offset = CGFloat(min(index, 4)) * 4
                item.setDraggingFrame(
                    NSRect(x: point.x - 24 + offset, y: point.y - 24 - offset, width: 48, height: 48),
                    contents: NSWorkspace.shared.icon(forFile: url.path)
                )
                return item
            }
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }
}

/// Unpacks a stack into cards of their own and packs it up again; sits on the folder's front.
private struct StackButton: View {
    let open: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(open ? "Pack up" : "Unpack")
                Image(systemName: open ? "chevron.left" : "chevron.right").font(.system(size: 9, weight: .bold))
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 8)
            .frame(height: 24)
            .foregroundStyle(Theme.text)
            .background(Theme.text.opacity(0.14), in: RoundedRectangle(cornerRadius: Theme.radiusTile - 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(8)
        .help(open ? "Back into the folder (↑)" : "Show the files one by one (↓)")
    }
}

private struct CardView: View {
    let card: PopupCard
    let selected: Bool
    /// 1–9 while ⌘ is held: the shortcut that puts this card on the clipboard.
    let shortcut: Int?

    static let size = CGSize(width: 236, height: ClipboardPanelController.height - 2 * Theme.inset - ClipboardView.barHeight - Theme.gap)

    var body: some View {
        Group {
            if case .shelf(let item) = card, item.isStack {
                StackFolder(item: item, selected: selected)
                    .overlay(alignment: .bottomTrailing) { badge(ink: Theme.text, on: Theme.text.opacity(0.14)) }
                    .frame(width: Self.size.width, height: Self.size.height)
                    .contentShape(Rectangle())
                    .animation(.snappy(duration: 0.18), value: selected)
                    .hoverLift(in: StackFolder.shape)
            } else {
                face
                    .animation(.snappy(duration: 0.18), value: selected)
                    .hoverLift()
            }
        }
    }

    private var face: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusTile, style: .continuous)
        return Group {
            if let picture {
                pictureCard(picture)
            } else {
                standardCard
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .clipShape(shape)
        .overlay {
            // Pictures and colour clips keep their look; selection is a ring in the accent colour.
            if selected, picture != nil || colorValue != nil {
                shape.strokeBorder(Theme.accentColor, lineWidth: 3)
            }
        }
        .overlay(alignment: .bottomTrailing) { badge(ink: picture == nil ? foreground : .white, on: badgeBackground) }
        .contentShape(shape)
    }

    @ViewBuilder private func badge(ink: Color, on background: Color) -> some View {
        if let shortcut {
            // 8 pt from the corner, so its radius (8) stays concentric with the card's (16).
            Text("⌘\(shortcut)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(background, in: RoundedRectangle(cornerRadius: Theme.radiusTile - 8, style: .continuous))
                .foregroundStyle(ink)
                .padding(8)
                .transition(.scale(scale: 0.7, anchor: .bottomTrailing).combined(with: .opacity))
        }
    }

    private var standardCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            content
            Spacer(minLength: 0)
            Text(meta)
                .font(.system(size: 12))
                .opacity(0.55)
                .lineLimit(1)
        }
        .padding(Theme.tilePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(foreground)
        .background(background)
    }

    /// Copied images (and image files) fill the whole card; a soft shade keeps the label readable.
    private func pictureCard(_ image: NSImage) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color.black.opacity(0.2)
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: Self.size.width, height: Self.size.height)
                .clipped()
            LinearGradient(colors: [.black.opacity(0), .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                if let name = fileName {
                    Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                }
                Text(meta).font(.system(size: 12)).opacity(0.8).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(Theme.tilePadding)
            .padding(.trailing, shortcut == nil ? 0 : 44)
        }
    }

    @ViewBuilder private var content: some View {
        switch card {
        case .clip(let item):
            switch item.content {
            case .text(let s):
                Text(s).font(.system(size: 13)).lineLimit(8)
            case .link(let url):
                Image(systemName: "arrow.up.right").font(.system(size: 28, weight: .light))
                Spacer(minLength: 0)
                Text(url.host() ?? url.absoluteString).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(url.absoluteString).font(.system(size: 12)).opacity(0.6).lineLimit(2)
            case .image:
                EmptyView() // shown as a picture card
            case .files(let urls):
                FileLabel(urls: urls)
            case .color(let hex, _):
                Text(hex.uppercased()).font(.system(size: 22, weight: .medium))
            }
        case .shelf(let item):
            FileLabel(urls: item.urls)
        case .shelfFile(let file, _):
            FileLabel(urls: [file.url])
        }
    }

    private var picture: NSImage? {
        switch card {
        case .clip(let item):
            if case .image(let thumbnail, _) = item.content { return thumbnail }
            return item.preview
        case .shelf(let item):
            return item.files.first?.preview
        case .shelfFile(let file, _):
            return file.preview
        }
    }

    private var fileName: String? {
        switch card {
        case .clip(let item):
            if case .files(let urls) = item.content { return Self.name(of: urls) }
            return nil
        case .shelf(let item):
            return Self.name(of: item.urls)
        case .shelfFile(let file, _):
            return file.url.lastPathComponent
        }
    }

    private static func name(of urls: [URL]) -> String? {
        guard let first = urls.first?.lastPathComponent else { return nil }
        return urls.count > 1 ? "\(first) +\(urls.count - 1)" : first
    }

    private var meta: String {
        switch card {
        case .clip(let item): [item.source, Format.ago(item.date)].compactMap { $0 }.joined(separator: " · ")
        case .shelf(let item): "Shelf · \(Format.ago(item.added))"
        case .shelfFile(_, let added): "From a stack · \(Format.ago(added))"
        }
    }

    private var colorValue: NSColor? {
        if case .clip(let item) = card, case .color(_, let color) = item.content { return color }
        return nil
    }

    private var background: Color {
        if let colorValue { return Color(nsColor: colorValue) }
        if selected { return Theme.accentColor }
        return Theme.tile
    }

    private var foreground: Color {
        if let colorValue { return Theme.onSolid(colorValue) }
        if selected { return Theme.onSolid(Theme.accent) }
        return Theme.text
    }

    private var badgeBackground: Color {
        picture == nil ? foreground.opacity(0.14) : .black.opacity(0.45)
    }
}

private struct FileLabel: View {
    let urls: [URL]

    var body: some View {
        let first = urls.first
        Text(first?.pathExtension.uppercased().nilIfEmpty ?? "FILE")
            .font(.system(size: 34, weight: .medium))
            .tracking(-1)
        Spacer(minLength: 0)
        Text(urls.count > 1 ? "\(first?.lastPathComponent ?? "") +\(urls.count - 1)" : first?.deletingPathExtension().lastPathComponent ?? "")
            .font(.system(size: 13))
            .lineLimit(2)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
