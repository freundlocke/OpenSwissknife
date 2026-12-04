import AppKit
import ImageIO
import UniformTypeIdentifiers

// What the drop field offers. Four fixed tiles in the 2×2 grid, plus the "Advanced"
// tools behind the › strip, inspired by OpenShelf (github.com/Manan-Santoki/OpenShelf).
// Every advanced tool can be switched off in Settings → Advanced, and only the tools
// that fit the dragged files show up.

// MARK: - Dragged files

enum FileKind: Sendable {
    case image, pdf, video, audio, document, archive, folder, other

    init(_ url: URL) {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            ?? UTType(filenameExtension: url.pathExtension)
        guard let type else {
            self = .other
            return
        }
        if type.conforms(to: .pdf) {
            self = .pdf
        } else if type.conforms(to: .image) {
            self = .image
        } else if type.conforms(to: .movie) {
            self = .video
        } else if type.conforms(to: .audio) {
            self = .audio
        } else if type.conforms(to: .zip) {
            self = .archive
        } else if OutputFormat.documentTypes.contains(where: { type.conforms(to: $0) }) {
            self = .document
        } else if type.conforms(to: .folder) {
            self = .folder
        } else {
            self = .other
        }
    }
}

struct DraggedFiles: Sendable {
    let urls: [URL]
    let kinds: Set<FileKind>

    init(_ urls: [URL]) {
        self.urls = urls
        kinds = Set(urls.map(FileKind.init))
    }

    /// The one kind all files share, nil for a mix.
    var kind: FileKind? { kinds.count == 1 ? kinds.first : nil }
    var count: Int { urls.count }

    func only(_ allowed: FileKind...) -> Bool {
        !urls.isEmpty && kinds.isSubset(of: Set(allowed))
    }

    /// "photo.jpg" or "photo.jpg + 2 more".
    var summary: String {
        guard let first = urls.first?.lastPathComponent else { return "" }
        return count > 1 ? "\(first) + \(count - 1) more" : first
    }
}

// MARK: - Main tiles

enum MainAction: CaseIterable {
    case shelf, airDrop, copyPath, zip
}

/// What can sit on the big tiles around the centre circle: things that work for any file.
/// Arranged in Settings → Drop field (`FieldArrangement`).
enum FieldSlot: String, CaseIterable, Identifiable, Sendable {
    case shelf, airDrop, copyPath, zip, copy, move, terminal

    var id: Self { self }

    /// The Files tool behind a slot, so it isn't offered twice.
    var tool: DropTool? {
        switch self {
        case .copy: .copy
        case .move: .move
        case .terminal: .terminal
        default: nil
        }
    }

    var title: String {
        switch self {
        case .shelf: "Shelf"
        case .airDrop: "AirDrop"
        case .copyPath: "Path"
        case .zip: "ZIP"
        default: tool?.label ?? rawValue
        }
    }

    var symbol: String {
        switch self {
        case .shelf: "tray.and.arrow.down"
        case .airDrop: "dot.radiowaves.left.and.right"
        case .copyPath: "link"
        case .zip: "doc.zipper"
        default: tool?.symbol ?? "questionmark"
        }
    }

    /// One line in Settings.
    var detail: String {
        switch self {
        case .shelf: "Parks it for 24 hours."
        case .airDrop: "Send it to a device nearby."
        case .copyPath: "The file's path, on the clipboard."
        case .zip: "Zips it – or unzips an archive."
        default: tool?.detail ?? ""
        }
    }

    func item(for files: DraggedFiles) -> FieldItem {
        switch self {
        case .shelf: FieldItem(action: .main(.shelf), label: title, symbol: symbol)
        case .airDrop: FieldItem(action: .main(.airDrop), label: title, symbol: symbol)
        case .copyPath: FieldItem(action: .main(.copyPath), label: title, symbol: symbol)
        case .zip: FieldItem(action: .main(.zip), label: files.only(.archive) ? "Unzip" : "ZIP", symbol: symbol)
        case .copy, .move, .terminal: FieldItem(action: .tool(tool ?? .copy), label: title, symbol: symbol)
        }
    }
}

/// Which functions sit on the big tiles: a top and a bottom row with up to two each. A row
/// with two splits into two tiles, a lone one spans the whole row, an empty row stays bare.
/// At least one function is always on the field.
struct FieldArrangement: Equatable, Sendable {
    enum Side: Sendable { case leading, trailing }

    private(set) var rows: [[FieldSlot]]

    static let standard = FieldArrangement(rows: [[.shelf, .airDrop], [.copyPath, .zip]])

    /// Cleans up whatever comes in: two rows, at most two per row, no repeats, not empty.
    init(rows: [[FieldSlot]]) {
        var seen = Set<FieldSlot>()
        var clean: [[FieldSlot]] = []
        for row in (rows + [[], []]).prefix(2) {
            clean.append(Array(row.filter { seen.insert($0).inserted }.prefix(2)))
        }
        self.rows = clean.joined().isEmpty ? [[.shelf, .airDrop], [.copyPath, .zip]] : clean
    }

    /// From UserDefaults: rows of raw values, or the four slots 1.1.0 stored.
    init(stored: [[String]]?, legacy: [String]?) {
        if let stored {
            self.init(rows: stored.map { $0.compactMap(FieldSlot.init(rawValue:)) })
        } else if let legacy, legacy.count == 4 {
            let slots = legacy.compactMap(FieldSlot.init(rawValue:))
            self.init(rows: [Array(slots.prefix(2)), Array(slots.dropFirst(2))])
        } else {
            self = .standard
        }
    }

    var all: [FieldSlot] { rows.flatMap { $0 } }
    var raw: [[String]] { rows.map { $0.map(\.rawValue) } }
    var canRemove: Bool { all.count > 1 }

    func position(of slot: FieldSlot) -> (row: Int, index: Int)? {
        for (r, row) in rows.enumerated() {
            if let i = row.firstIndex(of: slot) { return (r, i) }
        }
        return nil
    }

    /// On a tile of a two-tile row: a function from another tile swaps places with it, a
    /// new one replaces it.
    mutating func replace(row: Int, index: Int, with slot: FieldSlot) {
        guard rows.indices.contains(row), rows[row].indices.contains(index), rows[row][index] != slot else { return }
        if let (r, i) = position(of: slot) {
            rows[r][i] = rows[row][index]
        }
        rows[row][index] = slot
    }

    /// Beside a lone tile (or into an empty row): the row gets one more tile on that side.
    mutating func insert(_ slot: FieldSlot, row: Int, side: Side) {
        guard rows.indices.contains(row), rows[row] != [slot] else { return }
        var next = self
        next.take(slot)
        guard next.rows[row].count < 2 else { return }
        next.rows[row].insert(slot, at: side == .leading ? 0 : next.rows[row].count)
        self = next
    }

    /// Into the first row with room: top first.
    mutating func add(_ slot: FieldSlot) {
        guard position(of: slot) == nil, let row = rows.firstIndex(where: { $0.count < 2 }) else { return }
        rows[row].append(slot)
    }

    /// Off the field, unless it's the last one.
    mutating func remove(_ slot: FieldSlot) {
        guard canRemove else { return }
        take(slot)
    }

    private mutating func take(_ slot: FieldSlot) {
        for r in rows.indices { rows[r].removeAll { $0 == slot } }
    }
}

// MARK: - Advanced tools

enum ToolGroup: String, CaseIterable, Identifiable {
    case files, convert, image, pdf, video, audio

    var id: Self { self }

    var title: String {
        switch self {
        case .files: "Files"
        case .convert: "Convert"
        case .image: "Images"
        case .pdf: "PDF"
        case .video: "Video"
        case .audio: "Audio"
        }
    }

    var symbol: String {
        switch self {
        case .files: "folder"
        case .convert: "arrow.triangle.2.circlepath"
        case .image: "photo"
        case .pdf: "doc.richtext"
        case .video: "film"
        case .audio: "waveform"
        }
    }

    var tools: [DropTool] { DropTool.allCases.filter { $0.group == self } }
}

enum DropTool: String, CaseIterable, Identifiable, Sendable {
    // Files
    case copy, move, terminal
    // Convert
    case convertImages, convertPDF, convertVideo, convertAudio, convertDocuments, combinePDF
    // Images
    case resize, compressImage, crop, edit, removeBackground, addBackground, redact, annotate, imageMetadata, readQR, imageText
    // PDF
    case compressPDF, pdfMetadata, pdfText, splitPDF, pdfPages
    // Video
    case compressVideo, muteVideo, rotateVideo, speedVideo, trimVideo, mergeVideo
    // Audio
    case trimAudio, mergeAudio

    var id: Self { self }

    var group: ToolGroup {
        switch self {
        case .copy, .move, .terminal: .files
        case .convertImages, .convertPDF, .convertVideo, .convertAudio, .convertDocuments, .combinePDF: .convert
        case .resize, .compressImage, .crop, .edit, .removeBackground, .addBackground, .redact, .annotate,
             .imageMetadata, .readQR, .imageText: .image
        case .compressPDF, .pdfMetadata, .pdfText, .splitPDF, .pdfPages: .pdf
        case .compressVideo, .muteVideo, .rotateVideo, .speedVideo, .trimVideo, .mergeVideo: .video
        case .trimAudio, .mergeAudio: .audio
        }
    }

    /// Name in Settings.
    var title: String {
        switch self {
        case .copy: "Copy"
        case .move: "Move to …"
        case .terminal: "Open in Terminal"
        case .convertImages: "Images"
        case .convertPDF: "PDF"
        case .convertVideo: "Video"
        case .convertAudio: "Audio"
        case .convertDocuments: "Documents"
        case .combinePDF: "Combine into PDF"
        case .resize: "Resize"
        case .compressImage: "Compress"
        case .crop: "Crop"
        case .edit: "Edit"
        case .removeBackground: "Remove background"
        case .addBackground: "Add background"
        case .redact: "Redact"
        case .annotate: "Annotate"
        case .imageMetadata: "Metadata"
        case .readQR: "Read QR code"
        case .imageText: "Copy text (OCR)"
        case .compressPDF: "Compress"
        case .pdfMetadata: "Metadata"
        case .pdfText: "Copy text"
        case .splitPDF: "Split pages"
        case .pdfPages: "Pages"
        case .compressVideo: "Compress"
        case .muteVideo: "Mute"
        case .rotateVideo: "Rotate"
        case .speedVideo: "Speed"
        case .trimVideo: "Trim"
        case .mergeVideo: "Merge"
        case .trimAudio: "Trim"
        case .mergeAudio: "Merge"
        }
    }

    /// One line in Settings: what it does, and where an Apple app does the work.
    var detail: String {
        switch self {
        case .copy: "Onto the clipboard, ready for ⌘V in Finder or Mail."
        case .move: "Pick a folder, off it goes."
        case .terminal: "A Terminal window in the file's folder."
        case .convertImages: "PNG, JPG, HEIC, AVIF, TIFF or PDF."
        case .convertPDF: "Pages as PNG or JPG, or the text as TXT."
        case .convertVideo: "MP4, MOV, GIF or just the sound as M4A."
        case .convertAudio: "M4A, WAV or AIFF."
        case .convertDocuments: "Word, RTF, text, HTML or ODT – or a PDF."
        case .combinePDF: "Several images or PDFs become one PDF."
        case .resize: "Percent or longest side in pixels."
        case .compressImage: "Smaller file, barely visible difference."
        case .crop: "Free or in a fixed ratio."
        case .edit: "Rotate, flip, brightness, contrast, saturation."
        case .removeBackground: "Cuts out the subject, on-device."
        case .addBackground: "Fills transparent areas with a colour."
        case .redact: "Hides faces, emails, phone numbers and long numbers."
        case .annotate: "Opens in Preview with its markup tools."
        case .imageMetadata: "See camera, date and location – or remove them."
        case .readQR: "The QR code's content lands on the clipboard."
        case .imageText: "Recognises the text and copies it."
        case .compressPDF: "Lighter images, smaller file."
        case .pdfMetadata: "See author and title – or remove them."
        case .pdfText: "All the text, on the clipboard."
        case .splitPDF: "One PDF per page."
        case .pdfPages: "Reorder, rotate, delete – in Preview's sidebar."
        case .compressVideo: "HEVC in 1080p, a fraction of the size."
        case .muteVideo: "Removes the sound."
        case .rotateVideo: "Quarter turns, without re-encoding."
        case .speedVideo: "Slower or faster."
        case .trimVideo: "Opens in QuickTime Player, ⌘T trims."
        case .mergeVideo: "Several clips become one."
        case .trimAudio: "Opens in QuickTime Player, ⌘T trims."
        case .mergeAudio: "Several tracks become one."
        }
    }

    /// Label on the tile.
    var label: String {
        switch self {
        case .copy: "Copy"
        case .move: "Move"
        case .terminal: "Terminal"
        case .combinePDF: "Combine"
        case .removeBackground: "Remove BG"
        case .addBackground: "Add BG"
        case .readQR: "Read QR"
        case .imageText, .pdfText: "Text"
        case .splitPDF: "Split"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .copy: "doc.on.doc"
        case .move: "folder"
        case .terminal: "terminal"
        case .convertImages, .convertPDF, .convertVideo, .convertAudio, .convertDocuments: "arrow.triangle.2.circlepath"
        case .combinePDF: "rectangle.stack"
        case .resize: "arrow.up.left.and.arrow.down.right"
        case .compressImage, .compressPDF, .compressVideo: "arrow.down.right.and.arrow.up.left"
        case .crop: "crop"
        case .edit: "slider.horizontal.3"
        case .removeBackground: "person.and.background.dotted"
        case .addBackground: "paintbrush"
        case .redact: "eye.slash"
        case .annotate: "pencil.tip"
        case .imageMetadata, .pdfMetadata: "info.circle"
        case .readQR: "qrcode.viewfinder"
        case .imageText, .pdfText: "text.viewfinder"
        case .splitPDF: "scissors"
        case .pdfPages: "rectangle.grid.1x2"
        case .muteVideo: "speaker.slash"
        case .rotateVideo: "rotate.right"
        case .speedVideo: "hare"
        case .trimVideo, .trimAudio: "timeline.selection"
        case .mergeVideo, .mergeAudio: "arrow.triangle.merge"
        }
    }

    /// Converters add one tile per format instead of a tile of their own.
    var isConverter: Bool {
        switch self {
        case .convertImages, .convertPDF, .convertVideo, .convertAudio, .convertDocuments: true
        default: false
        }
    }

    func applies(to files: DraggedFiles) -> Bool {
        switch self {
        case .copy, .move, .terminal: true
        case .convertImages: files.only(.image)
        case .convertPDF: files.only(.pdf)
        case .convertVideo: files.only(.video)
        case .convertAudio: files.only(.audio)
        case .convertDocuments: files.only(.document)
        case .combinePDF: files.count > 1 && files.only(.image, .pdf)
        case .resize, .compressImage, .removeBackground, .addBackground, .redact, .annotate,
             .imageMetadata, .readQR, .imageText: files.only(.image)
        case .crop, .edit: files.count == 1 && files.only(.image)
        case .compressPDF, .pdfMetadata, .pdfText, .splitPDF, .pdfPages: files.only(.pdf)
        case .compressVideo, .muteVideo, .rotateVideo, .speedVideo: files.only(.video)
        case .trimVideo: files.count == 1 && files.only(.video)
        case .mergeVideo: files.count > 1 && files.only(.video)
        case .trimAudio: files.count == 1 && files.only(.audio)
        case .mergeAudio: files.count > 1 && files.only(.audio)
        }
    }
}

// MARK: - Output formats

enum OutputFormat: String, Sendable {
    case png, jpg, heic, avif, webp, tiff, pdf, txt, mp4, mov, m4a, gif, wav, aiff, docx, rtf, html, odt

    var ext: String { rawValue }
    var label: String { rawValue.uppercased() }

    var utType: UTType {
        switch self {
        case .png: .png
        case .jpg: .jpeg
        case .heic: .heic
        case .avif: UTType("public.avif") ?? .heic
        case .webp: .webP
        case .tiff: .tiff
        case .pdf: .pdf
        case .txt: .plainText
        case .mp4: .mpeg4Movie
        case .mov: .quickTimeMovie
        case .m4a: .mpeg4Audio
        case .gif: .gif
        case .wav: .wav
        case .aiff: .aiff
        case .docx: UTType("org.openxmlformats.wordprocessingml.document") ?? .data
        case .rtf: .rtf
        case .html: .html
        case .odt: UTType("org.oasis-open.opendocument.text") ?? .data
        }
    }

    /// Text documents textutil and NSAttributedString can read.
    static let documentTypes: [UTType] = [
        .plainText, .rtf, .rtfd, .html,
        UTType("org.openxmlformats.wordprocessingml.document"),
        UTType("com.microsoft.word.doc"),
        UTType("org.oasis-open.opendocument.text"),
        UTType("com.apple.webarchive"),
    ].compactMap { $0 }

    /// Image formats this Mac's ImageIO can write (WebP only once macOS learns it).
    static let writableImageTypes: Set<String> =
        Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])

    static func targets(for files: DraggedFiles) -> [OutputFormat] {
        let all: [OutputFormat]
        switch files.kind {
        case .image:
            all = [.png, .jpg, .heic, .avif, .webp, .tiff, .pdf].filter {
                $0 == .pdf || writableImageTypes.contains($0.utType.identifier)
            }
        case .pdf: all = [.png, .jpg, .txt]
        case .video: all = [.mp4, .mov, .gif, .m4a]
        case .audio: all = [.m4a, .wav, .aiff]
        case .document: all = [.pdf, .docx, .rtf, .txt, .html, .odt]
        default: all = []
        }
        // Converting a PNG to PNG is pointless; drop the format every file already has.
        let own = Set(files.urls.map { normalized($0.pathExtension) })
        return all.filter { !(own.count == 1 && own.contains($0.rawValue)) }
    }

    private static func normalized(_ ext: String) -> String {
        switch ext.lowercased() {
        case "jpeg": "jpg"
        case "tif": "tiff"
        case "aif": "aiff"
        case "htm": "html"
        case "m4v": "mp4"
        default: ext.lowercased()
        }
    }
}

// MARK: - Field items

/// One tile in the drop field.
struct FieldItem: Identifiable, Equatable {
    enum Action: Equatable {
        case main(MainAction)
        case tool(DropTool)
        case convert(OutputFormat)
    }

    let action: Action
    let label: String
    var symbol: String?
    /// Text instead of a symbol, e.g. "PNG".
    var glyph: String?

    var id: String {
        switch action {
        case .main(let main): "main.\(main)"
        case .tool(let tool): "tool.\(tool.rawValue)"
        case .convert(let format): "convert.\(format.rawValue)"
        }
    }
}

/// Everything the field shows for the files being dragged.
struct FieldContent: Equatable {
    /// The big tiles, top row then bottom row (see `FieldArrangement`).
    var rows: [[FieldItem]] = []
    var main: [FieldItem] { rows.flatMap { $0 } }
    /// Advanced tiles, in groups that each start a new column.
    var groups: [[FieldItem]] = []

    var hasAdvanced: Bool { !groups.isEmpty }

    @MainActor
    static func make(for files: DraggedFiles, settings: Settings) -> FieldContent {
        let arrangement = settings.fieldArrangement
        // The shelf lives in the clipboard popup, so it's gone while that is off.
        let shelfOff = !settings.clipboardEnabled
        let rows = arrangement.rows.map { $0.filter { !(shelfOff && $0 == .shelf) }.map { $0.item(for: files) } }
        // A Files tool on a big tile isn't offered again behind the ›.
        let onTiles = Set(arrangement.all.compactMap(\.tool))

        func tools(_ group: ToolGroup) -> [FieldItem] {
            group.tools
                .filter { !$0.isConverter && !onTiles.contains($0) && settings.isEnabled($0) && $0.applies(to: files) }
                .map { FieldItem(action: .tool($0), label: $0.label, symbol: $0.symbol) }
        }

        var groups: [[FieldItem]] = []
        groups.append(tools(.files))

        var convert: [FieldItem] = []
        if let converter = ToolGroup.convert.tools.first(where: { $0.isConverter && $0.applies(to: files) }),
           settings.isEnabled(converter) {
            convert = OutputFormat.targets(for: files).map {
                FieldItem(action: .convert($0), label: "Convert", glyph: $0.label)
            }
        }
        convert += tools(.convert)
        groups.append(convert)

        for group in [ToolGroup.image, .pdf, .video, .audio] {
            groups.append(tools(group))
        }
        return FieldContent(rows: rows, groups: groups.filter { !$0.isEmpty })
    }
}
