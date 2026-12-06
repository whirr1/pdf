import Foundation
import PDFKit
import PDFParserKit

// pdfparse — inspect PDF files from the command line.

let toolVersion = "1.0.0"

let usage = """
USAGE: pdfparse [command] [options] <file.pdf>

COMMANDS:
  info        Document summary: metadata, security, page size, counts (default)
  text        Extract plain text
  json        Full machine-readable report (metadata, pages, text, outline, fonts, images)
  pages       Per-page table: size, rotation, characters, words, annotations
  outline     Table of contents (bookmarks)
  fonts       Fonts used, with type, encoding and embedding
  images      Embedded images; add --extract <dir> to save them
  links       Link annotations (web links and internal page links)

OPTIONS:
  -p, --password <pw>    Password for encrypted documents
      --pages <range>    Only these pages, e.g. 1-3,7,10-
  -o, --output <path>    Write output to a file instead of stdout
      --extract <dir>    (images) Save images into <dir>
      --page-headers     (text) Put a "=== Page N ===" header before each page
      --no-text          (json) Leave page text out of the report
      --no-resources     (info, json) Skip the font and image scan
  -h, --help             Show this help
      --version          Show the version

EXAMPLES:
  pdfparse report.pdf
  pdfparse text --pages 2-4 report.pdf > pages.txt
  pdfparse json --no-text -o report.json report.pdf
  pdfparse images --extract ./images report.pdf
"""

struct CLIError: Error {
    let message: String
    var exitCode: Int32 = 1
}

struct Arguments {
    var command = "info"
    var file = ""
    var password: String?
    var pages: String?
    var output: String?
    var extractDirectory: String?
    var includeText = true
    var includeResources = true
    var pageHeaders = false
}

let commands: Set<String> = ["info", "text", "json", "pages", "outline", "fonts", "images", "links"]

func parseArguments(_ raw: [String]) throws -> Arguments {
    var arguments = Arguments()
    var positional: [String] = []
    var index = 0

    func nextValue(for flag: String) throws -> String {
        index += 1
        guard index < raw.count else {
            throw CLIError(message: "Missing value for \(flag).", exitCode: 2)
        }
        return raw[index]
    }

    while index < raw.count {
        let argument = raw[index]
        switch argument {
        case "-h", "--help":
            print(usage)
            exit(0)
        case "--version":
            print(toolVersion)
            exit(0)
        case "-p", "--password":
            arguments.password = try nextValue(for: argument)
        case "--pages":
            arguments.pages = try nextValue(for: argument)
        case "-o", "--output":
            arguments.output = try nextValue(for: argument)
        case "--extract":
            arguments.extractDirectory = try nextValue(for: argument)
        case "--page-headers":
            arguments.pageHeaders = true
        case "--no-text":
            arguments.includeText = false
        case "--no-resources":
            arguments.includeResources = false
        default:
            if argument.hasPrefix("-") && argument.count > 1 {
                throw CLIError(message: "Unknown option \(argument). Run 'pdfparse --help' for usage.", exitCode: 2)
            }
            positional.append(argument)
        }
        index += 1
    }

    if positional.count > 1, commands.contains(positional[0]) {
        arguments.command = positional.removeFirst()
    }
    guard positional.count == 1 else {
        let message = positional.isEmpty ? "No PDF file given." : "Expected exactly one PDF file."
        throw CLIError(message: message + " Run 'pdfparse --help' for usage.", exitCode: 2)
    }
    arguments.file = positional[0]
    return arguments
}

// MARK: Output helpers

final class Output {
    private(set) var text = ""

    func line(_ string: String = "") {
        text += string
        text += "\n"
    }

    func table(_ header: [String], _ rows: [[String]]) {
        let all = [header] + rows
        let widths = header.indices.map { column in
            all.map { column < $0.count ? $0[column].count : 0 }.max() ?? 0
        }
        func format(_ row: [String]) -> String {
            row.enumerated().map { column, cell in
                column == row.count - 1 ? cell : cell.padding(toLength: widths[column], withPad: " ", startingAt: 0)
            }
            .joined(separator: "  ")
        }
        line(format(header))
        line(widths.map { String(repeating: "-", count: $0) }.joined(separator: "  "))
        rows.forEach { line(format($0)) }
    }
}

func write(_ data: Data, to path: String?) throws {
    if let path {
        try data.write(to: URL(fileURLWithPath: (path as NSString).expandingTildeInPath), options: .atomic)
    } else {
        FileHandle.standardOutput.write(data)
    }
}

let byteFormatter: ByteCountFormatter = {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    return formatter
}()

let dateFormatter = ISO8601DateFormatter()

func pagesLabel(_ pages: [Int]) -> String {
    PageRange.format(pages)
}

// MARK: Commands

func runInfo(_ report: PDFReport, scannedResources: Bool, out: Output) {
    let metadata = report.metadata
    var rows: [(String, String)] = []

    if let file = report.file {
        rows.append(("File", file.name))
        if let size = file.sizeBytes {
            rows.append(("File size", byteFormatter.string(fromByteCount: Int64(size))))
        }
    }
    rows.append(("PDF version", report.pdfVersion))
    rows.append(("Pages", "\(report.pageCount)"))
    if let first = report.pages.first {
        rows.append(("Page size", PaperSize.summary(first.displaySize)))
    }
    rows.append(("Title", metadata.title ?? "-"))
    rows.append(("Author", metadata.author ?? "-"))
    rows.append(("Subject", metadata.subject ?? "-"))
    rows.append(("Keywords", metadata.keywords.isEmpty ? "-" : metadata.keywords.joined(separator: ", ")))
    rows.append(("Creator", metadata.creator ?? "-"))
    rows.append(("Producer", metadata.producer ?? "-"))
    rows.append(("Created", metadata.creationDate.map(dateFormatter.string(from:)) ?? "-"))
    rows.append(("Modified", metadata.modificationDate.map(dateFormatter.string(from:)) ?? "-"))
    rows.append(("Encrypted", report.isEncrypted ? "yes" : "no"))

    let denied = report.permissions.items.filter { !$0.allowed }.map(\.name)
    rows.append(("Restrictions", denied.isEmpty ? "none" : denied.joined(separator: ", ")))

    let outlineCount = report.outline.reduce(0) { $0 + $1.totalCount }
    rows.append(("Outline", outlineCount == 0 ? "none" : "\(outlineCount) entries"))

    let statistics = report.statistics
    rows.append(("Text", "\(statistics.characterCount) characters, \(statistics.wordCount) words"))
    if !statistics.pagesWithoutText.isEmpty {
        rows.append(("No text on", "pages " + pagesLabel(statistics.pagesWithoutText)))
    }
    rows.append(("Annotations", "\(statistics.annotationCount) (\(statistics.linkCount) links)"))
    if scannedResources {
        let embedded = report.fonts.filter(\.isEmbedded).count
        rows.append(("Fonts", "\(report.fonts.count) (\(embedded) embedded)"))
        rows.append(("Images", "\(report.images.count)"))
    }

    let width = rows.map { $0.0.count }.max() ?? 0
    for (label, value) in rows {
        out.line((label + ":").padding(toLength: width + 1, withPad: " ", startingAt: 0) + "  " + value)
    }
}

func runPages(_ report: PDFReport, out: Output) {
    let rows = report.pages.map { page -> [String] in
        let size = page.displaySize
        return [
            "\(page.number)",
            page.label ?? "",
            PaperSize.format(size, unit: .points),
            PaperSize.name(for: size) ?? "",
            "\(page.rotation)°",
            "\(page.characterCount)",
            "\(page.wordCount)",
            "\(page.annotations.count)",
        ]
    }
    out.table(["Page", "Label", "Size", "Paper", "Rotation", "Chars", "Words", "Annots"], rows)
}

func runOutline(_ report: PDFReport, out: Output) {
    guard !report.outline.isEmpty else {
        out.line("This document has no outline.")
        return
    }
    func printEntries(_ entries: [OutlineEntry], depth: Int) {
        for entry in entries {
            let indent = String(repeating: "  ", count: depth)
            let page = entry.page.map { "  (p. \($0))" } ?? ""
            out.line(indent + entry.title + page)
            printEntries(entry.children, depth: depth + 1)
        }
    }
    printEntries(report.outline, depth: 0)
}

func runFonts(_ report: PDFReport, out: Output) {
    guard !report.fonts.isEmpty else {
        out.line("No fonts found.")
        return
    }
    let rows = report.fonts.map { font in
        [
            font.name,
            font.subtype,
            font.encoding ?? "",
            font.isEmbedded ? "yes" : "no",
            font.isSubset ? "yes" : "no",
            pagesLabel(font.pages),
        ]
    }
    out.table(["Name", "Type", "Encoding", "Embedded", "Subset", "Pages"], rows)
}

func runImages(_ report: PDFReport, document: PDFDocument, arguments: Arguments, indices: [Int]?, out: Output) throws {
    if report.images.isEmpty {
        out.line("No images found.")
    } else {
        let rows = report.images.map { image in
            [
                image.name,
                "\(image.width) × \(image.height)",
                image.colorSpace ?? "",
                image.bitsPerComponent.map { "\($0)" } ?? "",
                image.filters.joined(separator: ", "),
                pagesLabel(image.pages),
            ]
        }
        out.table(["Name", "Pixels", "Color space", "BPC", "Filters", "Pages"], rows)
    }

    guard let directory = arguments.extractDirectory else { return }
    let url = URL(fileURLWithPath: (directory as NSString).expandingTildeInPath, isDirectory: true)
    let result = try ImageExtractor.extract(from: document, pageIndices: indices, to: url)
    out.line()
    out.line("Extracted \(result.written.count) image(s) to \(url.path)")
    for file in result.written {
        out.line("  " + file.lastPathComponent)
    }
    for reason in result.skipped {
        out.line("  skipped " + reason)
    }
}

func runLinks(_ report: PDFReport, out: Output) {
    var rows: [[String]] = []
    for page in report.pages {
        for link in page.annotations where link.isLink {
            let target: String
            if let url = link.url {
                target = url
            } else if let destination = link.destinationPage {
                target = "→ page \(destination)"
            } else {
                target = "(no target)"
            }
            rows.append(["\(page.number)", target])
        }
    }
    if rows.isEmpty {
        out.line("No links found.")
    } else {
        out.table(["Page", "Target"], rows)
    }
}

// MARK: Main

func run() throws {
    let rawArguments = Array(CommandLine.arguments.dropFirst())
    if rawArguments.isEmpty {
        print(usage)
        exit(2)
    }

    let arguments = try parseArguments(rawArguments)
    let path = (arguments.file as NSString).expandingTildeInPath
    let url = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: url.path) else {
        throw CLIError(message: "No such file: \(arguments.file)")
    }

    let document = try PDFParser.openDocument(at: url, password: arguments.password)
    let indices = try arguments.pages.map { try PageRange.parse($0, pageCount: document.pageCount) }
    let file = FileInfo(url: url)
    let out = Output()

    func report(text: Bool = false, annotations: Bool = true, resources: Bool = false) -> PDFReport {
        PDFParser.parse(document, file: file, options: ParseOptions(
            includeText: text,
            includeAnnotations: annotations,
            includeResources: resources,
            pageIndices: indices
        ))
    }

    switch arguments.command {
    case "info":
        runInfo(report(resources: arguments.includeResources), scannedResources: arguments.includeResources, out: out)
    case "text":
        let text = PDFParser.text(of: document, pageIndices: indices, pageHeaders: arguments.pageHeaders)
        try write(Data((text + "\n").utf8), to: arguments.output)
        return
    case "json":
        let data = try report(text: arguments.includeText, resources: arguments.includeResources).jsonData()
        try write(data + Data("\n".utf8), to: arguments.output)
        return
    case "pages":
        runPages(report(), out: out)
    case "outline":
        runOutline(report(annotations: false), out: out)
    case "fonts":
        runFonts(report(annotations: false, resources: true), out: out)
    case "images":
        try runImages(report(annotations: false, resources: true), document: document, arguments: arguments, indices: indices, out: out)
    case "links":
        runLinks(report(), out: out)
    default:
        throw CLIError(message: "Unknown command \(arguments.command).", exitCode: 2)
    }

    try write(Data(out.text.utf8), to: arguments.output)
}

do {
    try run()
} catch let error as CLIError {
    FileHandle.standardError.write(Data("pdfparse: \(error.message)\n".utf8))
    exit(error.exitCode)
} catch {
    let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    FileHandle.standardError.write(Data("pdfparse: \(message)\n".utf8))
    exit(1)
}
