import CoreGraphics
import CoreText
import Foundation

enum FixtureError: Error {
    case cannotCreateContext
}

/// Builds small PDFs in memory so the tests don't depend on files on disk.
enum Fixtures {
    static let title = "Sample Title"
    static let author = "Test Author"

    /// A US Letter document with "Hello from page N" on every page and a small
    /// 8×8 RGB image on page 2.
    static func samplePDF(pageCount: Int = 3, password: String? = nil) throws -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else {
            throw FixtureError.cannotCreateContext
        }

        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        var info: [CFString: Any] = [
            kCGPDFContextTitle: title,
            kCGPDFContextAuthor: author,
            kCGPDFContextSubject: "Parser tests",
            kCGPDFContextCreator: "PDFParserKitTests",
            kCGPDFContextKeywords: "alpha, beta",
        ]
        if let password {
            info[kCGPDFContextUserPassword] = password
            info[kCGPDFContextOwnerPassword] = password + "-owner"
        }

        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, info as CFDictionary) else {
            throw FixtureError.cannotCreateContext
        }

        for number in 1...pageCount {
            context.beginPDFPage(nil)
            draw("Hello from page \(number)", at: CGPoint(x: 72, y: 700), in: context)
            if number == 2, let image = makeImage() {
                context.draw(image, in: CGRect(x: 72, y: 400, width: 64, height: 64))
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    static func draw(_ text: String, at point: CGPoint, in context: CGContext) {
        let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        context.textPosition = point
        CTLineDraw(line, context)
    }

    static func makeImage() -> CGImage? {
        guard let context = CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return context.makeImage()
    }
}
