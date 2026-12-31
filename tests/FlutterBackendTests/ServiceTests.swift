import CHost
import Foundation
import SwiftUIPhotosUI
import SwiftUIAuthenticationServices
import SwiftUIUIKit
import Testing
import UniformTypeIdentifiers
@testable import FlutterBackend
import _SwiftUICore

@MainActor private final class NoText: TextMeasuring {
    func measure(_ text: [UInt8], width: CGFloat) -> TextSize? { TextSize(width: 100, height: 20, firstBaseline: 15, lineHeight: 20) }
}

/// Pasteboard, links, haptics and announcements. What reaches Dart is read as Dart does.
@Suite(.serialized) @MainActor struct ServiceTests {
    /// A session with a system that only remembers.
    @MainActor private final class Host {
        var text: String?, opened: [String] = [], answer = SystemServices.Answer.done, unsupported: [String] = []
        var pickers: [(request: MediaPickerRequest, done: @MainActor ([PickedMedia]?) -> Void)] = []
        private(set) var session: Session!
        var backend: FlutterBackend { session.backend }

        init(_ view: some View = Text("a"), isNative: Bool = false) {
            session = Session(id: 3, measurer: NoText(), size: CGSize(width: 300, height: 600), pixelRatio: 2, time: 100, phase: .active) {
                ViewGraph(rootView: view, backend: $0)
            }
            backend.unsupported = { [unowned self] name, _, _ in unsupported.append(name) }
            if !isNative {
                backend.system = SystemServices(
                    open: { [unowned self] url, completion in
                        opened.append(url.absoluteString)
                        completion(answer)
                    },
                    openFile: { [unowned self] file, completion in
                        opened.append(file.path)
                        completion(answer)
                    },
                    writeText: { [unowned self] in
                        if answer == .done { text = $0 }
                        return answer
                    },
                    readText: { [unowned self] in answer == .done ? (text == nil ? .failed : .done, text ?? "") : (answer, "") },
                    pickMedia: { [unowned self] in
                        if answer == .done { pickers.append(($0, $1)) }
                        return answer
                    },
                    hasAppSettings: true, hasNotificationHaptics: true)
            }
            _ = frame()
        }

        func frame() -> Batch {
            session.frame(time: 100, size: CGSize(width: 300, height: 600), pixelRatio: 2)
            return Batch(session.takeBatch() ?? [])
        }

        /// What comes with the answer to a call that needs no step.
        func services() -> [DartService] { Batch(session.takeBatch() ?? []).services }
    }

    @Test func textGoesToThePasteboardAndIsThereAtOnce() {
        let host = Host()
        for text in ["héllo \u{1F44B}", ""] {
            UIPasteboard.general.string = text
            #expect(UIPasteboard.general.string == text)
        }
        UIPasteboard.general.string = nil
        #expect(host.text == nil && UIPasteboard.general.string == nil)
        host.backend.writeToPasteboard(["a", URL(string: "https://example.com")!, AttributedString("b")])
        #expect(host.text == "a\nhttps://example.com\nb")
        #expect(host.backend.readPasteboard().count == 1)
        #expect(host.unsupported.isEmpty)
    }

    @Test func whatIsNoTextStaysOutOfThePasteboardAndIsReported() {
        let host = Host()
        host.text = "old"
        host.backend.writeToPasteboard([7])
        #expect(host.text == "old" && host.unsupported == ["pasteboard, write anything but text"])
    }

    @Test func aLinkTellsWhetherItWasOpened() throws {
        let host = Host(), link = try #require(URL(string: "https://example.com/a?b=c%20d"))
        var results: [Bool] = []
        UIApplication.shared.open(link) { results.append($0) }
        host.answer = .failed
        UIApplication.shared.open(link) { results.append($0) }
        #expect(results == [true, false] && host.opened == [link.absoluteString, link.absoluteString])
        #expect(host.unsupported.isEmpty, "that no app wants a link is not missing")
        host.answer = .done
        UIApplication.shared.open(try #require(URL(string: UIApplication.openSettingsURLString))) { results.append($0) }
        #expect(results.last == true && host.opened.last == "app-settings:")
    }

    @Test func filesAndDrivesAreNotOpened() throws {
        let host = Host()
        var results: [Bool] = []
        for link in ["file:///c:/a.exe", "C:/a.exe", "a.exe"] { host.backend.openURL(try #require(URL(string: link))) { results.append($0) } }
        #expect(results == [false, false, false] && host.opened.isEmpty)
        #expect(host.unsupported == ["openURL of a file"])
    }

    private struct Links: View {
        @Environment(\.openURL) var openURL
        var body: some View { Button("open") { openURL(URL(string: "https://example.com")!) }.buttonStyle(.plain) }
    }

    @Test func aViewOpensLinksAlsoBehindAnActionOfTheApp() throws {
        let other = URL(string: "https://example.org")!
        for (result, expected) in [(nil, ["https://example.com"]), (.systemAction, ["https://example.com"]), (.systemAction(other), ["https://example.org"]), (.handled, [])]
            as [(OpenURLAction.Result?, [String])] {
            let host = result.map { result in Host(Links().environment(\.openURL, OpenURLAction { _ in result })) } ?? Host(Links())
            let button = try #require((1..<20).first { host.backend.node($0)?.actions.primary != nil })
            host.session.handle(.primary, node: button, a: 0)
            #expect(host.opened == expected)
        }
    }

    @Test func generatorsAndAnnouncementsReachDartWithoutAStep() {
        let host = Host()
        #expect(!host.session.mustWake)
        for style in [UIImpactFeedbackGenerator.FeedbackStyle.light, .medium, .heavy, .soft, .rigid] { UIImpactFeedbackGenerator(style: style).impactOccurred() }
        for type in [UINotificationFeedbackGenerator.FeedbackType.success, .warning, .error] { UINotificationFeedbackGenerator().notificationOccurred(type) }
        UISelectionFeedbackGenerator().selectionChanged()
        host.backend.announce("saved")
        #expect(host.session.mustWake, "a timer on Windows runs outside of a call from Dart")
        let haptics: [DartService.Haptic] = [.light, .medium, .heavy, .light, .heavy, .success, .warning, .error, .selection]
        #expect(host.services() == haptics.map { .haptic($0) } + [.announcement("saved")])
        #expect(host.services().isEmpty && host.unsupported.isEmpty)
    }

    #if !canImport(Accessibility)
    @Test func screenChangeUsesTheActiveWindow() async {
        let backend = FlutterBackend(measurer: NoText())
        var changes = 0
        backend.system.screenChanged = { changes += 1; return true }
        AccessibilityNotification.ScreenChanged().post()
        // On Linux the main actor can run off the main thread.
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(changes == 1)
        withExtendedLifetime(backend) {}
    }

    @Test func aPostedScreenChangeDoesNotUseTheRetiredWindow() async {
        // Linux's Swift Testing main actor is not the layout thread.
        let old = FlutterBackend(measurer: NoText())
        var changes = 0
        old.system.screenChanged = { changes += 1; return true }
        old.sessionEnded = true
        AccessibilityNotification.ScreenChanged().post()
        AccessibilityNotification.Announcement("Previous page").post()
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(changes == 0)
        #expect(!old.hasServices)
        withExtendedLifetime(old) {}
    }
    #endif

    @Test func hapticsAreThoseOfIOS() {
        let host = Host()
        for silent in [SensoryFeedback.increase, .decrease, .start, .stop, .levelChange] { host.backend.performHapticFeedback(silent) }
        #expect(host.services().isEmpty && host.unsupported.isEmpty, "iOS plays nothing for them")
        host.backend.system.hasNotificationHaptics = false
        host.backend.performHapticFeedback(.error)
        #expect(host.services() == [.haptic(.heavy)], "Flutter plays nothing for an error before Android 11")
        host.backend.performHapticFeedback(.impact(weight: .light, intensity: 0.3))
        #expect(host.services() == [.haptic(.light)] && host.unsupported == ["sensoryFeedback: intensity"])
    }

    @MainActor @Observable fileprivate final class Photos {
        var isPresented = false
        var item: PhotosPickerItem?
        var items: [PhotosPickerItem] = []
    }

    private struct Picking: View {
        @Bindable var photos: Photos
        var body: some View { Text("a").photosPicker(isPresented: $photos.isPresented, selection: $photos.item, matching: .images) }
    }

    @Test func aPickedPhotoComesLaterAndNoneChangesNothing() {
        let photos = Photos(), host = Host(Picking(photos: photos))
        func open() {
            photos.isPresented = true
            _ = host.frame()
        }
        open()
        #expect(host.pickers.map(\.request) == [MediaPickerRequest(images: true, videos: false)] && photos.isPresented)
        host.pickers[0].done([PickedMedia(contentTypes: [.jpeg]) { throw CocoaError(.fileReadUnknown) }])
        #expect(!photos.isPresented && photos.item?.supportedContentTypes == [.jpeg])
        let first = photos.item
        _ = host.frame()
        open()
        host.pickers[1].done(nil)
        #expect(!photos.isPresented && photos.item == first && first != nil)
        _ = host.frame()
        host.answer = .failed
        open()
        #expect(!photos.isPresented && host.pickers.count == 2 && host.unsupported.isEmpty)
    }

    private struct PickingSeveral: View {
        @Bindable var photos: Photos
        var body: some View {
            Text("a").photosPicker(isPresented: $photos.isPresented, selection: $photos.items, maxSelectionCount: 2, selectionBehavior: .ordered, matching: .videos)
        }
    }

    @Test func aPhotoBatchKeepsResultOrderAndCancellationKeepsSelection() {
        let photos = Photos(), host = Host(PickingSeveral(photos: photos))
        func open() {
            photos.isPresented = true
            _ = host.frame()
        }
        open()
        #expect(host.pickers.map(\.request) == [MediaPickerRequest(images: false, videos: true, maxSelectionCount: 2, ordered: true)])
        host.pickers[0].done([PickedMedia(file: URL(fileURLWithPath: "/first.mp4")), PickedMedia(file: URL(fileURLWithPath: "/second.mov"))])
        #expect(!photos.isPresented)
        #expect(photos.items.map(\.supportedContentTypes) == [[.mpeg4Movie], [.quickTimeMovie]])
        let selection = photos.items
        _ = host.frame()
        open()
        host.pickers[1].done(nil)
        #expect(!photos.isPresented && photos.items == selection)
    }

    @Test func aPreviewOpensFilesOnly() {
        let host = Host(), file = URL(fileURLWithPath: "/a b.pdf")
        var results: [Bool] = []
        host.backend.previewFile(file) { results.append($0) }
        #expect(host.opened == ["/a b.pdf"] && results == [true])
        host.answer = .failed
        host.backend.previewFile(file) { results.append($0) }
        host.backend.previewFile(URL(string: "https://example.com")!) { results.append($0) }
        #expect(host.opened.count == 2 && results == [true, false, false] && host.unsupported.isEmpty)
    }

    @Test func aPickerAnswersOnce() {
        var answers = 0
        let id = MediaPicks.add { _ in answers += 1 }
        MediaPicks.end(id, nil)
        MediaPicks.end(id, nil)
        MediaPicks.remove(MediaPicks.add { _ in answers += 1 })
        #expect(answers == 1)
    }

    /// Used by what belongs to no view, such as an add-on.
    @Test func aNoteIsNewOnlyOnce() {
        let host = Host()
        var news: [Bool] = []
        host.backend.unsupported = { name, _, isNew in if name == "Some.api" { news.append(isNew) } }
        for _ in 0..<2 {
            for _ in 0..<3 { UnsupportedNotes.shared.add("Some.api") }
            _ = host.frame()
        }
        #expect(news == [true, false])
    }

    /// The system answers on a thread of its own.
    @Test func aPickerMayAnswerOnAnyThread() async {
        let payload = Array(#"[{"url":"content://photos/1","type":"image/png","name":"a.png"},{"url":"content://photos/2","type":"video/mp4"}]"#.utf8)
        let media = await withCheckedContinuation { waiting in
            let id = MediaPicks.add { waiting.resume(returning: $0) }
            Thread.detachNewThread { mediaBatchPicked(id, payload, Int32(payload.count)) }
        }
        #expect(media?.map(\.contentTypes) == [[.png], [.mpeg4Movie]])
    }

    @Test func whatAndroidSaysAboutAFileIsUsedWithCare() async throws {
        #expect(MediaPicks.fileName("x/a.mp4", .movie) == "a.mp4" && MediaPicks.fileName("..", .png) == "file.png")
        #expect(MediaPicks.fileName(String(repeating: "é", count: 128), .png) == "file.png", "longer than a file system takes")
        #expect(MediaPicks.media("content://a/1", mimeType: "video/mp4", name: "a.mp4").contentTypes == [.mpeg4Movie])
        #expect(MediaPicks.media("content://a/1", mimeType: "video/x-nobody-knows", name: nil).contentTypes.first?.conforms(to: .movie) == true)
        #expect(MediaPicks.media("content://a/1", mimeType: nil, name: "../..").contentTypes == [.image])
        let file = try await MediaPicks.media("/a/b.png", mimeType: nil, name: nil).load()
        #expect(file.file.path == "/a/b.png" && !file.isTemporary, "a path on Windows is the user's own file")
    }

    /// On this system there is no service of the host: nothing works without a word.
    @Test(.enabled(if: hostHasNoServices())) func aSystemWithoutServicesIsReported() throws {
        let host = Host(isNative: true)
        var result: Bool?
        UIPasteboard.general.string = "a"
        #expect(UIPasteboard.general.string == nil)
        host.backend.openURL(try #require(URL(string: "https://example.com"))) { result = $0 }
        #expect(result == false && host.unsupported == ["pasteboard, write", "pasteboard, read", "openURL"])
        var media: [PickedMedia?] = []
        host.backend.presentMediaPicker(MediaPickerRequest()) { media.append($0) }
        #expect(media.count == 1 && media[0] == nil && host.unsupported.last == "photosPicker")
        host.backend.previewFile(URL(fileURLWithPath: "/a.pdf")) { result = $0 }
        #expect(result == false && host.unsupported.last == "quickLookPreview")
    }
}

private func hostHasNoServices() -> Bool {
    #if os(Android) || os(Windows)
    false
    #else
    true
    #endif
}

extension ServiceTests {
    @Test func documentFiltersKeepSpecificTypes() {
        #expect(FlutterBackend.documentMime(UTType.png.identifier) == "image/png")
        #expect(FlutterBackend.documentMime(UTType.image.identifier) == "image/*")
        #expect(FlutterBackend.documentMime(UTType.data.identifier) == "*/*")
        #expect(FlutterBackend.documentMime(UTType.plainText.identifier) == "text/plain")
    }
}

extension ServiceTests {
    /// Keep the native boundary at the same UTF-8 byte arrays that JNI receives.
    @MainActor private final class Requests {
        var sent: [(id: Int32, body: [String: [String]])] = []

        init(_ host: Host) {
            host.backend.system.startActivity = { [self] id, data, size in
                guard size == data.count, let body = try? JSONDecoder().decode([String: [String]].self, from: data) else { return false }
                sent.append((id, body))
                return true
            }
        }

        func answer(_ index: Int, _ values: [String]) async throws {
            let bytes = Array(try JSONEncoder().encode(values))
            activityResult(try #require(sent.indices.contains(index) ? sent[index].id : nil), bytes, Int32(bytes.count))
            await withCheckedContinuation { waiting in DispatchQueue.main.async { waiting.resume() } }
        }

        func dismiss(_ index: Int) async throws {
            let request = try #require(sent.indices.contains(index) ? sent[index] : nil)
            activityResult(-request.id, nil, 0)
            await withCheckedContinuation { waiting in DispatchQueue.main.async { waiting.resume() } }
        }
    }

    @MainActor @Observable fileprivate final class Imports {
        var showing = false
        var answers: [String] = []
    }

    private struct Importing: View {
        @Bindable var files: Imports

        var body: some View {
            Text("Choose")
                .fileImporter(isPresented: $files.showing, allowedContentTypes: [.text], allowsMultipleSelection: true) { result in
                    files.answers.append((try? result.get().first?.lastPathComponent) ?? "error")
                } onCancellation: {
                    files.answers.append("cancel")
                }
        }
    }

    @Test func dismissingThePickerLetsTheSameImporterOpenBeforeItsCopyFinishes() async throws {
        let files = Imports(), host = Host(Importing(files: files)), requests = Requests(host)
        defer { host.session.tearDown() }
        func open() {
            files.showing = true
            _ = host.frame()
        }
        open()
        try await requests.dismiss(0)
        try #require(!files.showing && files.answers.isEmpty)
        _ = host.frame()
        open()
        try #require(requests.sent.count == 2)
        try await requests.dismiss(0)
        try await requests.answer(0, ["/first"])
        #expect(files.showing && files.answers == ["first"])
        try await requests.dismiss(1)
        _ = host.frame()
        open()
        try await requests.dismiss(2)
        try await requests.answer(2, ["/third"])
        activityResult(requests.sent[1].id, nil, 0) // provider timed out
        try await requests.answer(1, ["/late"])
        #expect(!files.showing && files.answers == ["first", "third", "error"])
        _ = host.frame()
        open()
        try await requests.answer(3, [])
        #expect(!files.showing && files.answers == ["first", "third", "error", "cancel"])
    }

    @Test func anEarlierDocumentCopyCannotCloseASecondController() async throws {
        final class Delegate: NSObject, UIDocumentPickerDelegate {
            var answers: [String] = []
            func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
                answers.append(contentsOf: urls.map(\.lastPathComponent))
            }
            func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { answers.append("cancel") }
        }
        let host = Host(), requests = Requests(host), delegate = Delegate()
        defer { host.session.tearDown() }
        _ = UIApplication.shared.connectedScenes
        let root = try #require((host.session.graph._window as? UIWindow)?.rootViewController)
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.text])
        picker.delegate = delegate
        root.present(picker, animated: false)
        try await requests.dismiss(0)
        try #require(root.presentedViewController == nil)
        root.present(picker, animated: false)
        try await requests.answer(0, ["/old"])
        #expect(root.presentedViewController === picker && delegate.answers == ["old"])
        try await requests.answer(1, [])
        #expect(root.presentedViewController == nil && delegate.answers == ["old", "cancel"])
    }

    @Test func shareAnImageWithTheDefaultLabel() async throws {
        let data = Data("GIF89a".utf8) + [5, 0, 7, 0]
        let image = Image(uiImage: try #require(UIImage(data: data)))
        let host = Host(ShareLink(item: image, preview: SharePreview("Sample", image: image)))
        let requests = Requests(host)
        let button = try #require((1..<20).first { host.backend.node($0)?.actions.primary != nil })
        host.session.handle(.primary, node: button, a: 0)
        #expect(requests.sent.first?.body["images"] == [data.base64EncodedString()])
        try await requests.answer(0, [])
        withExtendedLifetime(host) {}
    }

    @Test func shareLinkAndControllerUseTheSameChooser() async throws {
        let host = Host(ShareLink("Go", item: URL(string: "https://example.org/")!, subject: Text("Note"), message: Text("Héllo")))
        let requests = Requests(host)
        let button = try #require((1..<20).first { host.backend.node($0)?.actions.primary != nil })
        host.session.handle(.primary, node: button, a: 0)
        let first = try #require(requests.sent.first?.body)
        #expect(first["action"] == ["share"] && first["subject"] == ["Note"])
        #expect(first["text"] == ["Héllo", "https://example.org/"])
        try await requests.answer(0, [])
        _ = UIApplication.shared.connectedScenes
        let root = try #require((host.session.graph._window as? UIWindow)?.rootViewController)
        let image = try #require(UIImage(data: Data("GIF89a".utf8) + [5, 0, 7, 0]))
        let share = UIActivityViewController(activityItems: [URL(fileURLWithPath: "/test.txt"), image], applicationActivities: nil)
        var answers: [Bool] = []
        share.completionWithItemsHandler = { _, completed, _, _ in answers.append(completed) }
        root.present(share, animated: true)
        #expect(root.presentedViewController === share)
        #expect(requests.sent.last?.body["files"] == ["/test.txt"])
        #expect(requests.sent.last?.body["images"]?.count == 1)
        try await requests.answer(1, ["target"])
        try await requests.answer(1, [])
        #expect(answers == [true] && root.presentedViewController == nil)
        root.present(share, animated: true)
        try await requests.answer(2, [])
        #expect(answers == [true, false])
        withExtendedLifetime(host) {}
    }

    @Test func webSessionCompletesOnlyOnceAndReleasesItsSlot() async throws {
        let host = Host(), requests = Requests(host)
        let url = try #require(URL(string: "http://127.0.0.1:39177/"))
        var answers: [String] = []
        let first = ASWebAuthenticationSession(url: url, callbackURLScheme: "demo") { url, _ in
            answers.append(url?.absoluteString ?? "missing")
        }
        let second = ASWebAuthenticationSession(url: url, callback: .https(host: "example.org", path: "/done")) { _, error in
            if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { answers.append("cancel") }
        }
        try #require(first.start())
        #expect(!second.canStart)
        try await requests.answer(0, ["demo://return?test=1#end"])
        try #require(second.start())
        #expect(requests.sent.last?.body["path"] == ["/done"])
        second.cancel()
        #expect(requests.sent.last?.body["action"] == ["cancelWeb"])
        try await requests.answer(1, [])
        try await requests.answer(2, [])
        try await requests.answer(1, ["https://example.org/done"])
        #expect(answers == ["demo://return?test=1#end", "cancel"])
        withExtendedLifetime(host) {}
    }

    @Test func retainedBackendCannotPresentInTheNextActivityOrConsumeLateChoices() async throws {
        let old = Host(), requests = Requests(old)
        var choices: [String] = []
        old.backend.presentMediaPicker(MediaPickerRequest()) { _ in choices.append("old photo") }
        try #require(old.backend.systemActivity("share", options: [:]) { _ in choices.append("old share") })
        let photo = try #require(old.pickers.first)
        old.session.tearDown()
        let current = Host(), next = Requests(current)
        defer { current.session.tearDown() }
        try #require(current.backend.systemActivity("share", options: [:]) { _ in choices.append("new share") })

        // An asynchronous export can finish staging after a replacement.
        let started = old.backend.systemActivity("write", options: [:]) { _ in }
        if started { try await requests.answer(1, []) }
        #expect(!started)
        #expect(requests.sent.count == 1)
        photo.done(nil)
        try await requests.answer(0, ["chosen"])
        try await next.answer(0, ["chosen"])
        #expect(choices == ["new share"])
    }

    @Test func detachedServicesCannotActOnTheNextWindow() throws {
        let old = Host()
        old.text = "previous"
        old.session.tearDown()
        let current = Host()
        defer { current.session.tearDown() }
        let link = try #require(URL(string: "demo://current"))
        let file = URL(fileURLWithPath: "/document")
        var opened: [Bool] = []
        old.backend.openURL(link) { opened.append($0) }
        old.backend.previewFile(file) { opened.append($0) }
        old.backend.presentMediaPicker(MediaPickerRequest()) { _ in Issue.record("Late picker") }
        old.backend.writeToPasteboard(["stale"])
        #expect(old.backend.readPasteboardString() == nil)
        #expect(old.text == "previous")
        #expect(old.pickers.isEmpty)
        #expect(old.opened.isEmpty)
        #expect(opened == [false, false])
        current.backend.openURL(link)
        current.backend.writeToPasteboard(["current"])
        #expect(current.opened == ["demo://current"])
        #expect(current.backend.readPasteboardString() == "current")
    }

    @Test func closingAWindowResumesItsFileDialogWithoutConsumingTheNextChoice() async throws {
        let request = FileDialogRequest(kind: .open, contentTypes: [UTType.data.identifier])
        var dialogs: [(Host, Requests)] = []
        var replies: [[URL]?] = []
        for index in 0..<2 {
            Task { @MainActor in
                let host = Host()
                dialogs.append((host, Requests(host)))
                replies.append(await FileDialogs.present(request))
            }
            for _ in 0..<100 where dialogs.count == index { await Task.yield() }
            try #require(dialogs.count == index + 1)
            try #require(dialogs[index].1.sent.count == 1)
        }
        defer { dialogs[1].0.session.tearDown() }
        dialogs[0].0.session.tearDown()
        for _ in 0..<100 where replies.isEmpty { await Task.yield() }
        #expect(replies == [nil])
        try await dialogs[0].1.answer(0, ["/old"])
        try await dialogs[1].1.answer(0, ["/current"])
        for _ in 0..<100 where replies.count < 2 { await Task.yield() }
        #expect(replies == [nil, [URL(fileURLWithPath: "/current")]])
    }

    @Test func aRetiredWebSessionCancelsButAStagedFileGetsItsFinalResult() async throws {
        let old = Host(), requests = Requests(old)
        var returned: [[String]?] = []
        try #require(old.backend.systemActivity("web", options: [:]) { returned.append($0) })
        try #require(old.backend.systemActivity("write", options: [:]) { returned.append($0) })
        old.session.tearDown()
        try await requests.answer(0, ["demo://return"])
        try await requests.answer(1, ["content://example/file"])
        try await requests.answer(0, ["demo://return"])
        #expect(returned == [[], ["content://example/file"]])
    }
}

extension ServiceTests {
    @Test func exportWaitsForTheProviderAndRemovesItsStagingFile() async throws {
        struct Screen: View {
            @State var saving = false
            var answer: (Result<URL, any Error>) -> Void
            var body: some View {
                Button("Save") { saving = true }
                    .fileExporter(isPresented: $saving, contentType: .plainText, defaultFilename: "Note", write: {
                        try Data("text".utf8).write(to: $0)
                    }, onCompletion: answer)
            }
        }
        var results: [Result<URL, any Error>] = []
        let host = Host(Screen { results.append($0) }), requests = Requests(host)
        let button = try #require((1..<20).first { host.backend.node($0)?.actions.primary != nil })
        host.session.handle(.primary, node: button, a: 0)
        _ = host.frame()
        let first = try #require(requests.sent.first?.body)
        #expect(first["action"] == ["save"] && first["name"] == ["Note.txt"])
        let destination = "content://documents/1"
        let other = Host()
        defer { withExtendedLifetime(other) {} }
        try await requests.answer(0, [destination])
        #expect(results.isEmpty)
        let write = try #require(requests.sent.last?.body)
        #expect(write["action"] == ["write"] && write["destination"] == [destination])
        let file = URL(fileURLWithPath: try #require(write["files"]?.first))
        #expect(try Data(contentsOf: file) == Data("text".utf8))
        try await requests.answer(1, [destination])
        #expect(try results.first?.get().absoluteString == destination)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        withExtendedLifetime(host) {}
    }
}

private final class PreviewLayer: CALayer, _TextureLayer {
    var _textureID: Int { 17 }
    var _textureFill: Bool { true }
}

private final class PreviewSurface: UIView {
    override class var layerClass: AnyClass { PreviewLayer.self }
}

private struct PreviewView: UIViewRepresentable {
    func makeUIView(context: Context) -> PreviewSurface { PreviewSurface() }
    func updateUIView(_ view: PreviewSurface, context: Context) {}
}

extension ServiceTests {
    @Test func previewUsesAFlutterTexture() throws {
        let session = Session(id: 3, measurer: NoText(), size: CGSize(width: 300, height: 600), pixelRatio: 2, time: 100, phase: .active) {
            ViewGraph(rootView: PreviewView(), backend: $0)
        }
        session.frame(time: 100, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        let batch = Batch(session.takeBatch() ?? [])
        let preview = try #require(batch.textures.values.first)
        #expect(preview.0 == 17 && preview.1)
        #expect(!batch.reports.contains("UIViewRepresentable"))
    }
}
