import Foundation
import Testing
import SwiftUIHeadless
@testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct InputLocaleTests {
    private func withCatalog(_ test: (Bundle) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Input-\(UUID()).bundle")
        defer { try? FileManager.default.removeItem(at: root) }
        for (language, word) in [("en", "Harbor"), ("fr", "Port")] {
            let folder = root.appendingPathComponent("\(language).lproj")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "\"location\" = \"\(word)\";\n".write(
                to: folder.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
        }
        try test(#require(Bundle(url: root)))
    }

    private func changeLanguage(_ language: String, in host: TestHost) -> [HeadlessView] {
        host.graph.setEnvironment { $0.locale = Locale(identifier: language) }
        host.flush()
        host.finishAnimations()
        return host.allViews.filter { if case .textField = $0.content { true } else { false } }
    }

    private func placeholders(_ views: [HeadlessView]) -> [String] {
        views.compactMap {
            guard case .textField(let field) = $0.content else { return nil }
            return field.placeholder
        }
    }

    @Test func aPackageSearchPromptFollowsTheEnvironmentWithoutReplacingTheEditor() throws {
        struct Tag: Identifiable { let id: Int }
        try withCatalog { bundle in
            let prompt = Text("location", bundle: bundle) + Text(verbatim: "…")
            for tokens in [false, true] {
                let host = TestHost(NavigationStack {
                    if tokens {
                        Text("List").searchable(text: .constant("keep"), tokens: .constant([Tag]()), prompt: prompt) {
                            Text(verbatim: String($0.id))
                        }
                    } else {
                        Text("List").searchable(text: .constant("keep"), isPresented: .constant(true), prompt: prompt)
                    }
                }, size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
                let before = changeLanguage("en", in: host)
                #expect(placeholders(before) == ["Harbor…"])
                let after = changeLanguage("fr", in: host)
                #expect(placeholders(after) == ["Port…"])
                let field = try #require(after.first)
                #expect(field === before.first)
                #expect(field.accessibility?.label == "Port…")
                guard case .textField(let value) = field.content else { return }
                #expect(value.text == "keep")
                if !tokens { #expect(value.wantsFocus) }
            }
        }
    }

    @Test func toolbarSearchAndFormPromptsFollowTheLocalLanguage() throws {
        try withCatalog { bundle in
            let name = Text("location", bundle: bundle)
            let host = TestHost(Form {
                TextField(text: .constant(""), prompt: name) { Text("Title") }
                SecureField(text: .constant(""), prompt: name) { Text("Code") }
            }.searchable(text: .constant(""), prompt: name + Text(verbatim: "…")))
            #expect(placeholders(changeLanguage("fr", in: host)) == ["Port", "Port", "Port…"])
            #expect(placeholders(changeLanguage("en", in: host)) == ["Harbor", "Harbor", "Harbor…"])
        }
    }

    @Test func phoneFieldLabelsAndPromptsUseTheViewLocale() throws {
        try withCatalog { bundle in
            let name = Text("location", bundle: bundle)
            let host = TestHost(VStack {
                TextField(text: .constant("")) { name }
                SecureField(text: .constant("")) { name }
                TextField(text: .constant(""), prompt: name + Text(verbatim: "?"), axis: .vertical) { name }
                TextEditor(text: .constant(""), prompt: name)
                TextField(text: .constant(""), prompt: Text(verbatim: "location")) { name }
            }, size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
            let before = changeLanguage("en", in: host)
            #expect(placeholders(before) == ["Harbor", "Harbor", "Harbor?", "Harbor", "location"])
            let after = changeLanguage("fr", in: host)
            #expect(placeholders(after) == ["Port", "Port", "Port?", "Port", "location"])
            #expect(after.compactMap { $0.accessibility?.label } == ["Port", "Port", "Port", "Port"])
        }
    }
}
