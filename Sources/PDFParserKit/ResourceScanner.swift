import CoreGraphics
import Foundation
import PDFKit

/// Walks page resource dictionaries (including nested form XObjects) to find
/// the fonts and images a document uses.
enum ResourceScanner {
    struct Result {
        var fonts: [FontInfo]
        var images: [ImageInfo]
    }

    static func scan(document: PDFDocument, pageIndices: [Int]) -> Result {
        var fontKeys: [String] = []
        var fontsByKey: [String: FontInfo] = [:]
        var imageKeys: [PDFObjectID] = []
        var imagesByStream: [PDFObjectID: ImageInfo] = [:]

        walk(
            document: document,
            pageIndices: pageIndices,
            font: { dict, page in
                let described = describeFont(dict)
                let key = "\(described.baseFont)|\(described.subtype)|\(described.isEmbedded)"
                if var existing = fontsByKey[key] {
                    if !existing.pages.contains(page) { existing.pages.append(page) }
                    fontsByKey[key] = existing
                } else {
                    var info = described
                    info.pages = [page]
                    fontsByKey[key] = info
                    fontKeys.append(key)
                }
            },
            image: { stream, name, page in
                let key = PDFObjectID(stream)
                if var existing = imagesByStream[key] {
                    if !existing.pages.contains(page) { existing.pages.append(page) }
                    imagesByStream[key] = existing
                } else if var info = describeImage(stream, name: name) {
                    info.pages = [page]
                    imagesByStream[key] = info
                    imageKeys.append(key)
                }
            }
        )

        let fonts = fontKeys.compactMap { fontsByKey[$0] }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        let images = imageKeys.compactMap { imagesByStream[$0] }
        return Result(fonts: fonts, images: images)
    }

    /// Calls `font` for every font dictionary and `image` for every image XObject
    /// reachable from the given pages. Page numbers passed to the callbacks are 1-based.
    static func walk(
        document: PDFDocument,
        pageIndices: [Int],
        font: (CGPDFDictionaryRef, Int) -> Void,
        image: (CGPDFStreamRef, String, Int) -> Void
    ) {
        for index in pageIndices {
            guard
                let page = document.page(at: index),
                let pageDictionary = page.pageRef?.dictionary,
                let resources = inheritedResources(of: pageDictionary)
            else { continue }

            var visited = Set<PDFObjectID>()
            walk(
                resources: resources,
                pageNumber: index + 1,
                depth: 0,
                visited: &visited,
                font: font,
                image: image
            )
        }
    }

    private static func walk(
        resources: CGPDFDictionaryRef,
        pageNumber: Int,
        depth: Int,
        visited: inout Set<PDFObjectID>,
        font: (CGPDFDictionaryRef, Int) -> Void,
        image: (CGPDFStreamRef, String, Int) -> Void
    ) {
        guard depth < 16, visited.insert(PDFObjectID(resources)).inserted else { return }

        if let fonts = PDFObjects.dictionary(resources, "Font") {
            for entry in PDFObjects.entries(fonts) {
                guard let fontDictionary = PDFObjects.dictionaryValue(entry.object) else { continue }
                font(fontDictionary, pageNumber)
                // Type 3 glyph procedures can reference their own resources.
                if let nested = PDFObjects.dictionary(fontDictionary, "Resources") {
                    walk(resources: nested, pageNumber: pageNumber, depth: depth + 1,
                         visited: &visited, font: font, image: image)
                }
            }
        }

        if let xObjects = PDFObjects.dictionary(resources, "XObject") {
            for entry in PDFObjects.entries(xObjects) {
                guard
                    let stream = PDFObjects.streamValue(entry.object),
                    let dictionary = CGPDFStreamGetDictionary(stream)
                else { continue }

                switch PDFObjects.name(dictionary, "Subtype") ?? "" {
                case "Image":
                    image(stream, entry.key, pageNumber)
                case "Form":
                    if let nested = PDFObjects.dictionary(dictionary, "Resources") {
                        walk(resources: nested, pageNumber: pageNumber, depth: depth + 1,
                             visited: &visited, font: font, image: image)
                    }
                default:
                    break
                }
            }
        }
    }

    /// Page resources can be inherited from ancestors in the page tree.
    private static func inheritedResources(of pageDictionary: CGPDFDictionaryRef) -> CGPDFDictionaryRef? {
        var current: CGPDFDictionaryRef? = pageDictionary
        var hops = 0
        while let dictionary = current, hops < 32 {
            if let resources = PDFObjects.dictionary(dictionary, "Resources") { return resources }
            current = PDFObjects.dictionary(dictionary, "Parent")
            hops += 1
        }
        return nil
    }

    // MARK: Fonts

    static func describeFont(_ font: CGPDFDictionaryRef) -> FontInfo {
        let baseFont = PDFObjects.name(font, "BaseFont") ?? PDFObjects.name(font, "Name") ?? "Unnamed"
        let subtype = PDFObjects.name(font, "Subtype") ?? "Unknown"

        var descriptor = PDFObjects.dictionary(font, "FontDescriptor")
        var displaySubtype = subtype
        if subtype == "Type0",
           let descendants = PDFObjects.array(font, "DescendantFonts"),
           let descendant = PDFObjects.arrayDictionary(descendants, 0) {
            descriptor = PDFObjects.dictionary(descendant, "FontDescriptor") ?? descriptor
            if let cidType = PDFObjects.name(descendant, "Subtype") {
                displaySubtype = "Type0 (\(cidType))"
            }
        }

        var isEmbedded = subtype == "Type3"
        if let descriptor {
            let fontFileKeys = ["FontFile", "FontFile2", "FontFile3"]
            isEmbedded = isEmbedded || fontFileKeys.contains { PDFObjects.stream(descriptor, $0) != nil }
        }

        var encoding: String?
        if let object = PDFObjects.object(font, "Encoding") {
            if let name = PDFObjects.nameValue(object) {
                encoding = name
            } else if let dictionary = PDFObjects.dictionaryValue(object) {
                encoding = PDFObjects.name(dictionary, "BaseEncoding").map { "\($0) + Differences" } ?? "Custom"
            } else if PDFObjects.streamValue(object) != nil {
                encoding = "Embedded CMap"
            }
        }

        let (name, isSubset) = splitSubsetPrefix(baseFont)
        return FontInfo(
            name: name,
            baseFont: baseFont,
            subtype: displaySubtype,
            encoding: encoding,
            isEmbedded: isEmbedded,
            isSubset: isSubset,
            pages: []
        )
    }

    /// Subset fonts are named like `ABCDEF+Helvetica`.
    static func splitSubsetPrefix(_ name: String) -> (name: String, isSubset: Bool) {
        let parts = name.split(separator: "+", maxSplits: 1)
        if parts.count == 2,
           parts[0].count == 6,
           parts[0].allSatisfy({ $0.isASCII && $0.isUppercase }) {
            return (String(parts[1]), true)
        }
        return (name, false)
    }

    // MARK: Images

    static func describeImage(_ stream: CGPDFStreamRef, name: String) -> ImageInfo? {
        guard let dictionary = CGPDFStreamGetDictionary(stream) else { return nil }
        let isMask = PDFObjects.boolean(dictionary, "ImageMask") ?? false
        return ImageInfo(
            name: name,
            width: PDFObjects.integer(dictionary, "Width") ?? 0,
            height: PDFObjects.integer(dictionary, "Height") ?? 0,
            bitsPerComponent: isMask ? 1 : PDFObjects.integer(dictionary, "BitsPerComponent"),
            colorSpace: isMask ? "Stencil mask" : PDFObjects.object(dictionary, "ColorSpace").flatMap(describeColorSpace),
            filters: PDFObjects.object(dictionary, "Filter").map(PDFObjects.names) ?? [],
            isMask: isMask,
            pages: []
        )
    }

    static func describeColorSpace(_ object: CGPDFObjectRef) -> String? {
        if let name = PDFObjects.nameValue(object) { return name }
        guard
            let array = PDFObjects.arrayValue(object),
            let family = PDFObjects.arrayName(array, 0)
        else { return nil }

        switch family {
        case "ICCBased":
            guard
                let stream = PDFObjects.arrayStream(array, 1),
                let dictionary = CGPDFStreamGetDictionary(stream),
                let components = PDFObjects.integer(dictionary, "N")
            else { return "ICCBased" }
            let model: String
            switch components {
            case 1: model = "Gray"
            case 3: model = "RGB"
            case 4: model = "CMYK"
            default: model = "\(components) components"
            }
            return "ICCBased (\(model))"
        case "Indexed", "I":
            if let base = PDFObjects.arrayObject(array, 1), let baseName = describeColorSpace(base) {
                return "Indexed (\(baseName))"
            }
            return "Indexed"
        case "Separation":
            if let colorant = PDFObjects.arrayName(array, 1) {
                return "Separation (\(colorant))"
            }
            return family
        default:
            return family
        }
    }
}
