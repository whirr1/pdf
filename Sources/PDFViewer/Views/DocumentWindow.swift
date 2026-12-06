import PDFKit
import SwiftUI

/// Root view of a document window.
struct DocumentWindow: View {
    @StateObject private var model: DocumentModel

    init(document: PDFFileDocument, fileURL: URL?) {
        _model = StateObject(wrappedValue: DocumentModel(data: document.data, fileURL: fileURL))
    }

    var body: some View {
        Group {
            if let error = model.loadError {
                ContentUnavailableView(
                    "Can’t Open “\(model.displayName)”",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            } else if model.needsPassword {
                PasswordPrompt(model: model)
            } else {
                ViewerView(model: model)
            }
        }
        .frame(minWidth: 760, minHeight: 480)
        .focusedSceneObject(model)
        .alert(
            model.alert?.title ?? "",
            isPresented: alertBinding,
            presenting: model.alert
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { model.alert != nil },
            set: { if !$0 { model.alert = nil } }
        )
    }
}

/// Sidebar | PDF | Inspector.
struct ViewerView: View {
    @ObservedObject var model: DocumentModel

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 170, ideal: 210, max: 360)
        } detail: {
            PDFKitView(pdfView: model.pdfView)
                .inspector(isPresented: $model.showInspector) {
                    InspectorView(model: model)
                        .inspectorColumnWidth(min: 260, ideal: 320, max: 560)
                }
        }
        .navigationSubtitle(subtitle)
        .toolbar { toolbarContent }
        .alert("Go to Page", isPresented: $model.showGoToPage) {
            TextField("Page", text: $model.goToPageText)
            Button("Go") { model.submitGoToPage() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a page number (1–\(model.pageCount)) or a page label.")
        }
    }

    private var subtitle: String {
        guard model.pageCount > 0 else { return "" }
        return "Page \(model.currentPageIndex + 1) of \(model.pageCount)"
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            ControlGroup {
                Button {
                    model.previousPage()
                } label: {
                    Label("Previous Page", systemImage: "chevron.up")
                }
                .disabled(!model.canGoBack)
                .help("Previous Page")

                Button {
                    model.nextPage()
                } label: {
                    Label("Next Page", systemImage: "chevron.down")
                }
                .disabled(!model.canGoForward)
                .help("Next Page")
            }

            PageField(model: model)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            ControlGroup {
                Button {
                    model.zoomOut()
                } label: {
                    Label("Zoom Out", systemImage: "minus.magnifyingglass")
                }
                .help("Zoom Out")

                Button {
                    model.zoomIn()
                } label: {
                    Label("Zoom In", systemImage: "plus.magnifyingglass")
                }
                .help("Zoom In")
            }

            Menu {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0], id: \.self) { scale in
                    Button {
                        model.setZoom(CGFloat(scale))
                    } label: {
                        Text(verbatim: "\(Int(scale * 100))%")
                    }
                }
                Divider()
                Button("Actual Size") { model.actualSize() }
                Button("Zoom to Fit") { model.zoomToFit() }
            } label: {
                Text(verbatim: model.zoomPercentage)
                    .monospacedDigit()
            }
            .help("Zoom")

            Menu {
                Picker("Layout", selection: $model.displayMode) {
                    Text("Single Page").tag(PDFDisplayMode.singlePage)
                    Text("Single Page Continuous").tag(PDFDisplayMode.singlePageContinuous)
                    Text("Two Pages").tag(PDFDisplayMode.twoUp)
                    Text("Two Pages Continuous").tag(PDFDisplayMode.twoUpContinuous)
                }
                .pickerStyle(.inline)
                Toggle("Book Layout (Cover Page)", isOn: $model.displaysAsBook)
            } label: {
                Label("Layout", systemImage: "rectangle.split.2x1")
            }
            .help("Page Layout")

            Menu {
                Button("Rotate Left") { model.rotateCurrentPage(by: -90) }
                Button("Rotate Right") { model.rotateCurrentPage(by: 90) }
            } label: {
                Label("Rotate", systemImage: "rotate.right")
            }
            .help("Rotate Page")

            Menu {
                Button("Export Text…") { model.exportText() }
                Button("Export Report as JSON…") { model.exportReport() }
                Button("Export Images…") { model.exportImages() }
                Divider()
                Button("Copy All Text") { model.copyAllText() }
                Divider()
                Button("Print…") { model.printDocument() }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .help("Export")

            Button {
                model.showInspector.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
            .help(model.showInspector ? "Hide Inspector" : "Show Inspector")
        }
    }
}

/// "[ 12 ] of 340" page field in the toolbar.
struct PageField: View {
    @ObservedObject var model: DocumentModel
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            TextField("Page", text: $text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 48)
                .focused($isFocused)
                .onSubmit {
                    if !model.goToPage(input: text) { NSSound.beep() }
                    isFocused = false
                    text = "\(model.currentPageIndex + 1)"
                }
            Text("of \(model.pageCount)")
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
        }
        .help("Current page — type a number or label and press Return")
        .onAppear { text = "\(model.currentPageIndex + 1)" }
        .onChange(of: model.currentPageIndex) { _, newValue in
            if !isFocused { text = "\(newValue + 1)" }
        }
    }
}

struct PasswordPrompt: View {
    @ObservedObject var model: DocumentModel
    @State private var password = ""

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.doc")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(.secondary)
            Text("“\(model.displayName)” is password protected")
                .font(.title3.weight(.semibold))
            Text("Enter the password to open this document.")
                .foregroundStyle(.secondary)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
                .onSubmit(unlock)
            if let error = model.passwordError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            Button("Unlock", action: unlock)
                .keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func unlock() {
        guard !password.isEmpty else { return }
        model.unlock(with: password)
    }
}
