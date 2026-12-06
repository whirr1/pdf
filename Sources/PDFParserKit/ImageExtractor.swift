import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

public struct ImageExtractionResult: Sendable {
    /// Files written, in document order.
    public var written: [URL]
    /// Images that could not be exported, with the reason.
    public var skipped: [String]
}

/// Saves the embedded images of a document to disk.
///
/// JPEG and JPEG 2000 data is written untouched; other images are decoded and
/// written as PNG (or TIFF for CMYK).
public enum ImageExtractor {
    public static func extract(
        from document: PDFDocument,
        pageIndices: [Int]? = nil,
        to directory: URL
    ) throws -> ImageExtractionResult {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let indices = PDFParser.validIndices(pageIndices, in: document)
        var result = ImageExtractionResult(written: [], skipped: [])
        var seen = Set<PDFObjectID>()
        var usedNames = Set<String>()

        ResourceScanner.walk(
            document: document,
            pageIndices: indices,
            font: { _, _ in },
            image: { stream, name, page in
                guard seen.insert(PDFObjectID(stream)).inserted else { return }

                let stem = "page\(page)-\(sanitize(name))"
                var baseName = stem
                var counter = 2
                while usedNames.contains(baseName) {
                    baseName = "\(stem)-\(counter)"
                    counter += 1
                }
                usedNames.insert(baseName)

                do {
                    if let url = try write(stream: stream, baseName: baseName, in: directory) {
                        result.written.append(url)
                    } else {
                        result.skipped.append("\(baseName): unsupported image encoding")
                    }
                } catch {
                    result.skipped.append("\(baseName): \(error.localizedDescription)")
                }
            }
        )
        return result
    }

    static func write(stream: CGPDFStreamRef, baseName: String, in directory: URL) throws -> URL? {
        guard let payload = PDFObjects.data(of: stream) else { return nil }

        if payload.format == .raw {
            guard
                let dictionary = CGPDFStreamGetDictionary(stream),
                let image = RawImageDecoder.makeImage(data: payload.data, dictionary: dictionary)
            else { return nil }
            let isCMYK = image.colorSpace?.model == .cmyk
            let url = directory.appendingPathComponent(baseName + (isCMYK ? ".tiff" : ".png"))
            try writeImage(image, to: url, type: isCMYK ? .tiff : .png)
            return url
        }

        let fileExtension = payload.format == .jpegEncoded ? "jpg" : "jp2"
        let url = directory.appendingPathComponent(baseName + "." + fileExtension)
        try payload.data.write(to: url, options: .atomic)
        return url
    }

    static func writeImage(_ image: CGImage, to url: URL, type: UTType) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
    }

    static func sanitize(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return cleaned.isEmpty ? "image" : cleaned
    }
}

/// Turns the decoded sample data of an image XObject into a `CGImage`.
enum RawImageDecoder {
    static func makeImage(data: Data, dictionary: CGPDFDictionaryRef) -> CGImage? {
        guard
            let width = PDFObjects.integer(dictionary, "Width"),
            let height = PDFObjects.integer(dictionary, "Height"),
            width > 0, height > 0
        else { return nil }

        let isMask = PDFObjects.boolean(dictionary, "ImageMask") ?? false
        let bitsPerComponent = isMask ? 1 : (PDFObjects.integer(dictionary, "BitsPerComponent") ?? 8)
        guard [1, 2, 4, 8, 16].contains(bitsPerComponent) else { return nil }

        let colorSpace: CGColorSpace
        if isMask {
            colorSpace = CGColorSpaceCreateDeviceGray()
        } else {
            guard
                let object = PDFObjects.object(dictionary, "ColorSpace"),
                let space = makeColorSpace(object, depth: 0)
            else { return nil }
            colorSpace = space
        }

        let components = colorSpace.model == .indexed ? 1 : colorSpace.numberOfComponents
        let bitsPerPixel = bitsPerComponent * components
        let bytesPerRow = (width * bitsPerPixel + 7) / 8
        guard
            data.count >= bytesPerRow * height,
            let provider = CGDataProvider(data: data as CFData)
        else { return nil }

        var decode: [CGFloat]?
        if let array = PDFObjects.array(dictionary, "Decode") {
            let values = PDFObjects.arrayNumbers(array)
            if values.count == components * 2 { decode = values }
        }

        var bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)
        if bitsPerComponent == 16 { bitmapInfo.insert(.byteOrder16Big) }

        func build(_ decodePointer: UnsafePointer<CGFloat>?) -> CGImage? {
            CGImage(
                width: width,
                height: height,
                bitsPerComponent: bitsPerComponent,
                bitsPerPixel: bitsPerPixel,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: decodePointer,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        }

        if let decode {
            return decode.withUnsafeBufferPointer { build($0.baseAddress) }
        }
        return build(nil)
    }

    /// Decodes JPEG / JPEG 2000 data (or anything else ImageIO understands).
    static func decodeEncoded(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Decodes any image XObject stream, encoded or raw.
    static func image(from stream: CGPDFStreamRef) -> CGImage? {
        guard let payload = PDFObjects.data(of: stream) else { return nil }
        if payload.format != .raw { return decodeEncoded(payload.data) }
        guard let dictionary = CGPDFStreamGetDictionary(stream) else { return nil }
        return makeImage(data: payload.data, dictionary: dictionary)
    }

    static func makeColorSpace(_ object: CGPDFObjectRef, depth: Int) -> CGColorSpace? {
        guard depth < 4 else { return nil }
        if let name = PDFObjects.nameValue(object) { return deviceColorSpace(named: name) }
        guard
            let array = PDFObjects.arrayValue(object),
            let family = PDFObjects.arrayName(array, 0)
        else { return nil }

        switch family {
        case "ICCBased":
            guard let stream = PDFObjects.arrayStream(array, 1) else { return nil }
            if let profile = PDFObjects.data(of: stream),
               let space = CGColorSpace(iccData: profile.data as CFData) {
                return space
            }
            if let streamDictionary = CGPDFStreamGetDictionary(stream),
               let components = PDFObjects.integer(streamDictionary, "N") {
                return deviceColorSpace(components: components)
            }
            return nil

        case "Indexed", "I":
            guard
                CGPDFArrayGetCount(array) >= 4,
                let baseObject = PDFObjects.arrayObject(array, 1),
                let base = makeColorSpace(baseObject, depth: depth + 1),
                base.model != .indexed
            else { return nil }

            var highestIndex: CGPDFInteger = 0
            guard
                CGPDFArrayGetInteger(array, 2, &highestIndex),
                highestIndex >= 0, highestIndex <= 255,
                let table = lookupTable(array, index: 3),
                table.count >= (highestIndex + 1) * base.numberOfComponents
            else { return nil }

            return table.withUnsafeBytes { raw -> CGColorSpace? in
                guard let pointer = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
                return CGColorSpace(indexedBaseSpace: base, last: Int(highestIndex), colorTable: pointer)
            }

        default:
            return deviceColorSpace(named: family)
        }
    }

    private static func lookupTable(_ array: CGPDFArrayRef, index: Int) -> Data? {
        guard let object = PDFObjects.arrayObject(array, index) else { return nil }
        if let string = PDFObjects.stringValue(object) { return PDFObjects.bytes(string) }
        if let stream = PDFObjects.streamValue(object) { return PDFObjects.data(of: stream)?.data }
        return nil
    }

    private static func deviceColorSpace(named name: String) -> CGColorSpace? {
        switch name {
        case "DeviceRGB", "RGB", "CalRGB": return CGColorSpaceCreateDeviceRGB()
        case "DeviceGray", "G", "CalGray": return CGColorSpaceCreateDeviceGray()
        case "DeviceCMYK", "CMYK": return CGColorSpaceCreateDeviceCMYK()
        default: return nil
        }
    }

    private static func deviceColorSpace(components: Int) -> CGColorSpace? {
        switch components {
        case 1: return CGColorSpaceCreateDeviceGray()
        case 3: return CGColorSpaceCreateDeviceRGB()
        case 4: return CGColorSpaceCreateDeviceCMYK()
        default: return nil
        }
    }
}
