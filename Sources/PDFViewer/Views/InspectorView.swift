import AppKit
import PDFKit
import PDFParserKit
import SwiftUI

struct InspectorView: View {
    @ObservedObject var model: DocumentModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $model.inspectorTab) {
                ForEach(InspectorTab.allCases) { tab in
                    Image(systemName: tab.systemImage)
                        .accessibilityLabel(Text(tab.title))
                        .help(tab.title)
                        .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.top, 8)

            Text(model.inspectorTab.title)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)

            Divider()

            Group {
                switch model.inspectorTab {
                case .document:
                    DocumentInfoView(model: model)
                case .page:
                    PageInfoView(model: model)
                case .text:
                    TextInspectorView(model: model)
                case .resources:
                    ResourcesView(model: model)
                case .structure:
                    StructureView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Shared rows

struct InfoRow: View {
    let label: String
    let value: String?

    init(_ label: String, _ value: String?) {
        self.label = label
        self.value = value
    }

    var body: some View {
        LabeledContent(label) {
            if let value, !value.isEmpty {
                Text(value)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.trailing)
            } else {
                Text("—")
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

struct Pill: View {
    let text: String
    var tint: Color = .secondary

    init(_ text: String, tint: Color = .secondary) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(tint)
            .background(tint.opacity(0.15), in: Capsule())
    }
}

func pagesDescription(_ pages: [Int]) -> String {
    pages.count == 1 ? "Page \(pages[0])" : "Pages \(PageRange.format(pages))"
}

private func formatted(_ date: Date?) -> String? {
    date?.formatted(date: .abbreviated, time: .shortened)
}

// MARK: - Document

struct DocumentInfoView: View {
    @ObservedObject var model: DocumentModel

    var body: some View {
        if let document = model.document {
            let metadata = PDFParser.metadata(of: document)
            let permissions = PDFParser.permissions(of: document)

            Form {
                Section("File") {
                    InfoRow("Name", model.displayName)
                    InfoRow("Size", ByteCountFormatter.string(fromByteCount: Int64(model.fileData.count), countStyle: .file))
                    InfoRow("PDF Version", PDFParser.version(of: document))
                    InfoRow("Pages", "\(document.pageCount)")
                    if let first = document.page(at: 0) {
                        InfoRow("Page Size", PaperSize.name(for: first.bounds(for: .cropBox).size)
                            ?? PaperSize.format(first.bounds(for: .cropBox).size, unit: .points))
                    }
                    if model.fileURL != nil {
                        LabeledContent("Location") {
                            Button("Show in Finder") { model.revealInFinder() }
                                .buttonStyle(.link)
                        }
                    }
                }

                Section("Metadata") {
                    InfoRow("Title", metadata.title)
                    InfoRow("Author", metadata.author)
                    InfoRow("Subject", metadata.subject)
                    InfoRow("Keywords", metadata.keywords.isEmpty ? nil : metadata.keywords.joined(separator: ", "))
                    InfoRow("Creator", metadata.creator)
                    InfoRow("Producer", metadata.producer)
                    InfoRow("Created", formatted(metadata.creationDate))
                    InfoRow("Modified", formatted(metadata.modificationDate))
                }

                Section("Security") {
                    InfoRow("Encrypted", document.isEncrypted ? "Yes" : "No")
                    ForEach(permissions.items) { item in
                        LabeledContent(item.name) {
                            Image(systemName: item.allowed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(item.allowed ? Color.green : Color.red)
                                .accessibilityLabel(Text(item.allowed ? "Allowed" : "Not allowed"))
                        }
                    }
                }

                Section("Contents") {
                    if let report = model.report {
                        let statistics = report.statistics
                        InfoRow("Words", statistics.wordCount.formatted())
                        InfoRow("Characters", statistics.characterCount.formatted())
                        InfoRow("Outline Entries", report.outline.reduce(0) { $0 + $1.totalCount }.formatted())
                        InfoRow("Annotations", statistics.annotationCount.formatted())
                        InfoRow("Links", statistics.linkCount.formatted())
                        InfoRow("Fonts", report.fonts.count.formatted())
                        InfoRow("Images", report.images.count.formatted())
                        if !statistics.pagesWithoutText.isEmpty {
                            InfoRow("Pages Without Text", PageRange.format(statistics.pagesWithoutText))
                        }
                    } else if let error = model.analysisError {
                        Text(error).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Analyzing…").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

// MARK: - Page

struct PageInfoView: View {
    @ObservedObject var model: DocumentModel

    var body: some View {
        if let document = model.document, let page = model.currentPage {
            let info = PDFParser.pageInfo(
                page,
                number: model.currentPageIndex + 1,
                document: document,
                includeText: false
            )
            let size = info.displaySize
            let links = info.annotations.filter(\.isLink)
            let annotationCounts = Dictionary(grouping: info.annotations, by: \.type)
                .map { AnnotationCount(type: $0.key, count: $0.value.count) }
                .sorted { $0.type < $1.type }

            Form {
                Section("Page") {
                    InfoRow("Number", "\(info.number) of \(document.pageCount)")
                    InfoRow("Label", info.label)
                    InfoRow("Rotation", "\(info.rotation)°")
                }

                Section("Size") {
                    InfoRow("Paper", PaperSize.name(for: size) ?? "Custom")
                    InfoRow("Points", PaperSize.format(size, unit: .points))
                    InfoRow("Inches", PaperSize.format(size, unit: .inches))
                    InfoRow("Millimeters", PaperSize.format(size, unit: .millimeters))
                    if info.cropBox != info.mediaBox {
                        InfoRow("Media Box", PaperSize.format(info.mediaBox.size, unit: .points))
                    }
                }

                Section("Text") {
                    InfoRow("Words", info.wordCount.formatted())
                    InfoRow("Characters", info.characterCount.formatted())
                    if info.characterCount == 0 {
                        Text("No extractable text — this page may be a scanned image.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Annotations") {
                    if annotationCounts.isEmpty {
                        Text("None").foregroundStyle(.secondary)
                    } else {
                        ForEach(annotationCounts) { item in
                            InfoRow(item.type, "\(item.count)")
                        }
                    }
                }

                if !links.isEmpty {
                    Section("Links") {
                        ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                            LinkRow(link: link, model: model)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("No Page", systemImage: "doc")
        }
    }
}

private struct AnnotationCount: Identifiable {
    let type: String
    let count: Int
    var id: String { type }
}

private struct LinkRow: View {
    let link: AnnotationInfo
    let model: DocumentModel

    var body: some View {
        if let string = link.url, let url = URL(string: string) {
            Link(destination: url) {
                Text(string)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .help(string)
        } else if let page = link.destinationPage {
            Button("Go to page \(page)") { model.goToPage(index: page - 1) }
                .buttonStyle(.link)
        } else {
            Text("Link without a target").foregroundStyle(.secondary)
        }
    }
}

// MARK: - Text

private enum TextScope: String, CaseIterable, Identifiable {
    case page = "Current Page"
    case document = "Whole Document"

    var id: Self { self }
}

struct TextInspectorView: View {
    @ObservedObject var model: DocumentModel
    @State private var scope: TextScope = .page

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Scope", selection: $scope) {
                    ForEach(TextScope.allCases) { scope in
                        Text(scope.rawValue).tag(scope)
                    }
                }
                .labelsHidden()
                .fixedSize()

                Spacer()

                Button {
                    if let text { model.copyText(text) }
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .help("Copy Text")
                .disabled(text?.isEmpty ?? true)

                Button {
                    model.exportText()
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .help("Export All Text…")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if let text {
                if text.allSatisfy({ $0.isWhitespace || $0.isNewline }) || text.isEmpty {
                    ContentUnavailableView(
                        "No Text",
                        systemImage: "text.magnifyingglass",
                        description: Text(scope == .page
                            ? "This page has no extractable text. It may be a scanned image."
                            : "This document has no extractable text.")
                    )
                } else {
                    TextPreview(text: text)
                }
            } else {
                ProgressView("Extracting text…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var text: String? {
        switch scope {
        case .page:
            return model.currentPage?.string ?? ""
        case .document:
            return model.fullText
        }
    }
}

// MARK: - Fonts & images

struct ResourcesView: View {
    @ObservedObject var model: DocumentModel

    var body: some View {
        if let report = model.report {
            VStack(spacing: 0) {
                List {
                    Section("Fonts (\(report.fonts.count))") {
                        if report.fonts.isEmpty {
                            Text("No fonts").foregroundStyle(.secondary)
                        }
                        ForEach(Array(report.fonts.enumerated()), id: \.offset) { _, font in
                            FontRow(info: font)
                        }
                    }
                    Section("Images (\(report.images.count))") {
                        if report.images.isEmpty {
                            Text("No images").foregroundStyle(.secondary)
                        }
                        ForEach(Array(report.images.enumerated()), id: \.offset) { _, image in
                            ImageRow(image: image) {
                                if let page = image.pages.first { model.goToPage(index: page - 1) }
                            }
                        }
                    }
                }

                Divider()

                HStack(spacing: 8) {
                    if model.isExportingImages {
                        ProgressView().controlSize(.small)
                        Text("Exporting…").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Export Images…") { model.exportImages() }
                        .disabled(report.images.isEmpty || model.isExportingImages)
                }
                .padding(10)
            }
        } else if let error = model.analysisError {
            ContentUnavailableView(
                "Analysis Failed",
                systemImage: "exclamationmark.triangle",
                description: Text(error)
            )
        } else {
            ProgressView("Analyzing document…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct FontRow: View {
    let info: PDFParserKit.FontInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(info.name)
                .fontWeight(.medium)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(info.baseFont)
            HStack(spacing: 4) {
                Pill(info.subtype)
                Pill(info.isEmbedded ? "Embedded" : "Not embedded", tint: info.isEmbedded ? .green : .orange)
                if info.isSubset { Pill("Subset", tint: .blue) }
            }
            HStack(spacing: 6) {
                if let encoding = info.encoding { Text(encoding) }
                Text(pagesDescription(info.pages))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct ImageRow: View {
    let image: PDFParserKit.ImageInfo
    let reveal: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(image.name).fontWeight(.medium)
                    Text("\(image.width) × \(image.height) px")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                HStack(spacing: 4) {
                    if let colorSpace = image.colorSpace { Pill(colorSpace) }
                    if let bits = image.bitsPerComponent { Pill("\(bits)-bit") }
                    ForEach(image.filters, id: \.self) { filter in
                        Pill(filter, tint: .blue)
                    }
                }
                Text(pagesDescription(image.pages))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button(action: reveal) {
                Image(systemName: "arrow.right.circle")
            }
            .buttonStyle(.borderless)
            .help("Go to page")
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Structure (raw object browser)

struct StructureView: View {
    @ObservedObject var model: DocumentModel
    @State private var selection: ObjectIdentifier? = nil

    var body: some View {
        if let tree = model.objectTree {
            VSplitView {
                List(roots(of: tree), children: \.children, selection: $selection) { node in
                    ObjectRow(node: node)
                }
                .frame(minHeight: 180)

                StreamPreviewPane(node: selection.flatMap { tree.node(for: $0) })
                    .frame(minHeight: 140)
            }
        } else {
            ContentUnavailableView(
                "Structure Unavailable",
                systemImage: "curlybraces",
                description: Text("The document’s object tree can’t be read.")
            )
        }
    }

    private func roots(of tree: PDFObjectTree) -> [PDFObjectNode] {
        var roots: [PDFObjectNode] = []
        if let page = tree.pageNode(number: model.currentPageIndex + 1) {
            roots.append(page)
        }
        roots.append(contentsOf: tree.roots)
        return roots
    }
}

private struct ObjectRow: View {
    let node: PDFObjectNode

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: node.kind.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(node.key)
                .fontWeight(.medium)
            Text(node.value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.system(.callout, design: .monospaced))
        .help("\(node.key): \(node.value)")
    }
}

private struct StreamPreviewPane: View {
    let node: PDFObjectNode?
    @State private var content: PDFObjectNode.StreamContent? = nil

    var body: some View {
        VStack(spacing: 0) {
            if let node, node.isStream {
                if let content {
                    preview(content)
                    Divider()
                    HStack {
                        Text(summary(content))
                        Spacer()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Text("Select a stream to see its decoded contents.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: node?.id) {
            content = nil
            content = node?.streamContent()
        }
    }

    @ViewBuilder
    private func preview(_ content: PDFObjectNode.StreamContent) -> some View {
        switch content.body {
        case .text(let text):
            TextPreview(text: text, monospaced: true)
        case .hexDump(let dump):
            TextPreview(text: dump, monospaced: true)
        case .image(let image):
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(image.width < 256 ? .none : .medium)
                .aspectRatio(contentMode: .fit)
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func summary(_ content: PDFObjectNode.StreamContent) -> String {
        var parts = [content.encoding, ByteCountFormatter.string(fromByteCount: Int64(content.byteCount), countStyle: .file)]
        if case .image(let image) = content.body {
            parts.append("\(image.width) × \(image.height) px")
        }
        if content.isTruncated { parts.append("preview truncated") }
        return parts.joined(separator: " · ")
    }
}

extension PDFObjectNode.Kind {
    var symbol: String {
        switch self {
        case .dictionary: return "curlybraces"
        case .array: return "list.number"
        case .stream: return "doc.zipper"
        case .name: return "tag"
        case .string: return "textformat.abc"
        case .integer, .real: return "number"
        case .boolean: return "switch.2"
        case .null: return "circle.dashed"
        }
    }
}
