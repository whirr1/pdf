import Foundation
import PDFKit

public enum PDFParserError: LocalizedError, Equatable {
    case unreadable
    case passwordRequired
    case incorrectPassword

    public var errorDescription: String? {
        switch self {
        case .unreadable:
            return "The file could not be opened as a PDF document."
        case .passwordRequired:
            return "This document is password protected. Supply a password to open it."
        case .incorrectPassword:
            return "The password is incorrect."
        }
    }
}

public struct ParseOptions: Sendable {
    /// Include each page's extracted text in the report.
    public var includeText: Bool
    /// Include annotations (links, comments, form widgets, ...).
    public var includeAnnotations: Bool
    /// Scan page resources for fonts and images.
    public var includeResources: Bool
    /// Zero-based indices of the pages to parse; `nil` parses every page.
    public var pageIndices: [Int]?

    public init(
        includeText: Bool = true,
        includeAnnotations: Bool = true,
        includeResources: Bool = true,
        pageIndices: [Int]? = nil
    ) {
        self.includeText = includeText
        self.includeAnnotations = includeAnnotations
        self.includeResources = includeResources
        self.pageIndices = pageIndices
    }
}

/// Extracts metadata, text, structure and resources from PDF documents.
public enum PDFParser {
    // MARK: Opening

    public static func openDocument(at url: URL, password: String? = nil) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw PDFParserError.unreadable }
        try unlock(document, password: password)
        return document
    }

    public static func openDocument(data: Data, password: String? = nil) throws -> PDFDocument {
        guard let document = PDFDocument(data: data) else { throw PDFParserError.unreadable }
        try unlock(document, password: password)
        return document
    }

    /// Unlocks an encrypted document. Documents that are not locked are left alone.
    public static func unlock(_ document: PDFDocument, password: String?) throws {
        guard document.isLocked else { return }
        guard let password, !password.isEmpty else { throw PDFParserError.passwordRequired }
        guard document.unlock(withPassword: password) else { throw PDFParserError.incorrectPassword }
    }

    // MARK: Full report

    public static func parse(
        _ document: PDFDocument,
        file: FileInfo? = nil,
        options: ParseOptions = ParseOptions()
    ) -> PDFReport {
        let indices = validIndices(options.pageIndices, in: document)

        var pages: [PageInfo] = []
        pages.reserveCapacity(indices.count)
        for index in indices {
            guard let page = document.page(at: index) else { continue }
            pages.append(pageInfo(
                page,
                number: index + 1,
                document: document,
                includeText: options.includeText,
                includeAnnotations: options.includeAnnotations
            ))
        }

        var fonts: [FontInfo] = []
        var images: [ImageInfo] = []
        if options.includeResources && !document.isLocked {
            let resources = ResourceScanner.scan(document: document, pageIndices: indices)
            fonts = resources.fonts
            images = resources.images
        }

        let statistics = Statistics(
            characterCount: pages.reduce(0) { $0 + $1.characterCount },
            wordCount: pages.reduce(0) { $0 + $1.wordCount },
            annotationCount: pages.reduce(0) { $0 + $1.annotations.count },
            linkCount: pages.reduce(0) { $0 + $1.annotations.filter(\.isLink).count },
            pagesWithoutText: pages.filter { $0.characterCount == 0 }.map(\.number)
        )

        return PDFReport(
            file: file,
            pdfVersion: version(of: document),
            pageCount: document.pageCount,
            isEncrypted: document.isEncrypted,
            isLocked: document.isLocked,
            permissions: permissions(of: document),
            metadata: metadata(of: document),
            statistics: statistics,
            outline: outline(of: document),
            pages: pages,
            fonts: fonts,
            images: images
        )
    }

    // MARK: Document-level information

    public static func version(of document: PDFDocument) -> String {
        "\(document.majorVersion).\(document.minorVersion)"
    }

    public static func metadata(of document: PDFDocument) -> Metadata {
        let attributes = document.documentAttributes ?? [:]

        func value(_ key: PDFDocumentAttribute) -> Any? {
            attributes[key] ?? attributes[key.rawValue]
        }

        func string(_ key: PDFDocumentAttribute) -> String? {
            guard let raw = value(key) as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        var keywords: [String] = []
        if let list = value(.keywordsAttribute) as? [Any] {
            keywords = list.compactMap { $0 as? String }
        } else if let joined = value(.keywordsAttribute) as? String {
            keywords = joined.split(whereSeparator: { $0 == "," || $0 == ";" }).map(String.init)
        }
        keywords = keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return Metadata(
            title: string(.titleAttribute),
            author: string(.authorAttribute),
            subject: string(.subjectAttribute),
            keywords: keywords,
            creator: string(.creatorAttribute),
            producer: string(.producerAttribute),
            creationDate: value(.creationDateAttribute) as? Date,
            modificationDate: value(.modificationDateAttribute) as? Date
        )
    }

    public static func permissions(of document: PDFDocument) -> Permissions {
        Permissions(
            printing: document.allowsPrinting,
            copying: document.allowsCopying,
            documentChanges: document.allowsDocumentChanges,
            documentAssembly: document.allowsDocumentAssembly,
            commenting: document.allowsCommenting,
            formFieldEntry: document.allowsFormFieldEntry,
            contentAccessibility: document.allowsContentAccessibility
        )
    }

    public static func outline(of document: PDFDocument) -> [OutlineEntry] {
        guard let root = document.outlineRoot else { return [] }
        return outlineEntries(of: root, document: document, depth: 0)
    }

    private static func outlineEntries(of node: PDFOutline, document: PDFDocument, depth: Int) -> [OutlineEntry] {
        guard depth < 64 else { return [] }
        var entries: [OutlineEntry] = []
        for index in 0..<node.numberOfChildren {
            guard let child = node.child(at: index) else { continue }
            let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
            entries.append(OutlineEntry(
                title: child.label ?? "Untitled",
                page: destination?.page.flatMap { pageNumber(of: $0, in: document) },
                children: outlineEntries(of: child, document: document, depth: depth + 1)
            ))
        }
        return entries
    }

    // MARK: Pages

    public static func pageInfo(
        _ page: PDFPage,
        number: Int,
        document: PDFDocument,
        includeText: Bool = true,
        includeAnnotations: Bool = true
    ) -> PageInfo {
        let text = page.string ?? ""
        let annotations = includeAnnotations
            ? page.annotations.map { annotationInfo($0, document: document) }
            : []
        return PageInfo(
            number: number,
            label: page.label,
            mediaBox: Box(page.bounds(for: .mediaBox)),
            cropBox: Box(page.bounds(for: .cropBox)),
            rotation: page.rotation,
            characterCount: text.count,
            wordCount: wordCount(text),
            text: includeText ? text : nil,
            annotations: annotations
        )
    }

    public static func annotationInfo(_ annotation: PDFAnnotation, document: PDFDocument) -> AnnotationInfo {
        var url = annotation.url
        var destination = annotation.destination
        if let action = annotation.action as? PDFActionURL, url == nil {
            url = action.url
        }
        if let action = annotation.action as? PDFActionGoTo, destination == nil {
            destination = action.destination
        }

        var type = annotation.type ?? "Unknown"
        if type.hasPrefix("/") { type.removeFirst() }

        let contents = annotation.contents?.trimmingCharacters(in: .whitespacesAndNewlines)
        return AnnotationInfo(
            type: type,
            bounds: Box(annotation.bounds),
            contents: (contents?.isEmpty ?? true) ? nil : contents,
            url: url?.absoluteString,
            destinationPage: destination?.page.flatMap { pageNumber(of: $0, in: document) }
        )
    }

    // MARK: Text

    /// Extracts the text of the given pages (all pages by default).
    public static func text(of document: PDFDocument, pageIndices: [Int]? = nil, pageHeaders: Bool = false) -> String {
        let indices = validIndices(pageIndices, in: document)
        let pages = indices.map { ($0 + 1, document.page(at: $0)?.string ?? "") }
        return joinPages(pages, pageHeaders: pageHeaders)
    }

    static func joinPages(_ pages: [(Int, String)], pageHeaders: Bool) -> String {
        if pageHeaders {
            return pages.map { "=== Page \($0.0) ===\n\($0.1)" }.joined(separator: "\n\n")
        }
        return pages.map { $0.1 }.joined(separator: "\n\n")
    }

    private static let wordSeparators = CharacterSet.whitespacesAndNewlines

    /// Counts runs of non-whitespace characters.
    public static func wordCount(_ text: String) -> Int {
        var count = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            if wordSeparators.contains(scalar) {
                inWord = false
            } else if !inWord {
                inWord = true
                count += 1
            }
        }
        return count
    }

    // MARK: Helpers

    static func validIndices(_ indices: [Int]?, in document: PDFDocument) -> [Int] {
        let count = document.pageCount
        guard let indices else { return Array(0..<count) }
        return indices.filter { $0 >= 0 && $0 < count }
    }

    static func pageNumber(of page: PDFPage, in document: PDFDocument) -> Int? {
        let index = document.index(for: page)
        guard index != NSNotFound, index >= 0, index < document.pageCount else { return nil }
        return index + 1
    }
}
