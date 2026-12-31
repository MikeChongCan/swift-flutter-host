import CoreTransferable
import Foundation
import SwiftUIHeadless
import Testing
import UniformTypeIdentifiers
@testable import _SwiftUICore

@MainActor
@Suite(.serialized)
struct FileAndEventOverloadsTests {
    @MainActor private final class Panel {
        var isPresented = true
        var cancellations = 0
        var single: Result<URL, any Error>?
        var multiple: Result<[URL], any Error>?
        var binding: Binding<Bool> { Binding(get: { self.isPresented }, set: { self.isPresented = $0 }) }
    }

    private func selectedFiles<Content: View>(_ urls: [URL]?, _ root: Content) -> TestHost {
        TestHost(graph: { backend in
            (backend as? HeadlessBackend)?.pickedFiles = urls
            return ViewGraph(rootView: root, backend: backend)
        })
    }

    private func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    @Test func fileCommandsUseTheMostRecentOpenWindow() async {
        let file = URL(fileURLWithPath: "/selection")
        let first = selectedFiles([file], Text("First"))
        let second = TestHost(Text("Second"))
        SystemFiles.open(file)
        second.graph.tearDown()
        SystemFiles.open(file)
        let toolbar = TestHost(graph: { ViewGraph(rootView: Text("Bar"), backend: $0, _isWindow: false) })
        let urls = await FileDialogs.present(FileDialogRequest(kind: .open, contentTypes: []))
        #expect(urls == [file])
        #expect(first.backend.openedURLs == [file])
        #expect(second.backend.openedURLs == [file])
        #expect(toolbar.backend.fileDialogs.isEmpty)
    }

    @Test func fileDocumentsUseChosenLocationsAndSeparateCancellation() throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = folder.appendingPathComponent("Selected.txt")
        let export = Panel()
        let host = selectedFiles([destination], Text("Editor").fileExporter(
            isPresented: export.binding, document: NoteDocument(text: "Selected text"), contentTypes: [.plainText],
            defaultFilename: "Note", onCompletion: { export.single = $0 }, onCancellation: { export.cancellations += 1 }))
        let response = try #require(export.single)
        let actual = try response.get()
        #expect(actual == destination)
        #expect(try String(contentsOf: actual, encoding: .utf8) == "Selected text")
        #expect(!export.isPresented && export.cancellations == 0)
        #expect(host.backend.fileDialogs.first?.defaultFilename == "Note")
        #expect(host.backend.fileDialogs.first?.contentTypes == [UTType.plainText.identifier])

        let cancelled = Panel()
        let cancelledHost = selectedFiles(nil, Text("Editor").fileExporter(
            isPresented: cancelled.binding, documents: [NoteDocument(text: "Unused")], contentTypes: [.plainText],
            onCompletion: { cancelled.multiple = $0 }, onCancellation: { cancelled.cancellations += 1 }))
        #expect(cancelled.cancellations == 1 && cancelled.multiple == nil && !cancelled.isPresented)
        #expect(cancelledHost.backend.fileDialogs.first?.exportsFolder == true)
    }

    private struct TransferNote: Transferable {
        let text: String
        static var transferRepresentation: some TransferRepresentation {
            DataRepresentation(exportedContentType: .plainText) { note in Data(note.text.utf8) }
        }
    }

    private struct BatchDocument: FileDocument {
        static var readableContentTypes: [UTType] { [.plainText] }
        let otherWriter: URL?
        let fail: Bool
        init(otherWriter: URL? = nil, fail: Bool = false) {
            self.otherWriter = otherWriter
            self.fail = fail
        }
        init(configuration: ReadConfiguration) throws { self.init() }
        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            // Another writer publishes its version while this document renders.
            if let otherWriter { try Data("concurrent".utf8).write(to: otherWriter, options: .atomic) }
            if fail { throw CocoaError(.fileWriteOutOfSpace) }
            return FileWrapper(regularFileWithContents: Data("export".utf8))
        }
    }

    @Test func batchExportKeepsFilesPublishedWhilePreparingDocuments() throws {
        for fail in [false, true] {
            let folder = try tempFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let target = folder.appendingPathComponent("Untitled 1.txt")
            let second = folder.appendingPathComponent("Untitled 2.txt")
            let other = BatchDocument(otherWriter: target, fail: fail)
            let documents = fail ? [BatchDocument(), other] : [other, BatchDocument()]
            let panel = Panel()
            _ = selectedFiles([folder], Text("Export").fileExporter(
                isPresented: panel.binding, documents: documents, contentTypes: [.plainText],
                onCompletion: { panel.multiple = $0 }))
            let result = try #require(panel.multiple)
            #expect(throws: CocoaError.self) { try result.get() }
            #expect(try String(contentsOf: target, encoding: .utf8) == "concurrent")
            #expect(!FileManager.default.fileExists(atPath: second.path))
        }
    }

    @Test func transferableExportsTheRegisteredBytes() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = folder.appendingPathComponent("Transfer.txt")
        let export = Panel()
        let host = selectedFiles([destination], Text("Editor").fileExporter(
            isPresented: export.binding, item: TransferNote(text: "Transferred bytes"), contentTypes: [.plainText],
            onCompletion: { export.single = $0 }))
        for _ in 0..<100 where export.single == nil { try await Task.sleep(for: .milliseconds(20)) }
        let response = try #require(export.single)
        let actual = try response.get()
        #expect(actual == destination)
        #expect(try String(contentsOf: actual, encoding: .utf8) == "Transferred bytes")
        #expect(host.backend.fileDialogs.count == 1)
    }

    @Test func moverUsesTheFolderAndReportsCancellation() throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = folder.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent("Note.txt")
        try Data("Move me".utf8).write(to: file)
        let selected = Panel()
        let moved = selectedFiles([destination], Text("Files").fileMover(
            isPresented: selected.binding, files: [file], onCompletion: { selected.multiple = $0 },
            onCancellation: { selected.cancellations += 1 }))
        let response = try #require(selected.multiple)
        let actual = try response.get()
        #expect(actual == [destination.appendingPathComponent(file.lastPathComponent)])
        #expect(try String(contentsOf: actual[0], encoding: .utf8) == "Move me")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(moved.backend.fileDialogs.first?.options.confirmationLabel == "Move")

        let cancelled = Panel()
        let cancelledHost = selectedFiles(nil, Text("Files").fileMover(
            isPresented: cancelled.binding, file: actual.first, onCompletion: { cancelled.single = $0 },
            onCancellation: { cancelled.cancellations += 1 }))
        #expect(cancelledHost.backend.fileDialogs.count == 1)
        #expect(cancelled.cancellations == 1 && cancelled.single == nil && !cancelled.isPresented)
        #expect(FileManager.default.fileExists(atPath: actual[0].path))
    }

    @Test func browserPreferenceCanBeOverriddenAndStillOpensTheLink() {
        let target = URL(string: "https://example.com/docs")!
        let preferred = TestHost(Link("Docs", destination: target).onOpenURL(prefersInApp: true))
        preferred.tap("Docs")
        #expect(preferred.backend.openedURLs == [target])
        #expect(preferred.backend.unsupported == ["onOpenURL(prefersInApp:): in-app browser"])

        let overridden = TestHost(Link("Docs", destination: target).onOpenURL(prefersInApp: false).onOpenURL(prefersInApp: true))
        overridden.tap("Docs")
        #expect(overridden.backend.openedURLs == [target])
        #expect(overridden.backend.unsupported.isEmpty)
    }

    @Test func documentPreviewPopulatesTitleMenuAndUsesTheRepresentedURL() throws {
        let url = URL(fileURLWithPath: "/example/Note.txt")
        var shared: [URL] = []
        let host = TestHost(NavigationStack {
            Text("Editor")
                .navigationTitle("Note")
                .navigationBarTitleDisplayMode(.inline)
                .navigationDocument(url, preview: SharePreview("Text note"))
        }.environment(\._share, ShareAction { shared = $0.compactMap { $0 as? URL } }), interfaceFamily: .phone)
        #expect(host.graph.windowConfiguration.representedURL == url)
        let title = try #require(host.allViews.first { $0.accessibility?.label == "Note" && $0.node?.actions.primary != nil })
        let open = try #require(title.node?.actions.primary)
        open()
        host.flush()
        #expect(host.texts.contains("Text note"))
        host.tap("Text note")
        #expect(shared == [url])
    }

    @Test func anOuterViewCanPreventAnInactiveWindowClick() {
        let active = TestHost(Text("Window").allowsWindowActivationEvents())
        #expect(active.graph.windowConfiguration.allowsActivationEvents == true)
        let inactive = TestHost(Text("Window").allowsWindowActivationEvents().allowsWindowActivationEvents(false))
        #expect(inactive.graph.windowConfiguration.allowsActivationEvents == false)
    }

    @Test func userActivityHandlerTracksItsOptionalElement() {
        var titles: [String] = []
        func view(_ element: String?) -> some View {
            Text("Editor").userActivity("org.example.document", element: element) { value, activity in
                activity.title = value
                titles.append(value)
            }
        }
        let host = TestHost(view(nil))
        #expect(titles.isEmpty)
        for element in ["First", "Second", nil, "Third"] as [String?] {
            host.graph.setRootView(view(element))
            host.flush()
        }
        #expect(titles == ["First", "Second", "Third"])
    }

    @Test func existingWindowsRouteByPreferenceAndReceiveOnlyTheirEvents() {
        var first: [URL] = []
        var second: [URL] = []
        var activities: [String] = []
        let activityType = "org.example.reader"
        let firstWindow = TestHost(Text("First").onOpenURL { first.append($0) }
            .onContinueUserActivity(activityType) { _ in activities.append("First") }
            .handlesExternalEvents(preferring: [], allowing: ["*"]))
        let secondWindow = TestHost(Text("Second").onOpenURL { second.append($0) }
            .onContinueUserActivity(activityType) { _ in activities.append("Second") }
            .handlesExternalEvents(preferring: ["/DETAIL"], allowing: []))
        defer { firstWindow.graph.tearDown(); secondWindow.graph.tearDown() }

        let firstURL = URL(string: "example://other/list")!
        let secondURL = URL(string: "example://other/detail")!
        #expect(AppRuntime.handleOpenURLs([firstURL, secondURL]))
        #expect(first == [firstURL] && second == [secondURL])
        let activity = NSUserActivity(activityType: activityType)
        activity.targetContentIdentifier = "/detail"
        #expect(AppRuntime.continueUserActivity(activity))
        #expect(activities == ["Second"])
    }

    @Test func matchingSceneOpensAndReceivesItsEvent() {
        var received: [URL] = []
        var descriptions: [WindowDescription] = []
        WindowGroup("Default") { Text("Default").onOpenURL { _ in Issue.record("Unexpected default route") } }
            ._collectWindows(into: &descriptions)
        WindowGroup("Reader") { Text("Reader").onOpenURL { received.append($0) } }
            .handlesExternalEvents(matching: ["READER="])
            .defaultSize(width: 440, height: 400)
            ._collectWindows(into: &descriptions)

        let previousScenes = AppRuntime.externalEventScenes
        let previousPresenter = AppRuntime.presentWindow
        let previousOpener = AppRuntime.openExternalEventScene
        var host: TestHost?
        defer {
            host?.graph.tearDown()
            AppRuntime.externalEventScenes = previousScenes
            AppRuntime.presentWindow = previousPresenter
            AppRuntime.openExternalEventScene = previousOpener
        }
        AppRuntime.externalEventScenes = descriptions
        AppRuntime.openExternalEventScene = nil
        AppRuntime.presentWindow = { description, _ in
            let window = TestHost(graph: description.makeGraph)
            host = window
            return window
        }

        let event = URL(string: "example://open?reader=7")!
        #expect(AppRuntime.handleOpenURLs([event]))
        #expect(host?.texts == ["Reader"])
        #expect(received == [event])
    }
}
