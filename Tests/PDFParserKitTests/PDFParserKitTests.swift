import CoreGraphics
import ImageIO
import PDFKit
import XCTest
@testable import PDFParserKit

final class ParserTests: XCTestCase {
    func testMetadataAndPages() throws {
        let document = try PDFParser.openDocument(data: Fixtures.samplePDF())
        let report = PDFParser.parse(document)

        XCTAssertEqual(report.pageCount, 3)
        XCTAssertEqual(report.pages.count, 3)
        XCTAssertEqual(report.metadata.title, Fixtures.title)
        XCTAssertEqual(report.metadata.author, Fixtures.author)
        XCTAssertEqual(report.metadata.subject, "Parser tests")
        XCTAssertEqual(report.metadata.creator, "PDFParserKitTests")
        XCTAssertNotNil(report.metadata.creationDate)
        XCTAssertFalse(report.isEncrypted)
        XCTAssertTrue(report.permissions.printing)

        let first = report.pages[0]
        XCTAssertEqual(first.number, 1)
        XCTAssertEqual(first.mediaBox.width, 612, accuracy: 0.5)
        XCTAssertEqual(first.mediaBox.height, 792, accuracy: 0.5)
        XCTAssertEqual(first.rotation, 0)
        XCTAssertEqual(PaperSize.name(for: first.displaySize), "US Letter")
        XCTAssertEqual(first.wordCount, 4)
        XCTAssertTrue(first.text?.contains("Hello from page 1") ?? false, "Got: \(first.text ?? "nil")")

        XCTAssertEqual(report.statistics.wordCount, 12)
        XCTAssertTrue(report.statistics.pagesWithoutText.isEmpty)
    }

    func testTextExtraction() throws {
        let document = try PDFParser.openDocument(data: Fixtures.samplePDF())

        let all = PDFParser.text(of: document)
        for number in 1...3 {
            XCTAssertTrue(all.contains("Hello from page \(number)"), "Missing page \(number) in: \(all)")
        }

        let some = PDFParser.text(of: document, pageIndices: [1], pageHeaders: true)
        XCTAssertTrue(some.hasPrefix("=== Page 2 ==="))
        XCTAssertTrue(some.contains("Hello from page 2"))
        XCTAssertFalse(some.contains("Hello from page 1"))
    }

    func testPageSubsetAndOptions() throws {
        let document = try PDFParser.openDocument(data: Fixtures.samplePDF())
        let report = PDFParser.parse(document, options: ParseOptions(
            includeText: false,
            includeAnnotations: false,
            includeResources: false,
            pageIndices: [2, 0, 99]
        ))
        XCTAssertEqual(report.pages.map(\.number), [3, 1])
        XCTAssertNil(report.pages[0].text)
        XCTAssertGreaterThan(report.pages[0].characterCount, 0)
        XCTAssertTrue(report.fonts.isEmpty)
        XCTAssertTrue(report.images.isEmpty)
    }

    func testFontsAndImages() throws {
        let document = try PDFParser.openDocument(data: Fixtures.samplePDF())
        let report = PDFParser.parse(document)

        XCTAssertFalse(report.fonts.isEmpty, "Expected at least one font")
        XCTAssertTrue(report.fonts.contains { !$0.pages.isEmpty })

        XCTAssertEqual(report.images.count, 1, "Images: \(report.images)")
        let image = try XCTUnwrap(report.images.first)
        XCTAssertEqual(image.width, 8)
        XCTAssertEqual(image.height, 8)
        XCTAssertEqual(image.pages, [2])
        XCTAssertFalse(image.isMask)
    }

    func testImageExtraction() throws {
        let document = try PDFParser.openDocument(data: Fixtures.samplePDF())
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PDFParserKitTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let result = try ImageExtractor.extract(from: document, to: directory)
        XCTAssertEqual(result.written.count, 1, "Skipped: \(result.skipped)")

        let url = try XCTUnwrap(result.written.first)
        XCTAssertTrue(url.lastPathComponent.hasPrefix("page2-"))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 8)
        XCTAssertEqual(image.height, 8)
    }

    func testEncryptedDocument() throws {
        let data = try Fixtures.samplePDF(password: "secret")

        XCTAssertThrowsError(try PDFParser.openDocument(data: data)) { error in
            XCTAssertEqual(error as? PDFParserError, .passwordRequired)
        }
        XCTAssertThrowsError(try PDFParser.openDocument(data: data, password: "wrong")) { error in
            XCTAssertEqual(error as? PDFParserError, .incorrectPassword)
        }

        let document = try PDFParser.openDocument(data: data, password: "secret")
        XCTAssertTrue(document.isEncrypted)
        XCTAssertFalse(document.isLocked)
        let report = PDFParser.parse(document)
        XCTAssertTrue(report.isEncrypted)
        XCTAssertTrue(report.fullText().contains("Hello from page 3"))
    }

    func testUnreadableData() {
        XCTAssertThrowsError(try PDFParser.openDocument(data: Data("not a pdf".utf8))) { error in
            XCTAssertEqual(error as? PDFParserError, .unreadable)
        }
    }

    func testOutlineAndLinks() throws {
        let document = try XCTUnwrap(PDFDocument(data: Fixtures.samplePDF()))

        let root = PDFOutline()
        let chapter = PDFOutline()
        chapter.label = "Chapter Two"
        let secondPage = try XCTUnwrap(document.page(at: 1))
        chapter.destination = PDFDestination(page: secondPage, at: CGPoint(x: 0, y: 792))
        root.insertChild(chapter, at: 0)
        document.outlineRoot = root

        let firstPage = try XCTUnwrap(document.page(at: 0))
        let link = PDFAnnotation(bounds: CGRect(x: 72, y: 600, width: 200, height: 20), forType: .link, withProperties: nil)
        link.url = URL(string: "https://example.com/docs")
        firstPage.addAnnotation(link)

        let saved = try XCTUnwrap(document.dataRepresentation())
        let reloaded = try PDFParser.openDocument(data: saved)
        let report = PDFParser.parse(reloaded)

        XCTAssertEqual(report.outline.count, 1)
        XCTAssertEqual(report.outline.first?.title, "Chapter Two")
        XCTAssertEqual(report.outline.first?.page, 2)
        XCTAssertEqual(report.outline.first?.totalCount, 1)

        let links = report.pages[0].annotations.filter(\.isLink)
        XCTAssertEqual(links.count, 1, "Annotations: \(report.pages[0].annotations)")
        XCTAssertEqual(links.first?.url, "https://example.com/docs")
        XCTAssertEqual(report.statistics.linkCount, 1)
    }

    func testJSONRoundTrip() throws {
        let document = try PDFParser.openDocument(data: Fixtures.samplePDF())
        let report = PDFParser.parse(document, file: FileInfo(name: "sample.pdf", sizeBytes: 1234))
        let json = try report.jsonData()

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(PDFReport.self, from: json)
        XCTAssertEqual(decoded.pageCount, report.pageCount)
        XCTAssertEqual(decoded.metadata.title, Fixtures.title)
        XCTAssertEqual(decoded.file, FileInfo(name: "sample.pdf", sizeBytes: 1234))
        XCTAssertEqual(decoded.pages, report.pages)
        XCTAssertEqual(decoded.fonts, report.fonts)
        XCTAssertEqual(decoded.images, report.images)
    }

    func testWordCount() {
        XCTAssertEqual(PDFParser.wordCount(""), 0)
        XCTAssertEqual(PDFParser.wordCount("   "), 0)
        XCTAssertEqual(PDFParser.wordCount("Hello  world\nfoo\tbar "), 4)
    }
}

final class ObjectTreeTests: XCTestCase {
    func testCatalogAndPageNodes() throws {
        let document = try PDFParser.openDocument(data: Fixtures.samplePDF())
        let cgDocument = try XCTUnwrap(document.documentRef)
        let tree = PDFObjectTree(document: cgDocument)

        let catalog = try XCTUnwrap(tree.roots.first)
        XCTAssertEqual(catalog.key, "Catalog")
        XCTAssertEqual(catalog.kind, .dictionary)
        let catalogChildren = try XCTUnwrap(catalog.children)
        XCTAssertEqual(catalogChildren.first?.key, "Type")
        XCTAssertEqual(catalogChildren.first?.value, "/Catalog")
        XCTAssertTrue(catalogChildren.contains { $0.key == "Pages" })

        let page = try XCTUnwrap(tree.pageNode(number: 1))
        let pageChildren = try XCTUnwrap(page.children)
        XCTAssertEqual(pageChildren.first?.value, "/Page")
        XCTAssertTrue(pageChildren.contains { $0.key == "Contents" })

        // MediaBox is either on the page or inherited from the root of the page tree.
        let pagesRoot = try XCTUnwrap(catalogChildren.first(where: { $0.key == "Pages" }))
        let mediaBox = try XCTUnwrap(
            pageChildren.first(where: { $0.key == "MediaBox" })
                ?? pagesRoot.children?.first(where: { $0.key == "MediaBox" })
        )
        XCTAssertEqual(mediaBox.kind, .array)
        XCTAssertEqual(mediaBox.value, "[0 0 612 792]")

        // The page's parent is a back-reference and must not be expandable.
        let parent = try XCTUnwrap(pageChildren.first { $0.key == "Parent" })
        XCTAssertTrue(parent.isBackReference)
        XCTAssertNil(parent.children)

        // Nodes are registered so the UI can look them up by id.
        XCTAssertTrue(tree.node(for: mediaBox.id) === mediaBox)
    }

    func testStreamPreview() throws {
        let document = try PDFParser.openDocument(data: Fixtures.samplePDF())
        let tree = PDFObjectTree(document: try XCTUnwrap(document.documentRef))
        let page = try XCTUnwrap(tree.pageNode(number: 1))
        let contents = try XCTUnwrap(page.children?.first { $0.key == "Contents" })

        // /Contents is either a stream or an array of streams.
        let stream: PDFObjectNode
        if contents.isStream {
            stream = contents
        } else {
            stream = try XCTUnwrap(contents.children?.first { $0.isStream })
        }
        let preview = try XCTUnwrap(stream.streamContent())
        guard case .text(let text) = preview.body else {
            return XCTFail("Expected a text preview of the content stream, got \(preview.body)")
        }
        XCTAssertTrue(text.contains("BT") || text.contains("Tj") || text.contains("TJ"), text)
    }

    func testHexDump() {
        let dump = PDFObjectNode.hexDump(Data([0x25, 0x50, 0x44, 0x46, 0x00, 0xFF]))
        XCTAssertEqual(dump, "00000000  25 50 44 46 00 ff" + String(repeating: " ", count: 47 - 17) + "  |%PDF..|")
    }
}

final class UtilityTests: XCTestCase {
    func testPageRangeParsing() throws {
        XCTAssertEqual(try PageRange.parse("1-3,5", pageCount: 10), [0, 1, 2, 4])
        XCTAssertEqual(try PageRange.parse("8-", pageCount: 10), [7, 8, 9])
        XCTAssertEqual(try PageRange.parse("-2", pageCount: 10), [0, 1])
        XCTAssertEqual(try PageRange.parse(" 3 , 1 , 3 ", pageCount: 10), [0, 2])
        XCTAssertEqual(try PageRange.parse("9-20", pageCount: 10), [8, 9])

        XCTAssertThrowsError(try PageRange.parse("0", pageCount: 10))
        XCTAssertThrowsError(try PageRange.parse("11", pageCount: 10))
        XCTAssertThrowsError(try PageRange.parse("abc", pageCount: 10))
        XCTAssertThrowsError(try PageRange.parse("5-2", pageCount: 10))
        XCTAssertThrowsError(try PageRange.parse(",", pageCount: 10))
    }

    func testPageRangeFormatting() {
        XCTAssertEqual(PageRange.format([1, 2, 3, 5]), "1–3, 5")
        XCTAssertEqual(PageRange.format([7]), "7")
        XCTAssertEqual(PageRange.format([4, 2, 3, 3, 9, 10]), "2–4, 9–10")
        XCTAssertEqual(PageRange.format([]), "")
    }

    func testPaperSizes() {
        XCTAssertEqual(PaperSize.name(for: CGSize(width: 612, height: 792)), "US Letter")
        XCTAssertEqual(PaperSize.name(for: CGSize(width: 595, height: 842)), "A4")
        XCTAssertEqual(PaperSize.name(for: CGSize(width: 842, height: 595)), "A4 (landscape)")
        XCTAssertNil(PaperSize.name(for: CGSize(width: 500, height: 500)))
    }

    func testSubsetPrefix() {
        XCTAssertTrue(ResourceScanner.splitSubsetPrefix("ABCDEF+Helvetica") == ("Helvetica", true))
        XCTAssertTrue(ResourceScanner.splitSubsetPrefix("Helvetica") == ("Helvetica", false))
        XCTAssertTrue(ResourceScanner.splitSubsetPrefix("abcdef+Helvetica") == ("abcdef+Helvetica", false))
    }
}
