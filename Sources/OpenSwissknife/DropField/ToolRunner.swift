import AppKit

/// Carries out what was dropped on a tile. Quick things happen right here; anything
/// heavy runs in the background behind a "Working …" toast.
@MainActor
enum ToolRunner {
    static func perform(_ action: FieldItem.Action, files: DraggedFiles, shelf: ShelfStore) {
        switch action {
        case .main(let main): perform(main, files: files, shelf: shelf)
        case .tool(let tool): perform(tool, files: files)
        case .convert(let format): convert(files, to: format)
        }
    }

    // MARK: - Main tiles

    private static func perform(_ action: MainAction, files: DraggedFiles, shelf: ShelfStore) {
        let urls = files.urls
        switch action {
        case .shelf:
            shelf.add(urls)
            Toast.shared.done(Outcome(title: "Parked on the shelf", detail: "It waits in the clipboard's Shelf tab for 24 hours"))
        case .airDrop:
            AirDropPresenter.send(urls)
        case .copyPath:
            let paths = urls.map(\.path).joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(paths, forType: .string)
            Toast.shared.done(Outcome(title: urls.count == 1 ? "Path copied" : "\(urls.count) paths copied", detail: urls.first?.path))
        case .zip:
            if files.only(.archive) {
                background("Unzipping", files) { saved(try Processing.unzip(urls), "Unzipped") }
            } else {
                background("Zipping", files) { saved([try Processing.zip(urls)], "Zipped") }
            }
        }
    }

    // MARK: - Advanced tools

    private static func perform(_ tool: DropTool, files: DraggedFiles) {
        let urls = files.urls
        switch tool {
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(urls as [NSURL])
            Toast.shared.done(Outcome(title: "Copied", detail: "Paste it with ⌘V in Finder, Mail or wherever"))
        case .move:
            move(urls)
        case .terminal:
            let folder = files.only(.folder) ? urls[0] : urls[0].deletingLastPathComponent()
            open([folder], with: "com.apple.Terminal")
        case .annotate, .pdfPages:
            open(urls, with: "com.apple.Preview")
        case .trimVideo, .trimAudio:
            open(urls, with: "com.apple.QuickTimePlayerX")

        case .convertImages, .convertPDF, .convertVideo, .convertAudio, .convertDocuments:
            break // these show up as one tile per format
        case .combinePDF:
            background("Combining", files) { saved([try Processing.combinePDF(urls)], "Combined") }

        case .resize:
            let options: [(String, ResizeOption)] = [
                ("25 %", .percent(0.25)), ("50 %", .percent(0.5)), ("75 %", .percent(0.75)),
                ("800 px", .longestSide(800)), ("1600 px", .longestSide(1600)), ("2400 px", .longestSide(2400)),
            ]
            ToolWindows.choose(
                title: "Resize", detail: "\(files.summary) – percent, or the longest side in pixels.",
                options: options.map(\.0), initial: 1, confirm: "Resize"
            ) { index in
                let option = options[index].1
                background("Resizing", files) { saved(try urls.map { try Processing.resizeImage($0, option) }, "Resized") }
            }
        case .compressImage:
            background("Compressing", files) {
                let results = try urls.map(Processing.compressImage)
                return compressed(results)
            }
        case .crop, .edit:
            ToolWindows.editor(for: urls[0], cropFirst: tool == .crop)
        case .removeBackground:
            background("Removing the background", files) { saved(try urls.map(Processing.removeBackground), "Background removed") }
        case .addBackground:
            ToolWindows.pickColor(files: files) { color in
                background("Adding a background", files) { saved(try urls.map { try Processing.addBackground($0, color: color) }, "Background added") }
            }
        case .redact:
            background("Redacting", files) {
                let results = try urls.map(Processing.redact)
                let spots = results.map(\.spots).reduce(0, +)
                return Outcome(title: spots == 1 ? "1 spot hidden" : "\(spots) spots hidden", detail: names(results.map(\.url)), files: results.map(\.url))
            }
        case .imageMetadata, .pdfMetadata:
            ToolWindows.metadata(for: files)
        case .readQR:
            background("Looking for QR codes", files) {
                let payloads = try Processing.readQR(urls)
                guard !payloads.isEmpty else { throw ToolError("No QR code found.") }
                return Outcome(title: payloads.count == 1 ? "QR code copied" : "\(payloads.count) QR codes copied", detail: payloads.first, clipboard: payloads.joined(separator: "\n"))
            }
        case .imageText:
            background("Reading the text", files) { try textOutcome(try Processing.imageText(urls)) }

        case .compressPDF:
            background("Compressing", files) { compressed(try urls.map(Processing.compressPDF)) }
        case .pdfText:
            background("Reading the text", files) { try textOutcome(try urls.map(Processing.pdfText).joined(separator: "\n\n")) }
        case .splitPDF:
            background("Splitting", files) { saved(try urls.map(Processing.splitPDF), "Split") }

        case .compressVideo:
            background("Compressing – this takes a moment", files) {
                var results: [(url: URL, before: Int64, after: Int64)] = []
                for url in urls { results.append(try await Processing.compressVideo(url)) }
                return compressed(results)
            }
        case .muteVideo:
            background("Muting", files) {
                var outputs: [URL] = []
                for url in urls { outputs.append(try await Processing.muteVideo(url)) }
                return saved(outputs, "Muted")
            }
        case .rotateVideo:
            ToolWindows.choose(
                title: "Rotate", detail: "\(files.summary) – without re-encoding, so it's quick.",
                options: ["↻ 90° right", "↺ 90° left", "180°"], initial: 0, confirm: "Rotate"
            ) { index in
                let turns = [1, 3, 2][index]
                background("Rotating", files) {
                    var outputs: [URL] = []
                    for url in urls { outputs.append(try await Processing.rotateVideo(url, quarterTurns: turns)) }
                    return saved(outputs, "Rotated")
                }
            }
        case .speedVideo:
            let factors = [0.5, 1.5, 2, 4]
            ToolWindows.choose(
                title: "Speed", detail: "\(files.summary) – the sound keeps its pitch.",
                options: ["0.5×", "1.5×", "2×", "4×"], initial: 2, confirm: "Change speed"
            ) { index in
                let factor = factors[index]
                background("Changing the speed", files) {
                    var outputs: [URL] = []
                    for url in urls { outputs.append(try await Processing.speedVideo(url, factor: factor)) }
                    return saved(outputs, "Done")
                }
            }
        case .mergeVideo:
            background("Merging", files) { saved([try await Processing.merge(urls, audioOnly: false)], "Merged") }
        case .mergeAudio:
            background("Merging", files) { saved([try await Processing.merge(urls, audioOnly: true)], "Merged") }
        }
    }

    // MARK: - Convert

    private static func convert(_ files: DraggedFiles, to format: OutputFormat) {
        let urls = files.urls
        let title = "Converting to \(format.label)"
        switch files.kind {
        case .image:
            background(title, files) { saved(try urls.map { try Processing.convertImage($0, to: format) }, "Converted") }
        case .pdf:
            background(title, files) {
                let outputs = format == .txt
                    ? try urls.map(Processing.pdfToText)
                    : try urls.flatMap { try Processing.pdfToImages($0, format: format) }
                return saved(outputs, "Converted")
            }
        case .video:
            background(title, files) {
                var outputs: [URL] = []
                for url in urls { outputs.append(try await Processing.convertVideo(url, to: format)) }
                return saved(outputs, "Converted")
            }
        case .audio:
            background(title, files) { saved(try urls.map { try Processing.convertAudio($0, to: format) }, "Converted") }
        case .document:
            if format == .pdf {
                // Laid out and printed by AppKit, which wants the main thread.
                do {
                    let outputs = try urls.map(DocumentPrinter.pdf)
                    Toast.shared.done(saved(outputs, "Converted"))
                } catch {
                    Toast.shared.failed(error.localizedDescription)
                }
            } else {
                background(title, files) { saved(try urls.map { try Processing.convertDocument($0, to: format) }, "Converted") }
            }
        default:
            break
        }
    }

    // MARK: - Helpers

    /// Runs `work` off the main thread with a "Working …" toast, then shows the result.
    static func background(_ title: String, _ files: DraggedFiles, work: @escaping @Sendable () async throws -> Outcome) {
        Toast.shared.working("\(title) …", detail: files.summary)
        Task.detached(priority: .userInitiated) {
            do {
                let outcome = try await work()
                await MainActor.run { Toast.shared.done(outcome) }
            } catch {
                let message = error.localizedDescription
                Log.field.error("\(title, privacy: .public) failed: \(message, privacy: .public)")
                await MainActor.run { Toast.shared.failed(message) }
            }
        }
    }

    nonisolated static func names(_ urls: [URL]) -> String {
        urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
    }

    nonisolated static func saved(_ urls: [URL], _ title: String) -> Outcome {
        Outcome(title: title, detail: names(urls), files: urls)
    }

    nonisolated static func compressed(_ results: [(url: URL, before: Int64, after: Int64)]) -> Outcome {
        let before = results.map(\.before).reduce(0, +)
        let after = results.map(\.after).reduce(0, +)
        let detail = results.count == 1
            ? "\(results[0].url.lastPathComponent) · \(Processing.sizeChange(before: before, after: after))"
            : "\(results.count) files · \(Processing.sizeChange(before: before, after: after))"
        return Outcome(title: after < before ? "Compressed" : "Done – it was already pretty small", detail: detail, files: results.map(\.url))
    }

    nonisolated static func textOutcome(_ text: String) throws -> Outcome {
        guard !text.isEmpty else { throw ToolError("No text found.") }
        return Outcome(title: "Text copied", detail: "\(text.count) characters – paste with ⌘V", clipboard: text)
    }

    private static func open(_ urls: [URL], with bundleID: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    private static func move(_ urls: [URL]) {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Move here"
        panel.message = urls.count == 1 ? "Where should \(urls[0].lastPathComponent) go?" : "Where should the \(urls.count) files go?"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            let moved = try urls.map { url in
                let target = OutputPath.unique(folder.appendingPathComponent(url.lastPathComponent))
                try FileManager.default.moveItem(at: url, to: target)
                return target
            }
            Toast.shared.done(saved(moved, "Moved"))
        } catch {
            Toast.shared.failed(error.localizedDescription)
        }
    }
}

/// Word, RTF, HTML … → PDF: laid out in a text view and "printed" into a file.
@MainActor
enum DocumentPrinter {
    static func pdf(_ url: URL) throws -> URL {
        let text = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
        let output = OutputPath.url(for: url, suffix: nil, ext: "pdf")

        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842) // A4
        info.topMargin = 56
        info.bottomMargin = 56
        info.leftMargin = 56
        info.rightMargin = 56
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = output

        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        view.textStorage?.setAttributedString(text)
        view.isVerticallyResizable = true
        view.textContainer?.widthTracksTextView = true
        if let container = view.textContainer, let layout = view.layoutManager {
            layout.ensureLayout(for: container)
            view.frame.size.height = max(layout.usedRect(for: container).height, 100)
        }

        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard operation.run() else { throw ToolError("Couldn't turn \(url.lastPathComponent) into a PDF.") }
        return output
    }
}

/// Shows the AirDrop panel as a sheet on an invisible anchor window. Without a source
/// window macOS presents it in a full-screen overlay and lets it glide across the screen.
@MainActor
final class AirDropPresenter: NSObject, NSSharingServiceDelegate {
    private static var current: AirDropPresenter?
    private let anchor: NSWindow

    /// About the panel's width; the anchor sits mid-screen on the screen under the cursor.
    private static let panelWidth: CGFloat = 420

    static func send(_ urls: [URL]) {
        guard let service = NSSharingService(named: .sendViaAirDrop) else { return }
        current?.finish()
        let presenter = AirDropPresenter()
        current = presenter
        service.delegate = presenter
        NSApp.activate()
        presenter.anchor.orderFrontRegardless()
        service.perform(withItems: urls)
    }

    override init() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        // The panel centres itself on this 1 pt line, so it opens mid-screen and stays put.
        let frame = NSRect(x: visible.midX - Self.panelWidth / 2, y: visible.midY, width: Self.panelWidth, height: 1)
        anchor = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        anchor.isOpaque = false
        anchor.backgroundColor = .clear
        anchor.hasShadow = false
        anchor.ignoresMouseEvents = true
        anchor.isReleasedWhenClosed = false
        anchor.level = .floating
        anchor.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        super.init()
    }

    private func finish() {
        anchor.orderOut(nil)
        if Self.current === self { Self.current = nil }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, sourceWindowForShareItems items: [Any], sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? {
        MainActor.assumeIsolated { anchor }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        MainActor.assumeIsolated { finish() }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        MainActor.assumeIsolated { finish() }
    }
}
