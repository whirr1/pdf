// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PDFViewer",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PDFViewer", targets: ["PDFViewer"]),
        .executable(name: "pdfparse", targets: ["pdfparse"]),
        .library(name: "PDFParserKit", targets: ["PDFParserKit"]),
    ],
    targets: [
        // Parsing engine shared by the app, the CLI and the tests.
        .target(
            name: "PDFParserKit",
            linkerSettings: [.linkedFramework("PDFKit")]
        ),
        // The SwiftUI viewer app. Bundle it with scripts/build-app.sh.
        .executableTarget(
            name: "PDFViewer",
            dependencies: ["PDFParserKit"]
        ),
        // Command-line parser: `pdfparse info file.pdf`, `pdfparse text file.pdf`, ...
        .executableTarget(
            name: "pdfparse",
            dependencies: ["PDFParserKit"]
        ),
        .testTarget(
            name: "PDFParserKitTests",
            dependencies: ["PDFParserKit"]
        ),
    ]
)
