import FieldNotesCore
import SwiftUI

/// Shows the file before it leaves the app.
struct ExportView: View {
    let store: FieldNotesStore
    @State private var format = ExportFormat.markdown
    @State private var output = Output()
    @Environment(\.locale) private var locale

    /// A long journal has more lines than a preview can use.
    private static let previewLines = 120

    struct Request: Equatable {
        let format: ExportFormat
        let revision: Int
        let locale: Locale
    }

    struct Output {
        private var request: Request?
        private var journal: ExportedJournal?

        func payload(for selection: Request) -> ExportedJournal? {
            request == selection ? journal : nil
        }

        mutating func finish(_ result: ExportedJournal?, for request: Request, current: Request) {
            guard !Task.isCancelled, request == current else { return }
            self.request = request
            journal = result
        }
    }

    private var selection: Request { Request(format: format, revision: store.revision, locale: locale) }

    var body: some View {
        let request = selection
        let exported = output.payload(for: request)
        List {
            Section {
                Picker(localized("Format"), selection: $format) {
                    Text("Markdown").tag(ExportFormat.markdown)
                    Text("JSON").tag(ExportFormat.json)
                }
                .pickerStyle(.segmented)
                if let exported {
                    LabeledContent(localized("Entries"), value: "\(exported.entryCount)")
                    LabeledContent(localized("Size"), value: Int64(exported.text.utf8.count).formatted(.byteCount(style: .file).locale(locale)))
                    ShareLink(item: exported.text, subject: Text(request.format.fileName)) {
                        Label(localized("Share the journal"), systemImage: "square.and.arrow.up")
                    }
                }
            } footer: {
                Text(localized("The export has all entries, also archived ones. Photos stay in the app."))
            }
            Section(localized("Preview")) {
                if let exported {
                    Text(preview(exported.text))
                        .font(.caption)
                        .fontDesign(.monospaced)
                        .textSelection(.enabled)
                } else {
                    ProgressView()
                }
            }
        }
        .groupedList()
        .navigationTitle(localized("Export"))
        .inlineTitle()
        .task(id: request) {
            let new = await store.export(request.format, labels: .localizedLabels, locale: request.locale)
            output.finish(new, for: request, current: selection)
        }
    }

    private func preview(_ text: String) -> String {
        let lines = text.split(separator: "\n", maxSplits: Self.previewLines, omittingEmptySubsequences: false)
        return lines.count > Self.previewLines ? lines.prefix(Self.previewLines).joined(separator: "\n") + "\n…" : text
    }
}
