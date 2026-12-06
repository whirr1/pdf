import AppKit
import PDFKit
import SwiftUI

/// Hosts the model's `PDFView`.
struct PDFKitView: NSViewRepresentable {
    let pdfView: PDFView

    func makeNSView(context: Context) -> PDFView { pdfView }

    func updateNSView(_ nsView: PDFView, context: Context) {}
}

/// Page thumbnails, kept in sync with the PDF view by PDFKit.
struct ThumbnailsView: NSViewRepresentable {
    let pdfView: PDFView

    func makeNSView(context: Context) -> PDFThumbnailView {
        let view = PDFThumbnailView()
        view.pdfView = pdfView
        view.thumbnailSize = CGSize(width: 150, height: 190)
        view.maximumNumberOfColumns = 1
        view.backgroundColor = .clear
        view.allowsDragging = false
        view.allowsMultipleSelection = false
        return view
    }

    func updateNSView(_ nsView: PDFThumbnailView, context: Context) {
        if nsView.pdfView !== pdfView { nsView.pdfView = pdfView }
    }
}

/// A fast, selectable, read-only text view for large amounts of text.
struct TextPreview: NSViewRepresentable {
    let text: String
    var monospaced = false

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.isRichText = false
            textView.drawsBackground = false
            textView.textContainerInset = NSSize(width: 10, height: 10)
            textView.textColor = .labelColor
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let font: NSFont = monospaced
            ? .monospacedSystemFont(ofSize: 11, weight: .regular)
            : .systemFont(ofSize: NSFont.systemFontSize)
        if textView.font != font { textView.font = font }
        if textView.string != text {
            textView.string = text
            textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
    }
}
