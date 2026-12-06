import CoreGraphics
import Foundation

/// A complete, serialisable description of a PDF document.
public struct PDFReport: Codable, Sendable {
    public var file: FileInfo?
    public var pdfVersion: String
    public var pageCount: Int
    public var isEncrypted: Bool
    public var isLocked: Bool
    public var permissions: Permissions
    public var metadata: Metadata
    public var statistics: Statistics
    public var outline: [OutlineEntry]
    public var pages: [PageInfo]
    public var fonts: [FontInfo]
    public var images: [ImageInfo]
}

public struct FileInfo: Codable, Sendable, Equatable {
    public var name: String
    public var path: String?
    public var sizeBytes: Int?

    public init(name: String, path: String? = nil, sizeBytes: Int? = nil) {
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
    }

    public init(url: URL) {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        self.init(name: url.lastPathComponent, path: url.path, sizeBytes: size)
    }
}

public struct Permissions: Codable, Sendable, Equatable {
    public var printing: Bool
    public var copying: Bool
    public var documentChanges: Bool
    public var documentAssembly: Bool
    public var commenting: Bool
    public var formFieldEntry: Bool
    public var contentAccessibility: Bool

    public struct Item: Identifiable, Sendable {
        public let name: String
        public let allowed: Bool
        public var id: String { name }
    }

    /// The permissions as a list of human-readable items, in a stable order.
    public var items: [Item] {
        [
            Item(name: "Printing", allowed: printing),
            Item(name: "Copying", allowed: copying),
            Item(name: "Changes", allowed: documentChanges),
            Item(name: "Page Assembly", allowed: documentAssembly),
            Item(name: "Commenting", allowed: commenting),
            Item(name: "Form Filling", allowed: formFieldEntry),
            Item(name: "Accessibility", allowed: contentAccessibility),
        ]
    }
}

public struct Metadata: Codable, Sendable, Equatable {
    public var title: String?
    public var author: String?
    public var subject: String?
    public var keywords: [String]
    public var creator: String?
    public var producer: String?
    public var creationDate: Date?
    public var modificationDate: Date?
}

public struct Statistics: Codable, Sendable, Equatable {
    public var characterCount: Int
    public var wordCount: Int
    public var annotationCount: Int
    public var linkCount: Int
    /// 1-based numbers of pages that have no extractable text (often scanned pages).
    public var pagesWithoutText: [Int]
}

public struct OutlineEntry: Codable, Sendable, Equatable {
    public var title: String
    /// 1-based page number the entry points at, if any.
    public var page: Int?
    public var children: [OutlineEntry]

    /// Total number of entries in this subtree, including this one.
    public var totalCount: Int { 1 + children.reduce(0) { $0 + $1.totalCount } }
}

/// A rectangle in PDF user space (points).
public struct Box: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(_ rect: CGRect) {
        x = Double(rect.origin.x)
        y = Double(rect.origin.y)
        width = Double(rect.size.width)
        height = Double(rect.size.height)
    }

    public var size: CGSize { CGSize(width: width, height: height) }
}

public struct PageInfo: Codable, Sendable, Equatable {
    /// 1-based page number.
    public var number: Int
    public var label: String?
    public var mediaBox: Box
    public var cropBox: Box
    public var rotation: Int
    public var characterCount: Int
    public var wordCount: Int
    public var text: String?
    public var annotations: [AnnotationInfo]

    /// Size of the visible page, taking the crop box and rotation into account.
    public var displaySize: CGSize {
        let size = cropBox.size
        return rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }
}

public struct AnnotationInfo: Codable, Sendable, Equatable {
    public var type: String
    public var bounds: Box
    public var contents: String?
    public var url: String?
    /// 1-based page number for internal links.
    public var destinationPage: Int?

    public var isLink: Bool { type.caseInsensitiveCompare("Link") == .orderedSame }
}

public struct FontInfo: Codable, Sendable, Equatable {
    /// Font name without the six-letter subset prefix.
    public var name: String
    /// The /BaseFont exactly as stored in the file.
    public var baseFont: String
    public var subtype: String
    public var encoding: String?
    public var isEmbedded: Bool
    public var isSubset: Bool
    /// 1-based page numbers that use the font.
    public var pages: [Int]
}

public struct ImageInfo: Codable, Sendable, Equatable {
    /// Resource name, e.g. "Im0".
    public var name: String
    public var width: Int
    public var height: Int
    public var bitsPerComponent: Int?
    public var colorSpace: String?
    public var filters: [String]
    public var isMask: Bool
    /// 1-based page numbers that draw the image.
    public var pages: [Int]
}

extension PDFReport {
    /// Pretty-printed JSON with ISO-8601 dates.
    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// The extracted text of all parsed pages (empty if the report was made without text).
    public func fullText(pageHeaders: Bool = false) -> String {
        PDFParser.joinPages(pages.map { ($0.number, $0.text ?? "") }, pageHeaders: pageHeaders)
    }
}
