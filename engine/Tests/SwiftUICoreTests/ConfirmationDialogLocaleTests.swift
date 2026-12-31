import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
@Suite(.serialized)
struct ConfirmationDialogLocaleTests {
    @Test func cancelFollowsAnOpenDialogsLocaleAndDismisses() throws {
        struct Prompt: View {
            let remove: () -> Void
            @State private var shown = false

            var body: some View {
                Button("Open") { shown = true }
                    .confirmationDialog("Remove item?", isPresented: $shown) {
                        Button("Remove", role: .destructive) { remove() }
                    }
            }
        }
        var removed = false
        let host = TestHost(Prompt(remove: { removed = true }), interfaceFamily: .phone)
        host.graph.setEnvironment { $0.locale = Locale(identifier: "en_US") }
        host.flush()
        host.tap("Open")
        host.finishAnimations()
        #expect(host.texts.contains("Cancel"))

        host.graph.setEnvironment { $0.locale = Locale(identifier: "zh-Hans-CN") }
        host.flush()
        host.finishAnimations()
        #expect(!host.texts.contains("Cancel"))
        try #require(host.texts.contains("取消"))
        host.tap("取消")
        host.finishAnimations()
        #expect(!removed)
        #expect(!host.texts.contains("Remove"))
        #expect(!host.texts.contains("取消"))
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test func onlyTheAutomaticLabelGetsTheLanguageFallback() {
        for (identifier, expected) in [
            ("zh-Hant-TW", "取消"), ("de_AT", "Abbrechen"), ("fr-CA", "Annuler"),
            ("es_MX", "Cancelar"), ("ko-KR", "취소"), ("ja-JP", "キャンセル"), ("it-IT", "Cancel")
        ] {
            let prompt = Color.clear.confirmationDialog("Choose", isPresented: .constant(true)) {
                Button("Cancel") {}
                Button("Keep editing") {}
            }.environment(\.locale, Locale(identifier: identifier))
            let host = TestHost(prompt, interfaceFamily: .phone)
            host.finishAnimations()
            #expect(host.texts.contains(expected))
            #expect(host.texts.contains("Keep editing"))
            #expect(host.texts.filter { $0 == "Cancel" }.count == (expected == "Cancel" ? 2 : 1))
        }
    }

    @Test func appTranslationWinsEvenWhenItMatchesTheEnglishKey() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dialog-\(UUID().uuidString).bundle")
        defer {
            _AppLocale._setPackBundles([])
            _AppLocale.clear()
            try? FileManager.default.removeItem(at: root)
        }
        let translations = [("de", "Zurück"), ("fr", "Cancel")]
        for (language, title) in translations {
            let folder = root.appendingPathComponent("\(language).lproj")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "\"Cancel\" = \"\(title)\";".write(to: folder.appendingPathComponent("Localizable.strings"),
                                                   atomically: true, encoding: .utf8)
        }
        _AppLocale._setPackBundles([try #require(Bundle(url: root))])
        for (language, title) in translations {
            _AppLocale.set(identifier: language)
            let prompt = Color.clear.confirmationDialog("Choose", isPresented: .constant(true)) {
                Button("Proceed") {}
            }
            let host = TestHost(prompt, interfaceFamily: .phone)
            host.finishAnimations()
            #expect(host.texts.contains(title))
        }
    }
}
