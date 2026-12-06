import PDFKit
import SwiftUI

struct SidebarView: View {
    @ObservedObject var model: DocumentModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Sidebar", selection: $model.sidebarMode) {
                ForEach(SidebarMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)

            Divider()

            switch model.sidebarMode {
            case .thumbnails:
                ThumbnailsView(pdfView: model.pdfView)
            case .outline:
                OutlineSidebar(model: model)
            case .search:
                SearchSidebar(model: model)
            }
        }
    }
}

struct OutlineSidebar: View {
    @ObservedObject var model: DocumentModel

    var body: some View {
        if model.outline.isEmpty {
            ContentUnavailableView(
                "No Outline",
                systemImage: "list.bullet.indent",
                description: Text("This document has no table of contents.")
            )
        } else {
            List(model.outline, children: \.children) { node in
                Button {
                    model.go(to: node)
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(node.title)
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        if let pageIndex = node.pageIndex {
                            Text("\(pageIndex + 1)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(node.title)
            }
            .listStyle(.sidebar)
        }
    }
}

struct SearchSidebar: View {
    @ObservedObject var model: DocumentModel
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                TextField("Search", text: $model.searchText, prompt: Text("Search document"))
                    .textFieldStyle(.roundedBorder)
                    .focused($isFieldFocused)
                    .onSubmit { model.performSearch() }
                    .onExitCommand {
                        model.searchText = ""
                        model.clearSearch()
                    }
                Toggle(isOn: $model.matchCase) {
                    Text("Aa")
                }
                .toggleStyle(.button)
                .help("Match Case")
            }
            .padding(8)

            if model.hasSearched {
                Text(resultSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }

            Divider()

            if model.searchResults.isEmpty {
                if model.hasSearched {
                    ContentUnavailableView.search(text: model.searchText)
                } else {
                    ContentUnavailableView(
                        "Search",
                        systemImage: "magnifyingglass",
                        description: Text("Type a word or phrase and press Return.")
                    )
                }
            } else {
                List(model.searchResults, selection: selection) { result in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Page \(result.pageLabel)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(result.snippet)
                            .lineLimit(3)
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.sidebar)
            }
        }
        .onAppear { isFieldFocused = true }
        .onChange(of: model.searchFocusRequest) {
            isFieldFocused = true
        }
        .onChange(of: model.matchCase) {
            if model.hasSearched { model.performSearch() }
        }
    }

    private var resultSummary: String {
        switch model.searchResults.count {
        case 0: return "No matches"
        case 1: return "1 match"
        default: return "\(model.searchResults.count) matches"
        }
    }

    private var selection: Binding<Int?> {
        Binding(
            get: { model.selectedResultID },
            set: { id in
                if let id { model.select(resultID: id) }
            }
        )
    }
}
