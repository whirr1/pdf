import AppKit
import Combine
import PDFKit
import PDFParserKit
import SwiftUI
import UniformTypeIdentifiers

struct AlertMessage: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

struct SearchResult: Identifiable {
    let id: Int
    let selection: PDFSelection
    let pageIndex: Int
    let pageLabel: String
    let snippet: AttributedString
}

struct OutlineNode: Identifiable {
    let id = UUID()
    let title: String
    let destination: PDFDestination?
    let pageIndex: Int?
    let children: [OutlineNode]?
}

enum SidebarMode: String, CaseIterable, Identifiable {
    case thumbnails, outline, search

    var id: Self { self }

    var title: String {
        switch self {
        case .thumbnails: return "Pages"
        case .outline: return "Outline"
        case .search: return "Search"
        }
    }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case document, page, text, resources, structure

    var id: Self { self }

    var title: String {
        switch self {
        case .document: return "Document"
        case .page: return "Page"
        case .text: return "Text"
        case .resources: return "Fonts & Images"
        case .structure: return "Structure"
        }
    }

    var systemImage: String {
        switch self {
        case .document: return "info.circle"
        case .page: return "doc"
        case .text: return "text.alignleft"
        case .resources: return "textformat"
        case .structure: return "curlybraces"
        }
    }
}

/// State and actions for one open PDF window.
@MainActor
final class DocumentModel: ObservableObject {
    let pdfView: PDFView
    let fileURL: URL?
    let fileData: Data
    let displayName: String

    // Document
    @Published private(set) var document: PDFDocument? = nil
    @Published private(set) var loadError: String? = nil
    @Published private(set) var needsPassword = false
    @Published var passwordError: String? = nil

    // Viewer state
    @Published private(set) var pageCount = 0
    @Published private(set) var currentPageIndex = 0
    @Published private(set) var scaleFactor: CGFloat = 1
    @Published private(set) var pageRevision = 0
    @Published var displayMode: PDFDisplayMode = .singlePageContinuous {
        didSet {
            if pdfView.displayMode != displayMode { pdfView.displayMode = displayMode }
        }
    }
    @Published var displaysAsBook = false {
        didSet { pdfView.displaysAsBook = displaysAsBook }
    }

    // Structure
    @Published private(set) var outline: [OutlineNode] = []
    @Published private(set) var objectTree: PDFObjectTree? = nil

    // Panels
    @Published var sidebarMode: SidebarMode = .thumbnails
    @Published var inspectorTab: InspectorTab = .document
    @Published var showInspector = true

    // Search
    @Published var searchText = ""
    @Published var matchCase = false
    @Published private(set) var searchResults: [SearchResult] = []
    @Published private(set) var hasSearched = false
    @Published private(set) var selectedResultID: Int? = nil
    @Published private(set) var searchFocusRequest = 0

    // Go to page
    @Published var showGoToPage = false
    @Published var goToPageText = ""

    // Analysis (runs in the background on a private copy of the document)
    @Published private(set) var report: PDFReport? = nil
    @Published private(set) var fullText: String? = nil
    @Published private(set) var isAnalyzing = false
    @Published private(set) var analysisError: String? = nil

    @Published private(set) var isExportingImages = false
    @Published var alert: AlertMessage? = nil

    private var password: String?
    private var cancellables = Set<AnyCancellable>()

    init(data: Data, fileURL: URL?) {
        self.pdfView = PDFView()
        self.fileData = data
        self.fileURL = fileURL
        self.displayName = fileURL?.lastPathComponent ?? "Untitled.pdf"

        configurePDFView()

        guard let document = PDFDocument(data: data) else {
            loadError = "The file is damaged or isn’t a PDF document."
            return
        }
        self.document = document
        if document.isLocked {
            needsPassword = true
        } else {
            attach(document)
        }
    }

    var baseFileName: String {
        (displayName as NSString).deletingPathExtension
    }

    var isReady: Bool { document != nil && !needsPassword }

    var canGoBack: Bool { isReady && currentPageIndex > 0 }

    var canGoForward: Bool { isReady && currentPageIndex < pageCount - 1 }

    var zoomPercentage: String { "\(Int((scaleFactor * 100).rounded()))%" }

    var currentPage: PDFPage? { document?.page(at: currentPageIndex) }

    // MARK: Setup

    private func configurePDFView() {
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = .underPageBackgroundColor
    }

    private func attach(_ document: PDFDocument) {
        needsPassword = false
        pdfView.document = document
        pageCount = document.pageCount
        outline = Self.buildOutline(document)
        objectTree = document.documentRef.map { PDFObjectTree(document: $0) }
        observePDFView()
        syncFromView()
        startAnalysis()
    }

    private func observePDFView() {
        cancellables.removeAll()
        let names: [Notification.Name] = [.PDFViewPageChanged, .PDFViewScaleChanged, .PDFViewDisplayModeChanged]
        for name in names {
            NotificationCenter.default.publisher(for: name, object: pdfView)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.syncFromView() }
                .store(in: &cancellables)
        }
    }

    private func syncFromView() {
        if let document, let page = pdfView.currentPage {
            let index = document.index(for: page)
            if index != NSNotFound, index != currentPageIndex { currentPageIndex = index }
        }
        if scaleFactor != pdfView.scaleFactor { scaleFactor = pdfView.scaleFactor }
        if displayMode != pdfView.displayMode { displayMode = pdfView.displayMode }
    }

    private static func buildOutline(_ document: PDFDocument) -> [OutlineNode] {
        guard let root = document.outlineRoot else { return [] }
        return outlineChildren(of: root, document: document, depth: 0)
    }

    private static func outlineChildren(of node: PDFOutline, document: PDFDocument, depth: Int) -> [OutlineNode] {
        guard depth < 64 else { return [] }
        var result: [OutlineNode] = []
        for index in 0..<node.numberOfChildren {
            guard let child = node.child(at: index) else { continue }
            let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
            var pageIndex: Int?
            if let page = destination?.page {
                let found = document.index(for: page)
                if found != NSNotFound { pageIndex = found }
            }
            let children = outlineChildren(of: child, document: document, depth: depth + 1)
            result.append(OutlineNode(
                title: child.label ?? "Untitled",
                destination: destination,
                pageIndex: pageIndex,
                children: children.isEmpty ? nil : children
            ))
        }
        return result
    }

    // MARK: Password

    func unlock(with password: String) {
        guard let document else { return }
        if document.unlock(withPassword: password) {
            self.password = password
            passwordError = nil
            attach(document)
        } else {
            passwordError = "Incorrect password. Try again."
        }
    }

    // MARK: Analysis

    private func startAnalysis() {
        isAnalyzing = true
        analysisError = nil
        let data = fileData
        let password = self.password
        let file = FileInfo(name: displayName, path: fileURL?.path, sizeBytes: data.count)

        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome = Result { () throws -> PDFReport in
                let document = try PDFParser.openDocument(data: data, password: password)
                return PDFParser.parse(document, file: file)
            }
            let text = (try? outcome.get())?.fullText(pageHeaders: true)
            await self?.finishAnalysis(outcome, fullText: text)
        }
    }

    private func finishAnalysis(_ outcome: Result<PDFReport, Error>, fullText: String?) {
        isAnalyzing = false
        switch outcome {
        case .success(let report):
            self.report = report
            self.fullText = fullText
        case .failure(let error):
            analysisError = error.localizedDescription
        }
    }

    // MARK: Navigation

    func goToPage(index: Int) {
        guard let page = document?.page(at: index) else { return }
        pdfView.go(to: page)
    }

    /// Accepts a page number ("12") or a page label ("iv"). Returns false if nothing matched.
    @discardableResult
    func goToPage(input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let document, !trimmed.isEmpty else { return false }
        if let number = Int(trimmed), number >= 1, number <= document.pageCount {
            goToPage(index: number - 1)
            return true
        }
        for index in 0..<document.pageCount where document.page(at: index)?.label == trimmed {
            goToPage(index: index)
            return true
        }
        return false
    }

    func requestGoToPage() {
        guard isReady else { return }
        goToPageText = ""
        showGoToPage = true
    }

    func submitGoToPage() {
        if !goToPage(input: goToPageText) { NSSound.beep() }
    }

    func go(to node: OutlineNode) {
        if let destination = node.destination, destination.page != nil {
            pdfView.go(to: destination)
        } else if let index = node.pageIndex {
            goToPage(index: index)
        }
    }

    func nextPage() { pdfView.goToNextPage(nil) }
    func previousPage() { pdfView.goToPreviousPage(nil) }
    func firstPage() { pdfView.goToFirstPage(nil) }
    func lastPage() { pdfView.goToLastPage(nil) }

    // MARK: Zoom, layout, rotation

    func zoomIn() { pdfView.zoomIn(nil) }
    func zoomOut() { pdfView.zoomOut(nil) }

    func setZoom(_ scale: CGFloat) {
        pdfView.autoScales = false
        pdfView.scaleFactor = scale
    }

    func actualSize() { setZoom(1) }

    func zoomToFit() { pdfView.autoScales = true }

    func rotateCurrentPage(by degrees: Int) {
        guard let page = pdfView.currentPage else { return }
        page.rotation = ((page.rotation + degrees) % 360 + 360) % 360
        pdfView.layoutDocumentView()
        pageRevision += 1
    }

    // MARK: Search

    func beginSearch() {
        guard isReady else { return }
        sidebarMode = .search
        searchFocusRequest += 1
    }

    func performSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let document, !query.isEmpty else {
            clearSearch()
            return
        }

        var options: NSString.CompareOptions = [.diacriticInsensitive]
        if !matchCase { options.insert(.caseInsensitive) }

        let selections = document.findString(query, withOptions: options)
        for selection in selections {
            selection.color = .findHighlightColor
        }

        searchResults = selections.enumerated().map { index, selection in
            let page = selection.pages.first
            let pageIndex = page.map { document.index(for: $0) } ?? 0
            return SearchResult(
                id: index,
                selection: selection,
                pageIndex: pageIndex,
                pageLabel: page?.label ?? "\(pageIndex + 1)",
                snippet: Self.snippet(for: selection, query: query, options: options)
            )
        }
        hasSearched = true
        sidebarMode = .search
        pdfView.highlightedSelections = selections.isEmpty ? nil : selections
        selectedResultID = nil
        if let first = searchResults.first { select(first) }
    }

    func clearSearch() {
        searchResults = []
        hasSearched = false
        selectedResultID = nil
        pdfView.highlightedSelections = nil
        pdfView.clearSelection()
    }

    func select(resultID: Int) {
        guard let result = searchResults.first(where: { $0.id == resultID }) else { return }
        select(result)
    }

    func select(_ result: SearchResult) {
        selectedResultID = result.id
        pdfView.setCurrentSelection(result.selection, animate: true)
        pdfView.go(to: result.selection)
    }

    func findNext() { stepResult(by: 1) }
    func findPrevious() { stepResult(by: -1) }

    private func stepResult(by step: Int) {
        guard !searchResults.isEmpty else {
            beginSearch()
            return
        }
        let count = searchResults.count
        let current = selectedResultID.flatMap { id in searchResults.firstIndex { $0.id == id } }
        let next = current.map { (($0 + step) % count + count) % count } ?? (step > 0 ? 0 : count - 1)
        select(searchResults[next])
    }

    private static func snippet(for selection: PDFSelection, query: String, options: NSString.CompareOptions) -> AttributedString {
        var text = selection.string ?? query
        if let context = selection.copy() as? PDFSelection {
            context.extendForLineBoundaries()
            if let line = context.string, !line.isEmpty { text = line }
        }
        text = text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)

        if text.count > 140, let match = text.range(of: query, options: options) {
            let start = text.index(match.lowerBound, offsetBy: -50, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(start, offsetBy: 140, limitedBy: text.endIndex) ?? text.endIndex
            let prefix = start > text.startIndex ? "…" : ""
            let suffix = end < text.endIndex ? "…" : ""
            text = prefix + String(text[start..<end]) + suffix
        }

        var attributed = AttributedString(text)
        if let range = attributed.range(of: query, options: options) {
            attributed[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return attributed
    }

    // MARK: Export & print

    func copyAllText() {
        guard let document else { return }
        let text = fullText ?? PDFParser.text(of: document, pageHeaders: true)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func exportText() {
        guard let document else { return }
        let panel = NSSavePanel()
        panel.title = "Export Text"
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = baseFileName + ".txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let text = fullText ?? PDFParser.text(of: document, pageHeaders: true)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            alert = AlertMessage(title: "Couldn’t Export Text", message: error.localizedDescription)
        }
    }

    func exportReport() {
        guard let document else { return }
        let panel = NSSavePanel()
        panel.title = "Export Report"
        panel.message = "Metadata, outline, fonts, images and the text of every page, as JSON."
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = baseFileName + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let file = FileInfo(name: displayName, path: fileURL?.path, sizeBytes: fileData.count)
        let report = self.report ?? PDFParser.parse(document, file: file)
        do {
            try report.jsonData().write(to: url, options: .atomic)
        } catch {
            alert = AlertMessage(title: "Couldn’t Export Report", message: error.localizedDescription)
        }
    }

    func exportImages() {
        guard isReady, !isExportingImages else { return }
        let panel = NSOpenPanel()
        panel.title = "Export Images"
        panel.message = "Choose a folder. The images are saved into a new subfolder."
        panel.prompt = "Export"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let parent = panel.url else { return }

        let folder = parent.appendingPathComponent(baseFileName + " Images", isDirectory: true)
        let data = fileData
        let password = self.password
        isExportingImages = true

        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome = Result { () throws -> ImageExtractionResult in
                let document = try PDFParser.openDocument(data: data, password: password)
                return try ImageExtractor.extract(from: document, to: folder)
            }
            await self?.finishImageExport(outcome)
        }
    }

    private func finishImageExport(_ outcome: Result<ImageExtractionResult, Error>) {
        isExportingImages = false
        switch outcome {
        case .success(let result) where result.written.isEmpty:
            let detail = result.skipped.isEmpty
                ? "This document doesn’t contain any embedded images."
                : "None of the images use an encoding that can be exported:\n" + result.skipped.prefix(5).joined(separator: "\n")
            alert = AlertMessage(title: "No Images Exported", message: detail)
        case .success(let result):
            NSWorkspace.shared.activateFileViewerSelecting(result.written)
            if !result.skipped.isEmpty {
                alert = AlertMessage(
                    title: "Exported \(result.written.count) Images",
                    message: "\(result.skipped.count) image(s) were skipped:\n" + result.skipped.prefix(5).joined(separator: "\n")
                )
            }
        case .failure(let error):
            alert = AlertMessage(title: "Couldn’t Export Images", message: error.localizedDescription)
        }
    }

    func printDocument() {
        guard let document, isReady else { return }
        guard document.allowsPrinting else {
            alert = AlertMessage(title: "Printing Not Allowed", message: "The author of this document has disabled printing.")
            return
        }
        pdfView.print(with: NSPrintInfo.shared, autoRotate: true)
    }

    func revealInFinder() {
        guard let fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }
}
