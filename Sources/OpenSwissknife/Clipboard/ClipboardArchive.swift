import AppKit
import ImageIO

/// Keeps the clipboard history and the shelf on disk, so both survive quitting the app or
/// restarting the Mac: ~/Library/Application Support/OpenSwissknife/Clipboard with
/// history.json, shelf.json and the copied images' originals in images/. Readable only by
/// the user, never leaves the Mac. All writes go through one serial queue, so they land
/// in order and quitting can wait for the last one.
enum ClipboardArchive {
    /// One history entry as stored. Images keep their original bytes in images/<id>.
    struct Clip: Codable, Sendable {
        enum Kind: String, Codable, Sendable { case text, link, image, files, color }

        let id: UUID
        let kind: Kind
        let date: Date
        let source: String?
        /// The text, the link, or the colour's hex value.
        var value: String?
        var paths: [String]?
    }

    struct ShelfEntry: Codable, Sendable {
        let path: String
        let added: Date
        /// Same id = dropped together, one stack. nil for a single file (and in older files).
        var stack: UUID?
    }

    /// A history entry read back, with what the cards need decoded off the main thread.
    struct Restored: @unchecked Sendable {
        let clip: Clip
        let imageData: Data?
        let thumbnail: CGImage?
    }

    /// Very long texts stay in this session's history but aren't written to disk.
    static let maxStoredText = 1_000_000

    private static let queue = DispatchQueue(label: "app.openswissknife.clipboard-archive", qos: .utility)

    nonisolated static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "OpenSwissknife/Clipboard", directoryHint: .isDirectory)
    }

    nonisolated private static var historyFile: URL { folder.appending(path: "history.json") }
    nonisolated private static var shelfFile: URL { folder.appending(path: "shelf.json") }
    nonisolated private static var imagesFolder: URL { folder.appending(path: "images", directoryHint: .isDirectory) }
    nonisolated private static func imageFile(_ id: UUID) -> URL { imagesFolder.appending(path: id.uuidString) }

    // MARK: Writing

    static func saveHistory(_ clips: [Clip]) {
        queue.async { writeHistory(clips) }
    }

    static func saveImage(_ data: Data, id: UUID) {
        queue.async {
            prepareFolders()
            write(data, to: imageFile(id))
        }
    }

    static func saveShelf(_ entries: [ShelfEntry]) {
        queue.async {
            prepareFolders()
            guard let data = try? encoder.encode(entries) else { return }
            write(data, to: shelfFile)
        }
    }

    /// Everything on disk goes: history, images and shelf.
    static func erase() {
        queue.async { try? FileManager.default.removeItem(at: folder) }
    }

    /// Waits for pending writes, e.g. right before the app quits.
    static func drain() {
        queue.sync {}
    }

    nonisolated private static func writeHistory(_ clips: [Clip]) {
        prepareFolders()
        guard let data = try? encoder.encode(clips) else { return }
        write(data, to: historyFile)
        // Images of entries that dropped out of the history go too.
        let kept = Set(clips.filter { $0.kind == .image }.map(\.id.uuidString))
        let files = (try? FileManager.default.contentsOfDirectory(atPath: imagesFolder.path)) ?? []
        for name in files where !kept.contains(name) {
            try? FileManager.default.removeItem(at: imagesFolder.appending(path: name))
        }
    }

    nonisolated private static func prepareFolders() {
        let manager = FileManager.default
        for url in [folder, imagesFolder] where !manager.fileExists(atPath: url.path) {
            try? manager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    nonisolated private static func write(_ data: Data, to url: URL) {
        do {
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            Log.clipboard.error("couldn't save \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    nonisolated private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    nonisolated private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    // MARK: Reading

    /// The stored history, newest first, without anything older than `maxAge`, images whose
    /// original is gone or files that were deleted since. Call it off the main thread.
    nonisolated static func loadHistory(maxAge: TimeInterval) -> [Restored] {
        guard let data = try? Data(contentsOf: historyFile),
              let clips = try? decoder.decode([Clip].self, from: data) else { return [] }
        let cutoff = Date().addingTimeInterval(-maxAge)
        let manager = FileManager.default
        return clips.compactMap { clip in
            guard clip.date >= cutoff else { return nil }
            switch clip.kind {
            case .image:
                let url = imageFile(clip.id)
                // Mapped, so large originals only take memory once they're pasted again.
                guard let original = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
                return Restored(clip: clip, imageData: original, thumbnail: thumbnail(of: url))
            case .files:
                guard let paths = clip.paths, paths.contains(where: manager.fileExists(atPath:)) else { return nil }
                return Restored(clip: clip, imageData: nil, thumbnail: nil)
            default:
                return Restored(clip: clip, imageData: nil, thumbnail: nil)
            }
        }
    }

    /// Shelf files still within their 24 hours and still there.
    static func loadShelf(lifetime: TimeInterval) -> [ShelfEntry] {
        guard let data = try? Data(contentsOf: shelfFile),
              let entries = try? decoder.decode([ShelfEntry].self, from: data) else { return [] }
        let cutoff = Date().addingTimeInterval(-lifetime)
        return entries.filter { $0.added >= cutoff && FileManager.default.fileExists(atPath: $0.path) }
    }

    nonisolated private static func thumbnail(of url: URL, maxPixel: Int = 640) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

extension ClipboardArchive.Clip {
    /// nil for what isn't worth storing (a text too long to keep on disk).
    init?(_ item: ClipItem) {
        var value: String?
        var paths: [String]?
        let kind: Kind
        switch item.content {
        case .text(let text):
            guard text.count <= ClipboardArchive.maxStoredText else { return nil }
            kind = .text
            value = text
        case .link(let url):
            kind = .link
            value = url.absoluteString
        case .image:
            kind = .image
        case .files(let urls):
            kind = .files
            paths = urls.map(\.path)
        case .color(let hex, _):
            kind = .color
            value = hex
        }
        self.init(id: item.id, kind: kind, date: item.date, source: item.source, value: value, paths: paths)
    }
}
