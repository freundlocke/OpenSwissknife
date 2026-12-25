@preconcurrency import AVFoundation
import AppKit
import CoreImage
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

// The work behind the drop-field tools. Everything runs off the main thread, on-device,
// with Apple frameworks (ImageIO, Core Image, Vision, PDFKit, AVFoundation) or tools
// that ship with macOS (ditto, zip, textutil, afconvert). Results are saved next to
// the original with a suffix like "photo (compressed).jpg"; originals stay untouched.

struct ToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Settings of the Compress window for images, remembered for next time.
struct CompressOptions: Codable, Equatable, Sendable {
    enum Format: String, Codable, CaseIterable, Sendable {
        case auto, jpg, heic, avif

        var label: String { self == .auto ? "Auto" : rawValue.uppercased() }

        /// What this Mac can write (AVIF needs a recent macOS).
        static var available: [Format] {
            allCases.filter {
                switch $0 {
                case .auto, .jpg: true
                case .heic: OutputFormat.writableImageTypes.contains(UTType.heic.identifier)
                case .avif: OutputFormat.writableImageTypes.contains("public.avif")
                }
            }
        }
    }

    var quality = 0.6
    var format = Format.auto
    /// Longest side in pixels; 0 keeps the size.
    var maxPixel = 0
    var stripMetadata = false

    static let sizes = [0, 3840, 2560, 1920, 1280]

    @MainActor static var last: CompressOptions {
        get {
            UserDefaults.standard.data(forKey: "compressOptions")
                .flatMap { try? JSONDecoder().decode(CompressOptions.self, from: $0) } ?? CompressOptions()
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "compressOptions") }
    }
}

// MARK: - Output paths

enum OutputPath {
    /// Next to the original, or Downloads if that folder isn't writable.
    static func folder(for source: URL) -> URL {
        let folder = source.deletingLastPathComponent()
        if FileManager.default.isWritableFile(atPath: folder.path) { return folder }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    }

    /// "photo (compressed).jpg"; "photo (compressed) 2.jpg" if that's taken.
    static func url(for source: URL, suffix: String?, ext: String) -> URL {
        let base = source.deletingPathExtension().lastPathComponent
        let name = suffix.map { "\(base) (\($0))" } ?? base
        return unique(folder(for: source).appendingPathComponent(name).appendingPathExtension(ext))
    }

    static func unique(_ url: URL) -> URL {
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let folder = url.deletingLastPathComponent()
        for n in 2... {
            var candidate = folder.appendingPathComponent("\(base) \(n)")
            if !ext.isEmpty { candidate.appendPathExtension(ext) }
            if !manager.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }
}

/// Edits from the image editor. Crop is normalised (0…1, origin top left) and refers to
/// the image after rotating and flipping.
struct ImageEdit: Sendable, Equatable {
    var quarterTurns = 0
    var flipH = false
    var flipV = false
    var crop: CGRect?
    var brightness = 0.0
    var contrast = 1.0
    var saturation = 1.0

    var adjusts: Bool { brightness != 0 || contrast != 1 || saturation != 1 }
}

enum ResizeOption: Sendable {
    case percent(Double)
    case longestSide(Int)

    var suffix: String {
        switch self {
        case .percent(let p): "\(Int(p * 100)) %"
        case .longestSide(let px): "\(px) px"
        }
    }
}

/// Colour as plain numbers, so it can travel to a background task.
struct RGB: Sendable {
    var red: Double, green: Double, blue: Double
}

enum Processing {
    static let ciContext = CIContext()

    // MARK: - Images: reading and writing

    static func source(_ url: URL) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw ToolError("Can't read \(url.lastPathComponent) as an image.")
        }
        return source
    }

    static func properties(_ source: CGImageSource) -> [CFString: Any] {
        CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
    }

    static func pixelSize(_ props: [CFString: Any]) -> (width: Int, height: Int) {
        (props[kCGImagePropertyPixelWidth] as? Int ?? 0, props[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }

    /// The image the right way up (EXIF orientation applied), optionally scaled down.
    static func orientedImage(_ url: URL, maxPixel: Int? = nil) throws -> CGImage {
        let source = try source(url)
        let size = pixelSize(properties(source))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel ?? max(size.width, size.height, 1),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ToolError("Can't read \(url.lastPathComponent) as an image.")
        }
        return image
    }

    /// The source's own format if ImageIO can write it, PNG otherwise (RAW, WebP, SVG …).
    static func writableType(_ source: CGImageSource) -> UTType {
        if let id = CGImageSourceGetType(source) as String?, OutputFormat.writableImageTypes.contains(id), let type = UTType(id) {
            return type
        }
        return .png
    }

    /// Metadata for an image whose pixels were already turned upright.
    static func upright(_ props: [CFString: Any]) -> [CFString: Any] {
        var props = props
        props[kCGImagePropertyOrientation] = 1
        if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            props[kCGImagePropertyTIFFDictionary] = tiff
        }
        return props
    }

    static func write(_ image: CGImage, to url: URL, type: UTType, quality: Double? = nil, properties: [CFString: Any] = [:]) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw ToolError("This Mac can't write \(type.preferredFilenameExtension?.uppercased() ?? "that format").")
        }
        var props = properties
        if let quality { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, image, props as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ToolError("Couldn't save \(url.lastPathComponent).") }
    }

    /// Draws the image onto a solid colour (JPEG has no transparency).
    static func flattened(_ image: CGImage, on color: RGB = RGB(red: 1, green: 1, blue: 1)) throws -> CGImage {
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw ToolError("Not enough memory for this image.") }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        guard let result = context.makeImage() else { throw ToolError("Not enough memory for this image.") }
        return result
    }

    /// "jpg" rather than "jpeg", like everyone else.
    static func ext(_ type: UTType) -> String {
        type == .jpeg ? "jpg" : type.preferredFilenameExtension ?? "png"
    }

    static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    // MARK: - Images: tools

    static func convertImage(_ url: URL, to format: OutputFormat) throws -> URL {
        let output = OutputPath.url(for: url, suffix: nil, ext: format.ext)
        if format == .pdf {
            try imagesToPDF([url], output: output)
            return output
        }
        let source = try source(url)
        let props = properties(source)
        if format == .jpg, props[kCGImagePropertyHasAlpha] as? Bool == true {
            let flat = try flattened(orientedImage(url))
            try write(flat, to: output, type: .jpeg, quality: 0.9, properties: upright(props))
            return output
        }
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, format.utType.identifier as CFString, 1, nil) else {
            throw ToolError("This Mac can't write \(format.label).")
        }
        // Straight from the source: keeps metadata and orientation.
        CGImageDestinationAddImageFromSource(destination, source, 0, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ToolError("Couldn't save \(output.lastPathComponent).") }
        return output
    }

    static func resizeImage(_ url: URL, _ option: ResizeOption) throws -> URL {
        let source = try source(url)
        let props = properties(source)
        let size = pixelSize(props)
        let longest = max(size.width, size.height)
        let target: Int
        switch option {
        case .percent(let p): target = Int((Double(longest) * p).rounded())
        case .longestSide(let px): target = min(px, longest)
        }
        let image = try orientedImage(url, maxPixel: max(target, 1))
        let type = writableType(source)
        let output = OutputPath.url(for: url, suffix: option.suffix, ext: ext(type))
        try write(image, to: output, type: type, quality: 0.9, properties: upright(props))
        return output
    }

    /// Re-encodes lossy with the options from the Compress window. Auto: JPEG and HEIC
    /// stay what they are, everything else becomes JPEG (HEIC when it has transparency).
    /// Returns the encoded file without writing it, so the window can show the result.
    static func compressedImage(_ url: URL, _ options: CompressOptions) throws -> (data: Data, type: UTType) {
        let source = try source(url)
        let props = properties(source)
        let alpha = props[kCGImagePropertyHasAlpha] as? Bool == true
        let own = UTType(CGImageSourceGetType(source) as String? ?? "")
        let type: UTType = switch options.format {
        case .auto: own == .jpeg ? .jpeg : own == .heic ? .heic : alpha ? .heic : .jpeg
        case .jpg: .jpeg
        case .heic: .heic
        case .avif: UTType("public.avif") ?? .heic
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw ToolError("This Mac can't write \(ext(type).uppercased()).")
        }
        let size = pixelSize(props)
        let shrink = options.maxPixel > 0 && max(size.width, size.height) > options.maxPixel
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        var meta: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: options.quality]
        if shrink || (alpha && type == .jpeg) {
            // New pixels: scaled (and upright), flattened onto white for JPEG.
            var image = try orientedImage(url, maxPixel: shrink ? options.maxPixel : nil)
            if alpha && type == .jpeg { image = try flattened(image) }
            if !options.stripMetadata { meta.merge(upright(props)) { new, _ in new } }
            CGImageDestinationAddImage(destination, image, meta as CFDictionary)
        } else {
            // Straight from the source: keeps orientation (and metadata unless stripped).
            if options.stripMetadata {
                meta[kCGImagePropertyGPSDictionary] = kCFNull
                meta[kCGImagePropertyExifDictionary] = kCFNull
                meta[kCGImagePropertyIPTCDictionary] = kCFNull
                meta[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFOrientation: orientation]
            }
            CGImageDestinationAddImageFromSource(destination, source, 0, meta as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { throw ToolError("Couldn't compress \(url.lastPathComponent).") }
        return (data as Data, type)
    }

    static func compressImage(_ url: URL, _ options: CompressOptions) throws -> (url: URL, before: Int64, after: Int64) {
        let (data, type) = try compressedImage(url, options)
        let output = OutputPath.url(for: url, suffix: "compressed", ext: ext(type))
        try data.write(to: output, options: .atomic)
        return (output, fileSize(url), Int64(data.count))
    }

    static func removeBackground(_ url: URL) throws -> URL {
        let image = try orientedImage(url)
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else {
            throw ToolError("Couldn't find a subject in \(url.lastPathComponent).")
        }
        let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false)
        let masked = CIImage(cvPixelBuffer: buffer)
        guard let cutout = ciContext.createCGImage(masked, from: masked.extent) else { throw ToolError("Not enough memory for this image.") }
        let output = OutputPath.url(for: url, suffix: "no background", ext: "png")
        try write(cutout, to: output, type: .png)
        return output
    }

    static func addBackground(_ url: URL, color: RGB) throws -> URL {
        let flat = try flattened(orientedImage(url), on: color)
        let output = OutputPath.url(for: url, suffix: "background", ext: "jpg")
        try write(flat, to: output, type: .jpeg, quality: 0.92)
        return output
    }

    /// Faces get pixelated; emails, phone numbers, addresses, IBANs and long numbers
    /// get a black bar. Returns how many spots were hidden.
    static func redact(_ url: URL) throws -> (url: URL, spots: Int) {
        let source = try source(url)
        let image = try orientedImage(url)
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = false
        let faces = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: image).perform([text, faces])

        var bars: [CGRect] = []
        for observation in text.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            for range in sensitiveRanges(in: candidate.string) {
                if let box = try? candidate.boundingBox(for: range)?.boundingBox {
                    bars.append(VNImageRectForNormalizedRect(box, image.width, image.height))
                }
            }
        }
        let faceRects: [CGRect] = (faces.results ?? []).map { face in
            let rect = VNImageRectForNormalizedRect(face.boundingBox, image.width, image.height)
            return rect.insetBy(dx: -rect.width * 0.1, dy: -rect.height * 0.15)
        }
        guard !bars.isEmpty || !faceRects.isEmpty else {
            throw ToolError("Nothing to hide – no faces, emails or numbers found.")
        }

        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw ToolError("Not enough memory for this image.") }
        context.draw(image, in: rect)
        if !faceRects.isEmpty {
            let input = CIImage(cgImage: image)
            let scale = max(rect.width, rect.height) / 45
            let pixelated = input.clampedToExtent()
                .applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: scale])
                .cropped(to: input.extent)
            if let pixels = ciContext.createCGImage(pixelated, from: input.extent) {
                context.saveGState()
                for face in faceRects {
                    context.addPath(CGPath(roundedRect: face, cornerWidth: face.width * 0.2, cornerHeight: face.width * 0.2, transform: nil))
                }
                context.clip()
                context.draw(pixels, in: rect)
                context.restoreGState()
            }
        }
        context.setFillColor(CGColor(gray: 0.06, alpha: 1))
        for bar in bars {
            let padded = bar.insetBy(dx: -bar.height * 0.2, dy: -bar.height * 0.18)
            context.addPath(CGPath(roundedRect: padded, cornerWidth: padded.height * 0.22, cornerHeight: padded.height * 0.22, transform: nil))
            context.fillPath()
        }
        guard let result = context.makeImage() else { throw ToolError("Not enough memory for this image.") }
        let type = writableType(source)
        let output = OutputPath.url(for: url, suffix: "redacted", ext: ext(type))
        // Metadata dropped on purpose: a redacted copy shouldn't carry GPS along.
        try write(result, to: output, type: type, quality: 0.92)
        return (output, bars.count + faceRects.count)
    }

    static func sensitiveRanges(in string: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        let whole = NSRange(string.startIndex..., in: string)
        let types: NSTextCheckingResult.CheckingType = [.phoneNumber, .address]
        if let detector = try? NSDataDetector(types: types.rawValue) {
            for match in detector.matches(in: string, range: whole) {
                if let range = Range(match.range, in: string) { ranges.append(range) }
            }
        }
        let patterns = [
            #"[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}"#,               // email
            #"\b[A-Z]{2}\d{2}(?:\s?[A-Z0-9]{4}){2,7}(?:\s?[A-Z0-9]{1,4})?\b"#, // IBAN
            #"\d(?:[\s\-./]?\d){5,}"#,                                 // 6+ digits: cards, IDs, accounts
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in regex.matches(in: string, range: whole) {
                if let range = Range(match.range, in: string) { ranges.append(range) }
            }
        }
        return ranges
    }

    static func readQR(_ urls: [URL]) throws -> [String] {
        var payloads: [String] = []
        for url in urls {
            let request = VNDetectBarcodesRequest()
            try VNImageRequestHandler(cgImage: orientedImage(url)).perform([request])
            payloads += (request.results ?? []).compactMap(\.payloadStringValue)
        }
        return payloads
    }

    static func recognizeText(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        // Top to bottom, then left to right.
        let lines = (request.results ?? []).sorted {
            abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.01 ? $0.boundingBox.midY > $1.boundingBox.midY : $0.boundingBox.minX < $1.boundingBox.minX
        }
        return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    static func imageText(_ urls: [URL]) throws -> String {
        try urls.map { try recognizeText(orientedImage($0)) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Lossless where ImageIO can (JPEG, PNG, TIFF, HEIC), re-encoded otherwise.
    static func cleanMetadata(_ url: URL, locationOnly: Bool) throws -> URL {
        let source = try source(url)
        let props = properties(source)
        let type = writableType(source)
        let output = OutputPath.url(for: url, suffix: locationOnly ? "no location" : "clean", ext: ext(type))
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type.identifier as CFString, 1, nil) else {
            throw ToolError("This Mac can't write that format.")
        }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        var options: [CFString: Any] = [kCGImageMetadataShouldExcludeGPS: true]
        if !locationOnly {
            options[kCGImageDestinationMetadata] = CGImageMetadataCreateMutable()
            options[kCGImageDestinationMergeMetadata] = false
            options[kCGImageMetadataShouldExcludeXMP] = true
            options[kCGImageDestinationOrientation] = orientation
        }
        if CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil) {
            return output
        }
        // Fallback: re-encode and blank out the metadata dictionaries.
        guard let fallback = CGImageDestinationCreateWithURL(output as CFURL, type.identifier as CFString, 1, nil) else {
            throw ToolError("Couldn't save \(output.lastPathComponent).")
        }
        var blank: [CFString: Any] = [kCGImagePropertyGPSDictionary: kCFNull as Any, kCGImageDestinationLossyCompressionQuality: 0.95]
        if !locationOnly {
            blank[kCGImagePropertyExifDictionary] = kCFNull
            blank[kCGImagePropertyIPTCDictionary] = kCFNull
            blank[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFOrientation: orientation]
        }
        CGImageDestinationAddImageFromSource(fallback, source, 0, blank as CFDictionary)
        guard CGImageDestinationFinalize(fallback) else { throw ToolError("Couldn't save \(output.lastPathComponent).") }
        return output
    }

    /// Rotation, flips, colour and crop; used live by the editor and for saving.
    static func apply(_ edit: ImageEdit, to image: CGImage) -> CGImage? {
        var ci = CIImage(cgImage: image)
        if edit.flipH { ci = ci.transformed(by: CGAffineTransform(scaleX: -1, y: 1)) }
        if edit.flipV { ci = ci.transformed(by: CGAffineTransform(scaleX: 1, y: -1)) }
        let turns = ((edit.quarterTurns % 4) + 4) % 4
        if turns > 0 { ci = ci.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(turns) * .pi / 2)) }
        ci = ci.transformed(by: CGAffineTransform(translationX: -ci.extent.minX, y: -ci.extent.minY))
        if edit.adjusts {
            ci = ci.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: edit.brightness,
                kCIInputContrastKey: edit.contrast,
                kCIInputSaturationKey: edit.saturation,
            ])
        }
        var extent = CGRect(origin: .zero, size: CGSize(width: image.width, height: image.height))
        if turns % 2 == 1 { extent.size = CGSize(width: extent.height, height: extent.width) }
        if let crop = edit.crop {
            // Normalised, top-left origin → Core Image's bottom-left pixels.
            extent = CGRect(
                x: extent.width * crop.minX, y: extent.height * (1 - crop.maxY),
                width: extent.width * crop.width, height: extent.height * crop.height
            ).integral
        }
        return ciContext.createCGImage(ci, from: extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    static func editImage(_ url: URL, _ edit: ImageEdit) throws -> URL {
        let source = try source(url)
        guard let result = apply(edit, to: try orientedImage(url)) else { throw ToolError("Not enough memory for this image.") }
        let type = writableType(source)
        let output = OutputPath.url(for: url, suffix: "edited", ext: ext(type))
        try write(result, to: output, type: type, quality: 0.92, properties: upright(properties(source)))
        return output
    }

    // MARK: - PDF

    static func imagesToPDF(_ urls: [URL], output: URL) throws {
        let document = PDFDocument()
        for url in urls {
            if FileKind(url) == .pdf {
                guard let pdf = PDFDocument(url: url) else { throw ToolError("Can't read \(url.lastPathComponent).") }
                for index in 0..<pdf.pageCount {
                    if let page = pdf.page(at: index) { document.insert(page, at: document.pageCount) }
                }
            } else {
                let image = try orientedImage(url)
                let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
                guard let page = PDFPage(image: nsImage) else { throw ToolError("Can't put \(url.lastPathComponent) in a PDF.") }
                document.insert(page, at: document.pageCount)
            }
        }
        guard document.write(to: output) else { throw ToolError("Couldn't save \(output.lastPathComponent).") }
    }

    static func combinePDF(_ urls: [URL]) throws -> URL {
        guard let first = urls.first else { throw ToolError("Nothing to combine.") }
        let output = OutputPath.unique(OutputPath.folder(for: first).appendingPathComponent("Combined.pdf"))
        try imagesToPDF(urls, output: output)
        return output
    }

    static func compressPDF(_ url: URL) throws -> (url: URL, before: Int64, after: Int64) {
        guard let document = PDFDocument(url: url) else { throw ToolError("Can't read \(url.lastPathComponent).") }
        let output = OutputPath.url(for: url, suffix: "compressed", ext: "pdf")
        let options: [PDFDocumentWriteOption: Any] = [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true]
        guard document.write(to: output, withOptions: options) else { throw ToolError("Couldn't save \(output.lastPathComponent).") }
        return (output, fileSize(url), fileSize(output))
    }

    /// The PDF's text layer; scanned pages are read with OCR.
    static func pdfText(_ url: URL) throws -> String {
        guard let document = PDFDocument(url: url) else { throw ToolError("Can't read \(url.lastPathComponent).") }
        if let text = document.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
        return try renderPages(url, scale: 2).map(recognizeText).joined(separator: "\n\n")
    }

    static func splitPDF(_ url: URL) throws -> URL {
        guard let document = PDFDocument(url: url) else { throw ToolError("Can't read \(url.lastPathComponent).") }
        guard document.pageCount > 1 else { throw ToolError("\(url.lastPathComponent) has just one page.") }
        let base = url.deletingPathExtension().lastPathComponent
        let folder = OutputPath.unique(OutputPath.folder(for: url).appendingPathComponent("\(base) pages"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index)?.copy() as? PDFPage else { continue }
            let single = PDFDocument()
            single.insert(page, at: 0)
            single.write(to: folder.appendingPathComponent("\(base) – \(index + 1).pdf"))
        }
        return folder
    }

    /// Renders every page on white, at `scale` × 72 dpi.
    static func renderPages(_ url: URL, scale: CGFloat) throws -> [CGImage] {
        guard let document = CGPDFDocument(url as CFURL) else { throw ToolError("Can't read \(url.lastPathComponent).") }
        return (1...max(document.numberOfPages, 1)).compactMap { number in
            guard let page = document.page(at: number) else { return nil }
            let box = page.getBoxRect(.cropBox)
            let rotated = page.rotationAngle % 180 != 0
            let size = CGSize(width: (rotated ? box.height : box.width) * scale, height: (rotated ? box.width : box.height) * scale)
            guard let context = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return nil }
            context.setFillColor(.white)
            context.fill(CGRect(origin: .zero, size: size))
            context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            return context.makeImage()
        }
    }

    static func pdfToImages(_ url: URL, format: OutputFormat) throws -> [URL] {
        let pages = try renderPages(url, scale: 2)
        let type: UTType = format == .jpg ? .jpeg : .png
        if pages.count == 1 {
            let output = OutputPath.url(for: url, suffix: nil, ext: format.ext)
            try write(pages[0], to: output, type: type, quality: 0.9)
            return [output]
        }
        let base = url.deletingPathExtension().lastPathComponent
        let folder = OutputPath.unique(OutputPath.folder(for: url).appendingPathComponent("\(base) \(format.label)"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, page) in pages.enumerated() {
            try write(page, to: folder.appendingPathComponent("\(base) – \(index + 1).\(format.ext)"), type: type, quality: 0.9)
        }
        return [folder]
    }

    static func pdfToText(_ url: URL) throws -> URL {
        let output = OutputPath.url(for: url, suffix: nil, ext: "txt")
        try pdfText(url).write(to: output, atomically: true, encoding: .utf8)
        return output
    }

    static func cleanPDF(_ url: URL) throws -> URL {
        guard let document = PDFDocument(url: url) else { throw ToolError("Can't read \(url.lastPathComponent).") }
        document.documentAttributes = [:]
        let output = OutputPath.url(for: url, suffix: "clean", ext: "pdf")
        guard document.write(to: output) else { throw ToolError("Couldn't save \(output.lastPathComponent).") }
        return output
    }

    // MARK: - Video and audio

    static func export(
        _ asset: AVAsset, preset: String, to url: URL, type: AVFileType,
        configure: (AVAssetExportSession) -> Void = { _ in }
    ) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ToolError("This file can't be exported that way.")
        }
        configure(session)
        if #available(macOS 15, *) {
            try await session.export(to: url, as: type)
        } else {
            session.outputURL = url
            session.outputFileType = type
            await session.export()
            if session.status != .completed {
                throw session.error ?? ToolError("The export didn't finish.")
            }
        }
    }

    static func fileType(for url: URL) -> (AVFileType, String) {
        url.pathExtension.lowercased() == "mov" ? (.mov, "mov") : (.mp4, "mp4")
    }

    static func compressVideo(_ url: URL) async throws -> (url: URL, before: Int64, after: Int64) {
        let output = OutputPath.url(for: url, suffix: "compressed", ext: "mp4")
        try await export(AVURLAsset(url: url), preset: AVAssetExportPresetHEVC1920x1080, to: output, type: .mp4)
        return (output, fileSize(url), fileSize(output))
    }

    /// Copies tracks into a composition; `audio: false` leaves the sound out.
    static func composition(of urls: [URL], video: Bool = true, audio: Bool = true) async throws -> (AVMutableComposition, CGAffineTransform) {
        let composition = AVMutableComposition()
        let videoTrack = video ? composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) : nil
        let audioTrack = audio ? composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) : nil
        var transform = CGAffineTransform.identity
        var cursor = CMTime.zero
        for (index, url) in urls.enumerated() {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            let range = CMTimeRange(start: .zero, duration: duration)
            if let videoTrack, let source = try await asset.loadTracks(withMediaType: .video).first {
                try videoTrack.insertTimeRange(range, of: source, at: cursor)
                if index == 0 { transform = try await source.load(.preferredTransform) }
            }
            if let audioTrack, let source = try await asset.loadTracks(withMediaType: .audio).first {
                try audioTrack.insertTimeRange(range, of: source, at: cursor)
            }
            cursor = cursor + duration
        }
        videoTrack?.preferredTransform = transform
        for track in composition.tracks where track.segments.isEmpty { composition.removeTrack(track) }
        return (composition, transform)
    }

    static func muteVideo(_ url: URL) async throws -> URL {
        let (composition, _) = try await composition(of: [url], audio: false)
        let (type, ext) = fileType(for: url)
        let output = OutputPath.url(for: url, suffix: "muted", ext: ext)
        try await export(composition, preset: AVAssetExportPresetPassthrough, to: output, type: type)
        return output
    }

    /// Quarter turns clockwise. Only the orientation flag changes, nothing is re-encoded.
    static func rotateVideo(_ url: URL, quarterTurns: Int) async throws -> URL {
        let (composition, transform) = try await composition(of: [url])
        guard let track = composition.tracks(withMediaType: .video).first else { throw ToolError("No video in \(url.lastPathComponent).") }
        let shown = track.naturalSize.applying(transform)
        let (w, h) = (abs(shown.width), abs(shown.height))
        let turn: CGAffineTransform
        switch ((quarterTurns % 4) + 4) % 4 {
        case 1: turn = CGAffineTransform(rotationAngle: .pi / 2).concatenating(CGAffineTransform(translationX: h, y: 0))
        case 2: turn = CGAffineTransform(rotationAngle: .pi).concatenating(CGAffineTransform(translationX: w, y: h))
        case 3: turn = CGAffineTransform(rotationAngle: -.pi / 2).concatenating(CGAffineTransform(translationX: 0, y: w))
        default: turn = .identity
        }
        track.preferredTransform = transform.concatenating(turn)
        let (type, ext) = fileType(for: url)
        let output = OutputPath.url(for: url, suffix: "rotated", ext: ext)
        try await export(composition, preset: AVAssetExportPresetPassthrough, to: output, type: type)
        return output
    }

    static func speedVideo(_ url: URL, factor: Double) async throws -> URL {
        let (composition, _) = try await composition(of: [url])
        let duration = composition.duration
        composition.scaleTimeRange(CMTimeRange(start: .zero, duration: duration), toDuration: CMTimeMultiplyByFloat64(duration, multiplier: 1 / factor))
        let (type, ext) = fileType(for: url)
        let label = factor == factor.rounded() ? "\(Int(factor))×" : "\(factor)×"
        let output = OutputPath.url(for: url, suffix: label, ext: ext)
        try await export(composition, preset: AVAssetExportPresetHighestQuality, to: output, type: type) {
            $0.audioTimePitchAlgorithm = .spectral
        }
        return output
    }

    static func merge(_ urls: [URL], audioOnly: Bool) async throws -> URL {
        guard let first = urls.first else { throw ToolError("Nothing to merge.") }
        let (composition, _) = try await composition(of: urls, video: !audioOnly)
        let name = audioOnly ? "Merged.m4a" : "Merged.mov"
        let output = OutputPath.unique(OutputPath.folder(for: first).appendingPathComponent(name))
        if audioOnly {
            try await export(composition, preset: AVAssetExportPresetAppleM4A, to: output, type: .m4a)
        } else {
            try await export(composition, preset: AVAssetExportPresetHighestQuality, to: output, type: .mov)
        }
        return output
    }

    static func convertVideo(_ url: URL, to format: OutputFormat) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let output = OutputPath.url(for: url, suffix: nil, ext: format.ext)
        switch format {
        case .gif:
            try await videoToGIF(asset, output: output)
        case .m4a:
            try await export(asset, preset: AVAssetExportPresetAppleM4A, to: output, type: .m4a)
        default:
            let type: AVFileType = format == .mov ? .mov : .mp4
            // Just a new container if the codecs allow it, re-encoded otherwise.
            let passthrough = await AVAssetExportSession.compatibility(ofExportPreset: AVAssetExportPresetPassthrough, with: asset, outputFileType: type)
            try await export(asset, preset: passthrough ? AVAssetExportPresetPassthrough : AVAssetExportPresetHighestQuality, to: output, type: type)
        }
        return output
    }

    /// 10 fps, at most 480 px and 15 s – GIFs get big fast.
    static func videoToGIF(_ asset: AVAsset, output: URL) async throws {
        let duration = try await asset.load(.duration).seconds
        let fps = 10.0
        let count = max(1, Int(min(duration, 15) * fps))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        let tolerance = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw ToolError("Couldn't create the GIF.")
        }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary
        for index in 0..<count {
            let time = CMTime(seconds: Double(index) / fps, preferredTimescale: 600)
            let image = try await generator.image(at: time).image
            CGImageDestinationAddImage(destination, image, frame)
        }
        guard CGImageDestinationFinalize(destination) else { throw ToolError("Couldn't save \(output.lastPathComponent).") }
    }

    static func convertAudio(_ url: URL, to format: OutputFormat) throws -> URL {
        let output = OutputPath.url(for: url, suffix: nil, ext: format.ext)
        let args: [String]
        switch format {
        case .wav: args = ["-f", "WAVE", "-d", "LEI16"]
        case .aiff: args = ["-f", "AIFF", "-d", "BEI16"]
        default: args = ["-f", "m4af", "-d", "aac", "-b", "256000"]
        }
        try run("/usr/bin/afconvert", args + [url.path, output.path])
        return output
    }

    // MARK: - Documents

    static func convertDocument(_ url: URL, to format: OutputFormat) throws -> URL {
        let output = OutputPath.url(for: url, suffix: nil, ext: format.ext)
        try run("/usr/bin/textutil", ["-convert", format.rawValue, url.path, "-output", output.path])
        return output
    }

    // MARK: - Archives

    static func zip(_ urls: [URL]) throws -> URL {
        guard let first = urls.first else { throw ToolError("Nothing to zip.") }
        if urls.count == 1 {
            let output = OutputPath.url(for: first, suffix: nil, ext: "zip")
            try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, output.path])
            return output
        }
        let parent = first.deletingLastPathComponent()
        let output = OutputPath.unique(OutputPath.folder(for: first).appendingPathComponent("Archive.zip"))
        if urls.allSatisfy({ $0.deletingLastPathComponent() == parent }) {
            try run("/usr/bin/zip", ["-r", "-y", "-q", output.path] + urls.map(\.lastPathComponent), in: parent)
        } else {
            // From different folders: gather copies in a temporary "Archive" folder first.
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Archive")
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temp.deletingLastPathComponent()) }
            for url in urls {
                try FileManager.default.copyItem(at: url, to: OutputPath.unique(temp.appendingPathComponent(url.lastPathComponent)))
            }
            try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", temp.path, output.path])
        }
        return output
    }

    static func unzip(_ urls: [URL]) throws -> [URL] {
        try urls.map { url in
            let folder = OutputPath.unique(OutputPath.folder(for: url).appendingPathComponent(url.deletingPathExtension().lastPathComponent))
            try run("/usr/bin/ditto", ["-x", "-k", url.path, folder.path])
            return folder
        }
    }

    // MARK: - Helpers

    static func run(_ tool: String, _ arguments: [String], in directory: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw ToolError(message?.isEmpty == false ? message! : "\(URL(fileURLWithPath: tool).lastPathComponent) failed.")
        }
    }

    static func sizeChange(before: Int64, after: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        guard before > 0 else { return formatter.string(fromByteCount: after) }
        let percent = Int((1 - Double(after) / Double(before)) * 100)
        return "\(formatter.string(fromByteCount: before)) → \(formatter.string(fromByteCount: after))" + (percent > 0 ? " (−\(percent) %)" : "")
    }
}
