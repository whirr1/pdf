import PDFKit
import SwiftUI

/// Menu bar commands that act on the frontmost document window.
struct ViewerCommands: Commands {
    @FocusedObject private var model: DocumentModel?

    private var isReady: Bool { model?.isReady ?? false }

    var body: some Commands {
        CommandGroup(replacing: .printItem) {
            Button("Print…") { model?.printDocument() }
                .keyboardShortcut("p")
                .disabled(!isReady)
        }

        CommandGroup(after: .importExport) {
            Divider()
            Button("Export Text…") { model?.exportText() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!isReady)
            Button("Export Report as JSON…") { model?.exportReport() }
                .keyboardShortcut("j", modifiers: [.command, .shift])
                .disabled(!isReady)
            Button("Export Images…") { model?.exportImages() }
                .disabled(!isReady)
        }

        CommandGroup(replacing: .textEditing) {
            Button("Find…") { model?.beginSearch() }
                .keyboardShortcut("f")
                .disabled(!isReady)
            Button("Find Next") { model?.findNext() }
                .keyboardShortcut("g")
                .disabled(!isReady)
            Button("Find Previous") { model?.findPrevious() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(!isReady)
            Divider()
            Button("Copy All Text") { model?.copyAllText() }
                .keyboardShortcut("c", modifiers: [.command, .option, .shift])
                .disabled(!isReady)
        }

        CommandGroup(after: .toolbar) {
            Divider()
            Button("Actual Size") { model?.actualSize() }
                .keyboardShortcut("0")
                .disabled(!isReady)
            Button("Zoom to Fit") { model?.zoomToFit() }
                .keyboardShortcut("9")
                .disabled(!isReady)
            Button("Zoom In") { model?.zoomIn() }
                .keyboardShortcut("=")
                .disabled(!isReady)
            Button("Zoom Out") { model?.zoomOut() }
                .keyboardShortcut("-")
                .disabled(!isReady)
            Divider()
            Picker("Page Layout", selection: displayMode) {
                Text("Single Page").tag(PDFDisplayMode.singlePage)
                Text("Single Page Continuous").tag(PDFDisplayMode.singlePageContinuous)
                Text("Two Pages").tag(PDFDisplayMode.twoUp)
                Text("Two Pages Continuous").tag(PDFDisplayMode.twoUpContinuous)
            }
            .disabled(!isReady)
            Divider()
            Button("Rotate Left") { model?.rotateCurrentPage(by: -90) }
                .keyboardShortcut("l")
                .disabled(!isReady)
            Button("Rotate Right") { model?.rotateCurrentPage(by: 90) }
                .keyboardShortcut("r")
                .disabled(!isReady)
            Divider()
        }

        CommandMenu("Go") {
            Button("Previous Page") { model?.previousPage() }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(!(model?.canGoBack ?? false))
            Button("Next Page") { model?.nextPage() }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(!(model?.canGoForward ?? false))
            Divider()
            Button("First Page") { model?.firstPage() }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option, .shift])
                .disabled(!isReady)
            Button("Last Page") { model?.lastPage() }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option, .shift])
                .disabled(!isReady)
            Divider()
            Button("Go to Page…") { model?.requestGoToPage() }
                .keyboardShortcut("g", modifiers: [.command, .option])
                .disabled(!isReady)
        }
    }

    private var displayMode: Binding<PDFDisplayMode> {
        Binding(
            get: { model?.displayMode ?? .singlePageContinuous },
            set: { model?.displayMode = $0 }
        )
    }
}
