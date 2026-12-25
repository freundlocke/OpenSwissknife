import AppKit
import ImageIO
import PDFKit
import SwiftUI

/// Small glass windows for the tools that need a choice first: options, a colour, the
/// metadata list and the image editor.
@MainActor
enum ToolWindows {
    private static var open: [NSWindow] = []

    private static func present<Content: View>(_ title: String, size: NSSize, @ViewBuilder content: (_ close: @escaping () -> Void) -> Content) {
        var window: GlassWindow?
        let close: () -> Void = { window?.close() }
        let created = GlassWindow(size: size, title: title) { content(close) }
        window = created
        open.append(created)
        let id = ObjectIdentifier(created)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: created, queue: .main) { _ in
            MainActor.assumeIsolated { open.removeAll { ObjectIdentifier($0) == id } }
        }
        created.center()
        created.present()
    }

    static func closeAll() {
        open.forEach { $0.close() }
    }

    static func choose(title: String, detail: String, options: [String], initial: Int, confirm: String, perform: @escaping (Int) -> Void) {
        let rows = (options.count + 2) / 3
        present(title, size: NSSize(width: 460, height: 236 + CGFloat(rows) * 50)) { close in
            ChoiceSheet(title: title, detail: detail, options: options, selection: initial, confirm: confirm) { index in
                close()
                if let index { perform(index) }
            }
        }
    }

    static func pickColor(files: DraggedFiles, perform: @escaping (RGB) -> Void) {
        present("Add background", size: NSSize(width: 460, height: 330)) { close in
            ColorSheet(summary: files.summary) { color in
                close()
                if let color { perform(color) }
            }
        }
    }

    static func metadata(for files: DraggedFiles) {
        present("Metadata", size: NSSize(width: 520, height: 560)) { close in
            MetadataSheet(files: files, close: close)
        }
    }

    static func compress(_ files: DraggedFiles) {
        present("Compress", size: NSSize(width: 640, height: 660)) { close in
            CompressSheet(files: files, close: close)
        }
    }

    static func editor(for url: URL, cropFirst: Bool) {
        guard let preview = try? Processing.orientedImage(url, maxPixel: 1600) else {
            Toast.shared.failed("Can't read \(url.lastPathComponent) as an image.")
            return
        }
        present("Edit", size: NSSize(width: 860, height: 700)) { close in
            ImageEditor(url: url, preview: preview, cropFirst: cropFirst, close: close)
        }
    }
}

// MARK: - Scaffold

private struct SheetHeader: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 26, weight: .medium)).tracking(-0.8)
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .padding(.bottom, 14)
    }
}

private struct SheetButtons: View {
    let confirm: String
    var enabled = true
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        HStack {
            Spacer()
            Button("Cancel", action: onCancel).buttonStyle(.pill).keyboardShortcut(.cancelAction)
            Button(confirm, action: onConfirm).buttonStyle(.pillProminent).keyboardShortcut(.defaultAction).disabled(!enabled)
        }
    }
}

extension View {
    fileprivate func sheetPadding() -> some View {
        padding(.horizontal, 24)
            .padding(.top, GlassWindow.chromeHeight)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Selectable option tile.
private struct OptionTile<Label: View>: View {
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        label
            .font(.system(size: 13, weight: .medium))
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .foregroundStyle(selected ? Theme.onSelection : Theme.text)
            .background(selected ? Theme.selection : Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusBlock))
            .onTapGesture(perform: action)
            .animation(.snappy(duration: 0.18), value: selected)
    }
}

// MARK: - Choice

private struct ChoiceSheet: View {
    let title: String
    let detail: String
    let options: [String]
    @State var selection: Int
    let confirm: String
    let done: (Int?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: title, detail: detail)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.gap), count: min(options.count, 3)), spacing: Theme.gap) {
                ForEach(options.indices, id: \.self) { index in
                    OptionTile(selected: index == selection, action: { selection = index }) {
                        Text(options[index])
                    }
                }
            }
            Spacer(minLength: 18)
            SheetButtons(confirm: confirm, onCancel: { done(nil) }, onConfirm: { done(selection) })
        }
        .sheetPadding()
    }
}

// MARK: - Colour

private struct ColorSheet: View {
    let summary: String
    let done: (RGB?) -> Void

    private let swatches: [(String, Color)] = [
        ("White", .white), ("Black", .black), ("Grey", Color(white: 0.92)),
        ("Cream", Color(nsColor: NSColor(hex: 0xF0EFEA))), ("Sky", Color(nsColor: NSColor(hex: 0xD6E8FA))),
    ]
    @State private var selection = 0
    @State private var custom = Color(nsColor: Theme.accent)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: "Add background", detail: "\(summary) – transparent areas get this colour.")
            HStack(spacing: Theme.gap) {
                ForEach(swatches.indices, id: \.self) { index in
                    swatch(swatches[index].1, selected: selection == index) { selection = index }
                        .help(swatches[index].0)
                }
                ZStack {
                    swatch(custom, selected: selection == swatches.count) { selection = swatches.count }
                    ColorPicker("", selection: $custom, supportsOpacity: false)
                        .labelsHidden()
                        .opacity(0.02)
                        .frame(width: 44, height: 44)
                        .onChange(of: custom) { selection = swatches.count }
                }
                .help("Your colour")
            }
            Spacer(minLength: 18)
            SheetButtons(confirm: "Add background", onCancel: { done(nil) }, onConfirm: { done(rgb(selectedColor)) })
        }
        .sheetPadding()
    }

    private var selectedColor: Color {
        selection < swatches.count ? swatches[selection].1 : custom
    }

    private func swatch(_ color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous)
            .fill(color)
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous)
                    .strokeBorder(Theme.textSecondary.opacity(0.3), lineWidth: 1)
            }
            .frame(width: 56, height: 56)
            .padding(3)
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusBlock + 3, style: .continuous)
                    .strokeBorder(Theme.text, lineWidth: selected ? 2 : 0)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
    }

    private func rgb(_ color: Color) -> RGB {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        return RGB(red: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent)
    }
}

// MARK: - Metadata

private struct MetadataSheet: View {
    let files: DraggedFiles
    let close: () -> Void

    private var isPDF: Bool { files.only(.pdf) }

    var body: some View {
        let rows = isPDF ? pdfRows(files.urls[0]) : imageRows(files.urls[0])
        let hasLocation = !isPDF && rows.contains { $0.0 == "Location" }
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(
                title: "Metadata",
                detail: files.count > 1 ? "\(files.urls[0].lastPathComponent) shown – removing applies to all \(files.count) files." : files.summary
            )
            ScrollView {
                VStack(spacing: 0) {
                    if rows.isEmpty {
                        Text("No metadata in there. Clean already.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                    }
                    ForEach(rows.indices, id: \.self) { index in
                        HStack(alignment: .firstTextBaseline) {
                            Text(rows[index].0)
                                .foregroundStyle(Theme.textSecondary)
                                .frame(width: 120, alignment: .leading)
                            Text(rows[index].1).textSelection(.enabled)
                            Spacer(minLength: 0)
                        }
                        .font(.system(size: 13))
                        .padding(.vertical, 7)
                        if index < rows.count - 1 { Divider().opacity(0.5) }
                    }
                }
                .padding(.horizontal, Theme.tilePadding)
                .padding(.vertical, 6)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusTile, style: .continuous))
            }
            .scrollIndicators(.never)
            Spacer(minLength: 16)
            HStack {
                Button("Close", action: close).buttonStyle(.pill).keyboardShortcut(.cancelAction)
                Spacer()
                if hasLocation {
                    Button("Remove location") { clean(locationOnly: true) }.buttonStyle(.pill)
                }
                Button("Remove all metadata") { clean(locationOnly: false) }
                    .buttonStyle(.pillProminent)
                    .disabled(rows.isEmpty)
            }
        }
        .sheetPadding()
    }

    private func clean(locationOnly: Bool) {
        close()
        let urls = files.urls
        let pdf = isPDF
        ToolRunner.background("Cleaning up", files) {
            let outputs = try urls.map { pdf ? try Processing.cleanPDF($0) : try Processing.cleanMetadata($0, locationOnly: locationOnly) }
            return ToolRunner.saved(outputs, locationOnly ? "Location removed" : "Metadata removed")
        }
    }

    private func imageRows(_ url: URL) -> [(String, String)] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return [] }
        let props = Processing.properties(source)
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
        let size = Processing.pixelSize(props)

        var rows: [(String, String)] = [("Size", "\(size.width) × \(size.height) px")]
        let camera = [tiff[kCGImagePropertyTIFFMake], tiff[kCGImagePropertyTIFFModel]].compactMap { $0 as? String }.joined(separator: " ")
        if !camera.isEmpty { rows.append(("Camera", camera)) }
        if let lens = exif[kCGImagePropertyExifLensModel] as? String { rows.append(("Lens", lens)) }
        if let date = exif[kCGImagePropertyExifDateTimeOriginal] as? String { rows.append(("Taken", date)) }
        var exposure: [String] = []
        if let f = exif[kCGImagePropertyExifFNumber] as? Double { exposure.append("ƒ/\(String(format: "%.1f", f))") }
        if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0 { exposure.append(t < 1 ? "1/\(Int((1 / t).rounded())) s" : "\(t) s") }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { exposure.append("ISO \(iso)") }
        if !exposure.isEmpty { rows.append(("Exposure", exposure.joined(separator: " · "))) }
        if let lat = gps[kCGImagePropertyGPSLatitude] as? Double, let lon = gps[kCGImagePropertyGPSLongitude] as? Double {
            let ns = (gps[kCGImagePropertyGPSLatitudeRef] as? String) ?? "N"
            let ew = (gps[kCGImagePropertyGPSLongitudeRef] as? String) ?? "E"
            rows.append(("Location", String(format: "%.5f° %@, %.5f° %@", lat, ns, lon, ew)))
        }
        if let software = tiff[kCGImagePropertyTIFFSoftware] as? String { rows.append(("Software", software)) }
        if let profile = props[kCGImagePropertyProfileName] as? String { rows.append(("Colour profile", profile)) }
        return rows.count == 1 && camera.isEmpty ? [] : rows
    }

    private func pdfRows(_ url: URL) -> [(String, String)] {
        guard let document = PDFDocument(url: url) else { return [] }
        let attributes = document.documentAttributes ?? [:]
        let keys: [(PDFDocumentAttribute, String)] = [
            (.titleAttribute, "Title"), (.authorAttribute, "Author"), (.subjectAttribute, "Subject"),
            (.keywordsAttribute, "Keywords"), (.creatorAttribute, "Created with"), (.producerAttribute, "Producer"),
            (.creationDateAttribute, "Created"), (.modificationDateAttribute, "Modified"),
        ]
        var rows: [(String, String)] = []
        for (key, label) in keys {
            guard let value = attributes[key] else { continue }
            let text: String
            if let date = value as? Date {
                text = date.formatted(date: .abbreviated, time: .shortened)
            } else if let list = value as? [String] {
                text = list.joined(separator: ", ")
            } else {
                text = "\(value)"
            }
            if !text.isEmpty { rows.append((label, text)) }
        }
        return rows
    }
}

// MARK: - Compress

/// Quality, format, size and metadata, with the real result of the first image: its new
/// file size and how it looks (fitted, or 1:1 from the middle to judge the artefacts).
private struct CompressSheet: View {
    let files: DraggedFiles
    let close: () -> Void

    @State private var options = CompressOptions.last
    @State private var result: CompressPreview?
    @State private var working = false
    @State private var zoomed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(
                title: "Compress",
                detail: files.count > 1 ? "\(files.summary) – the preview shows the first one." : files.summary
            )
            preview
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusTile, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusTile, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                row("Quality") {
                    HStack(spacing: 10) {
                        Text("Smaller").foregroundStyle(Theme.textSecondary)
                        Slider(value: $options.quality, in: 0.2...0.95).controlSize(.small)
                        Text("Sharper").foregroundStyle(Theme.textSecondary)
                        Text("\(Int((options.quality * 100).rounded())) %")
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                    .font(.system(size: 12))
                }
                row("Format") {
                    PillPicker(selection: $options.format, options: CompressOptions.Format.available, label: \.label)
                        .help("Auto keeps JPEG and HEIC, everything else becomes JPEG (HEIC if it's see-through).")
                }
                row("Size") {
                    PillPicker(selection: $options.maxPixel, options: CompressOptions.sizes) { $0 == 0 ? "Keep" : "\($0) px" }
                        .help("Longest side – smaller images are left as they are.")
                }
                row("Metadata") {
                    SwitchRow(title: "Remove camera and location data", titleSize: 13, isOn: $options.stripMetadata)
                }
            }
            .padding(.vertical, 16)

            HStack {
                sizeLabel
                Spacer()
                Button("Cancel", action: close).buttonStyle(.pill).keyboardShortcut(.cancelAction)
                Button(files.count > 1 ? "Compress \(files.count)" : "Compress", action: compress)
                    .buttonStyle(.pillProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .sheetPadding()
        .task(id: options) { await estimate() }
    }

    private var preview: some View {
        ZStack {
            if let result {
                let image = zoomed ? result.detail : result.fitted
                if let image, zoomed {
                    // One image pixel per screen pixel.
                    Image(decorative: image, scale: NSScreen.main?.backingScaleFactor ?? 2)
                } else if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(14)
                }
            } else if !working {
                Text("No preview for this one – compressing still works.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 8) {
                if working { ProgressView().controlSize(.small) }
                PillPicker(selection: $zoomed, options: [false, true]) { $0 ? "1:1" : "Fit" }
                    .help("1:1 shows the middle of the image pixel for pixel, to judge the quality.")
            }
            .padding(8)
        }
    }

    @ViewBuilder private var sizeLabel: some View {
        if let result {
            let saved = result.before > 0 ? Int((1 - Double(result.after) / Double(result.before)) * 100) : 0
            HStack(spacing: 6) {
                Text("\(Self.bytes(result.before)) → \(Self.bytes(result.after))")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                Text(saved > 0 ? "−\(saved) %" : "not smaller – try less quality")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(saved > 0 ? Theme.accentColor : Theme.textSecondary)
            }
            .contentTransition(.numericText())
            .animation(.snappy(duration: 0.2), value: result.after)
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 64, alignment: .leading)
            content()
        }
        .frame(minHeight: 30)
    }

    /// Encodes the first image with the current options, a moment after the last change.
    private func estimate() async {
        try? await Task.sleep(for: .milliseconds(180))
        guard !Task.isCancelled else { return }
        working = true
        let url = files.urls[0]
        let options = options
        let preview = await Task.detached(priority: .userInitiated) { CompressPreview.make(url, options) }.value
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            result = preview
            working = false
        }
    }

    private func compress() {
        let options = options
        CompressOptions.last = options
        let urls = files.urls
        close()
        ToolRunner.background("Compressing", files) {
            ToolRunner.compressed(try urls.map { try Processing.compressImage($0, options) })
        }
    }

    private static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}

/// The compressed first image: sizes, a fitted preview and a 1:1 cut from its middle.
private struct CompressPreview: @unchecked Sendable {
    let before: Int64
    let after: Int64
    let fitted: CGImage?
    let detail: CGImage?

    static func make(_ url: URL, _ options: CompressOptions) -> CompressPreview? {
        guard let (data, _) = try? Processing.compressedImage(url, options),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        func upright(_ maxPixel: Int?) -> CGImage? {
            var options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            if let maxPixel { options[kCGImageSourceThumbnailMaxPixelSize] = maxPixel }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        let size = Processing.pixelSize(Processing.properties(source))
        let full = upright(max(size.width, size.height, 1))
        let detail = full.flatMap { image -> CGImage? in
            let w = min(image.width, 1400), h = min(image.height, 900)
            return image.cropping(to: CGRect(x: (image.width - w) / 2, y: (image.height - h) / 2, width: w, height: h))
        }
        return CompressPreview(before: Processing.fileSize(url), after: Int64(data.count), fitted: upright(1400), detail: detail)
    }
}

// MARK: - Image editor

private enum Aspect: CaseIterable {
    case free, original, square, fourThree, threeTwo, sixteenNine

    /// Width : height of the landscape version; nil for free, the image's own for original.
    var wide: (CGFloat, CGFloat)? {
        switch self {
        case .free, .original: nil
        case .square: (1, 1)
        case .fourThree: (4, 3)
        case .threeTwo: (3, 2)
        case .sixteenNine: (16, 9)
        }
    }

    /// "4:3", or "3:4" upright.
    func label(_ orientation: CropOrientation) -> String {
        switch self {
        case .free: return "Free"
        case .original: return "Original"
        default:
            guard let (w, h) = wide else { return "" }
            let (a, b) = orientation == .landscape ? (w, h) : (h, w)
            return "\(Int(a)):\(Int(b))"
        }
    }

    /// Square and free have no orientation to pick.
    var hasOrientation: Bool { self != .free && self != .square }
}

private enum CropOrientation: CaseIterable {
    case landscape, portrait

    var label: String { self == .landscape ? "Landscape" : "Portrait" }
    var flipped: Self { self == .landscape ? .portrait : .landscape }

    init(_ size: CGSize) { self = size.width >= size.height ? .landscape : .portrait }
}

/// Crop, rotate, flip and colour. Works on a 1600 px preview; saving applies the same
/// edit to the full image in the background.
private struct ImageEditor: View {
    let url: URL
    let preview: CGImage
    let cropFirst: Bool
    let close: () -> Void

    @State private var edit = ImageEdit()
    @State private var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    @State private var aspect: Aspect = .free
    @State private var orientation: CropOrientation = .landscape
    @State private var shown: NSImage?
    @State private var drag: (mode: DragMode, start: CGRect)?

    private enum DragMode { case move, corner(Int) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            HStack(alignment: .firstTextBaseline) {
                Text(cropFirst ? "Crop" : "Edit").font(.system(size: 26, weight: .medium)).tracking(-0.8)
                Text(url.lastPathComponent).font(.system(size: 13)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                Spacer()
            }
            .padding(.bottom, 8)

            canvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusTile, style: .continuous))

            HStack(spacing: Theme.gap) {
                PillPicker(selection: $aspect, options: Aspect.allCases) { $0.label(orientation) }
                PillPicker(selection: $orientation, options: CropOrientation.allCases, label: \.label)
                    .opacity(aspect.hasOrientation ? 1 : 0.35)
                    .disabled(!aspect.hasOrientation)
                    .help("Landscape or portrait – for the ratio on the left")
                Spacer()
                iconButton("rotate.left", "Rotate left") { rotate(-1) }
                iconButton("rotate.right", "Rotate right") { rotate(1) }
                iconButton("arrow.left.and.right.righttriangle.left.righttriangle.right", "Flip horizontally") { edit.flipH.toggle() }
                iconButton("arrow.up.and.down.righttriangle.up.righttriangle.down", "Flip vertically") { edit.flipV.toggle() }
            }
            .padding(.top, 8)

            HStack(spacing: 18) {
                slider("Brightness", value: $edit.brightness, range: -0.4...0.4)
                slider("Contrast", value: $edit.contrast, range: 0.6...1.6)
                slider("Saturation", value: $edit.saturation, range: 0...2)
            }
            .padding(.vertical, 6)

            HStack {
                Button("Reset") {
                    edit = ImageEdit()
                    aspect = .free
                    crop = CGRect(x: 0, y: 0, width: 1, height: 1)
                    orientation = CropOrientation(displaySize)
                }
                .buttonStyle(.pill)
                Spacer()
                Button("Cancel", action: close).buttonStyle(.pill).keyboardShortcut(.cancelAction)
                Button("Save copy", action: save).buttonStyle(.pillProminent).keyboardShortcut(.defaultAction)
            }
        }
        .sheetPadding()
        .onAppear {
            orientation = CropOrientation(displaySize)
            render()
        }
        .onChange(of: edit) { render() }
        .onChange(of: aspect) {
            // "Original" means the image's own shape, upright or not.
            if aspect == .original { orientation = CropOrientation(displaySize) }
            fitAspect()
        }
        .onChange(of: orientation) { fitAspect() }
    }

    // MARK: Canvas

    private var displaySize: CGSize {
        edit.quarterTurns % 2 == 0
            ? CGSize(width: preview.width, height: preview.height)
            : CGSize(width: preview.height, height: preview.width)
    }

    private var canvas: some View {
        GeometryReader { geometry in
            let available = geometry.size
            let fit = min((available.width - 32) / displaySize.width, (available.height - 32) / displaySize.height)
            let size = CGSize(width: displaySize.width * fit, height: displaySize.height * fit)
            let origin = CGPoint(x: (available.width - size.width) / 2, y: (available.height - size.height) / 2)
            let box = CGRect(x: origin.x + crop.minX * size.width, y: origin.y + crop.minY * size.height,
                             width: crop.width * size.width, height: crop.height * size.height)

            ZStack(alignment: .topLeading) {
                if let shown {
                    Image(nsImage: shown)
                        .resizable()
                        .frame(width: size.width, height: size.height)
                        .offset(x: origin.x, y: origin.y)
                }
                // Dim everything outside the crop.
                Path { path in
                    path.addRect(CGRect(origin: origin, size: size))
                    path.addRect(box)
                }
                .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
                // Thirds, border, corner handles.
                Path { path in
                    for i in 1...2 {
                        let x = box.minX + box.width * CGFloat(i) / 3
                        let y = box.minY + box.height * CGFloat(i) / 3
                        path.move(to: CGPoint(x: x, y: box.minY))
                        path.addLine(to: CGPoint(x: x, y: box.maxY))
                        path.move(to: CGPoint(x: box.minX, y: y))
                        path.addLine(to: CGPoint(x: box.maxX, y: y))
                    }
                }
                .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
                Rectangle()
                    .strokeBorder(Color.white, lineWidth: 1.5)
                    .frame(width: box.width, height: box.height)
                    .offset(x: box.minX, y: box.minY)
                ForEach(0..<4, id: \.self) { corner in
                    let point = cornerPoint(corner, of: box)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .frame(width: 12, height: 12)
                        .offset(x: point.x - 6, y: point.y - 6)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in dragChanged(value, box: box, origin: origin, size: size) }
                    .onEnded { _ in drag = nil }
            )
        }
    }

    private func cornerPoint(_ corner: Int, of rect: CGRect) -> CGPoint {
        CGPoint(x: corner % 2 == 0 ? rect.minX : rect.maxX, y: corner < 2 ? rect.minY : rect.maxY)
    }

    private func dragChanged(_ value: DragGesture.Value, box: CGRect, origin: CGPoint, size: CGSize) {
        if drag == nil {
            let start = value.startLocation
            if let corner = (0..<4).first(where: { hypot(cornerPoint($0, of: box).x - start.x, cornerPoint($0, of: box).y - start.y) < 20 }) {
                drag = (.corner(corner), crop)
            } else if box.contains(start) {
                drag = (.move, crop)
            } else {
                return
            }
        }
        guard let drag else { return }
        let dx = value.translation.width / size.width
        let dy = value.translation.height / size.height
        var rect = drag.start
        switch drag.mode {
        case .move:
            rect.origin.x = min(max(rect.minX + dx, 0), 1 - rect.width)
            rect.origin.y = min(max(rect.minY + dy, 0), 1 - rect.height)
        case .corner(let corner):
            // The opposite corner stays put.
            let anchor = CGPoint(x: corner % 2 == 0 ? rect.maxX : rect.minX, y: corner < 2 ? rect.maxY : rect.minY)
            let moved = cornerPoint(corner, of: rect)
            var point = CGPoint(x: min(max(moved.x + dx, 0), 1), y: min(max(moved.y + dy, 0), 1))
            var w = max(abs(point.x - anchor.x), 0.04)
            var h = max(abs(point.y - anchor.y), 0.04)
            if let ratio {
                // Normalised height for the ratio, limited by the room towards the edge.
                h = w * displaySize.width / (displaySize.height * ratio)
                let roomY = corner < 2 ? anchor.y : 1 - anchor.y
                if h > roomY {
                    h = roomY
                    w = h * displaySize.height * ratio / displaySize.width
                }
            }
            point = CGPoint(x: corner % 2 == 0 ? anchor.x - w : anchor.x + w, y: corner < 2 ? anchor.y - h : anchor.y + h)
            rect = CGRect(x: min(point.x, anchor.x), y: min(point.y, anchor.y), width: w, height: h)
        }
        crop = rect
    }

    // MARK: Actions

    private func render() {
        guard let image = Processing.apply(ImageEdit(quarterTurns: edit.quarterTurns, flipH: edit.flipH, flipV: edit.flipV,
                                                     brightness: edit.brightness, contrast: edit.contrast, saturation: edit.saturation), to: preview) else { return }
        shown = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    private func rotate(_ turns: Int) {
        edit.quarterTurns = (edit.quarterTurns + turns + 4) % 4
        crop = CGRect(x: 0, y: 0, width: 1, height: 1)
        // The crop turns with the image.
        orientation = orientation.flipped
        fitAspect()
    }

    /// Width / height of the crop, nil when free.
    private var ratio: CGFloat? {
        let base: CGFloat
        switch aspect {
        case .free: return nil
        case .original: base = displaySize.width / max(displaySize.height, 1)
        default:
            guard let (w, h) = aspect.wide else { return nil }
            base = w / h
        }
        let wide = max(base, 1 / base)
        return orientation == .landscape ? wide : 1 / wide
    }

    /// Largest centred crop with the chosen ratio.
    private func fitAspect() {
        guard let ratio else { return }
        let imageRatio = displaySize.width / displaySize.height
        let w = imageRatio > ratio ? ratio / imageRatio : 1
        let h = imageRatio > ratio ? 1 : imageRatio / ratio
        withAnimation(.snappy(duration: 0.2)) {
            crop = CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
        }
    }

    private func save() {
        var final = edit
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        final.crop = crop.insetBy(dx: 0.0005, dy: 0.0005).contains(full) ? nil : crop
        let url = url
        let finished = final
        close()
        ToolRunner.background("Saving", DraggedFiles([url])) {
            ToolRunner.saved([try Processing.editImage(url, finished)], "Saved")
        }
    }

    // MARK: Controls

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).frame(width: 36, height: 32)
        }
        .buttonStyle(.plain)
        .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous))
        .help(help)
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary)
            Slider(value: value, in: range).controlSize(.small)
        }
    }
}
