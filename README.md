# PDF Viewer for Mac

A native macOS PDF viewer and parser, built with SwiftUI and PDFKit. It has three parts:

- **PDF Viewer.app**: a document-based Mac app for reading PDFs and looking inside them.
- **`pdfparse`**: a command-line tool that prints the same information as text or JSON.
- **PDFParserKit**: the Swift library that the app and the CLI share.

![PDF Viewer showing page thumbnails, the document and the Document inspector](docs/screenshot.jpg)

## Features

**Viewing**
- Open PDFs from File ▸ Open, Open Recent, Finder ("Open With"), or by dragging onto the Dock icon. Each document gets its own window and tabs work.
- Sidebar with page thumbnails, the table of contents (outline), and full-text search. Search results show the matching line, and every match is highlighted in the page.
- Zoom in and out, zoom presets, actual size, zoom to fit.
- Single page, continuous, two-page and book layouts.
- Rotate pages, jump to a page by number or label (⌥⌘G), print (⌘P).
- Opens password-protected PDFs after you enter the password.

**Parsing (the inspector on the right, ⌥⌘I)**
- **Document**: file size, PDF version, page count, title, author, subject, keywords, creator, producer, creation and modification dates, encryption, permissions, word, link and annotation counts.
- **Page**: label, rotation, size in points, inches and millimetres with the paper name (A4, US Letter, …), crop box, word and character counts, annotations by type, and clickable links.
- **Text**: the extracted text of the current page or the whole document. You can copy it or export it.
- **Fonts & Images**: every font (type, encoding, embedded or not, subset or not, pages used on) and every embedded image (pixel size, color space, bit depth, compression filters, pages).
- **Structure**: a browser for the raw PDF object tree (catalog, info dictionary, current page). Select a stream to see its decoded contents as text, a hex dump, or an image.

**Exporting**
- Export the text (⌘⇧E), a full JSON report (⌘⇧J), or all embedded images. JPEG and JPEG 2000 images are saved as-is. Other images are decoded and saved as PNG, or TIFF for CMYK.

## Requirements

- macOS 14 Sonoma or later
- Xcode 15 or later, or the matching Command Line Tools (Swift 5.9+)

## Build and run

```sh
git clone https://github.com/whirr1/pdf.git
cd pdf
./scripts/build-app.sh            # builds build/PDF Viewer.app and build/pdfparse
open "build/PDF Viewer.app"
```

Script options:

| Option | Effect |
| --- | --- |
| `--install` | Also copy the app to `/Applications` (or `~/Applications` if `/Applications` isn't writable) |
| `--universal` | Build for both Apple silicon and Intel |
| `--debug` | Debug build |

To make PDF Viewer the default app for PDFs, select a PDF in Finder and choose File ▸ Get Info ▸ Open with ▸ PDF Viewer ▸ Change All….

The app is ad-hoc signed and not notarized. That's fine when you build it on your own Mac. If you download the zip from the CI build instead, macOS blocks the first launch. Either allow it under System Settings ▸ Privacy & Security ▸ "Open Anyway", or run:

```sh
xattr -dr com.apple.quarantine "PDF Viewer.app"
```

### Working in Xcode

Run `open Package.swift`. Xcode can edit and build the targets and run the tests. Use `scripts/build-app.sh` to run the app: the window system needs the `Info.plist` that the script puts in the app bundle, which declares the PDF document type.

## Command-line tool

```text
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
```

Examples:

```sh
build/pdfparse report.pdf                        # summary
build/pdfparse text --pages 2-4 report.pdf       # text of pages 2–4
build/pdfparse json --no-text -o out.json report.pdf
build/pdfparse images --extract ./images report.pdf
```

To use it from anywhere, run `ln -s "$PWD/build/pdfparse" /usr/local/bin/pdfparse`. You can also run it without building the app: `swift run pdfparse info file.pdf`.

## Using PDFParserKit

```swift
import PDFParserKit

let document = try PDFParser.openDocument(at: url, password: nil)
let report = PDFParser.parse(document)           // PDFReport (Codable)
print(report.metadata.title ?? "Untitled", report.pageCount)
print(report.fonts.map(\.name))
let json = try report.jsonData()
let text = PDFParser.text(of: document, pageHeaders: true)
let images = try ImageExtractor.extract(from: document, to: folderURL)
```

## Project layout

```text
Package.swift
Sources/
  PDFParserKit/     parsing engine: metadata, text, pages, outline, fonts, images, object tree
  PDFViewer/        SwiftUI app: document window, sidebar, inspector, menu commands
  pdfparse/         command-line tool
Tests/PDFParserKitTests/   unit tests (they generate their own PDFs)
Support/Info.plist         app bundle metadata, including the PDF document type
scripts/build-app.sh       builds and bundles the app
.github/workflows/build.yml  CI: tests, universal build, CLI smoke test, zipped app artifact
```

## Tests

```sh
swift test
```
