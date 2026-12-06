import AppKit
import SwiftUI

@main
struct PDFViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        DocumentGroup(viewing: PDFFileDocument.self) { file in
            DocumentWindow(document: file.document, fileURL: file.fileURL)
        }
        .defaultSize(width: 1240, height: 840)
        .commands {
            SidebarCommands()
            InspectorCommands()
            ViewerCommands()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Launched as a bare executable (e.g. `swift run`) rather than from the
        // .app bundle: make sure we still get a Dock icon and a menu bar.
        if Bundle.main.bundleURL.pathExtension != "app" {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
    }
}
