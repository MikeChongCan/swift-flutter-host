import XCTest
@testable import Swf

final class CheckTests: XCTestCase {
    func testFindingsUseStatusDataAndIgnoreCommentsAndStrings() throws {
        let catalog = try Check.Catalog(apiStatus: apiStatus, flutterStatus: "view or modifier\treported as missing\nonHover\tonHover\n")
        let source = #"""
        // MissingView is only a comment.
        let note = "MissingModifier"
        let view: MissingView
        let body = Text("hello").reportedModifier().onHover { _ in }
        """#

        let findings = Check.findings(in: source, path: "Screen.swift", catalog: catalog)
        XCTAssertEqual(findings, [
            Check.Finding(path: "Screen.swift", line: 3, api: "MissingView", kind: .missing),
            Check.Finding(path: "Screen.swift", line: 4, api: "reportedModifier", kind: .reported),
            Check.Finding(path: "Screen.swift", line: 4, api: "onHover", kind: .reported)
        ])
    }

    func testPartialModifierFormsAreNotCalledEntirelyMissing() throws {
        let catalog = try Check.Catalog(apiStatus: apiStatus, flutterStatus: "view or modifier\treported as missing\n")
        let findings = Check.findings(in: "let body = Text(\"x\").partialModifier()", path: "View.swift", catalog: catalog)
        XCTAssertTrue(findings.isEmpty)
    }

    func testConditionalFormsAndWindowsLineEnds() throws {
        let flutterStatus = "view or modifier\treported as missing\nshadow\teffect shadow\nButton, bordered style\tButton: buttonStyle bordered\nblur\t\n"
        let catalog = try Check.Catalog(apiStatus: apiStatus, flutterStatus: flutterStatus)
        let source = """
        // MissingView
        let alert = 1
        Text("demo").shadow(radius: 3).blur(radius: 2).buttonStyle(.bordered)
        MissingView()
        Text("other").missingModifier(.automatic)
        """
        let matches = Check.findings(in: source.replacingOccurrences(of: "\n", with: "\r\n"), path: "Demo.swift", catalog: catalog)
        XCTAssertEqual(matches.map(\.api), ["shadow", "bordered", "MissingView", "missingModifier"])
        XCTAssertEqual(matches.map(\.line), [3, 3, 4, 5])
        XCTAssertEqual(matches.map(\.kind), [.reported, .reported, .missing, .missing])
    }

    /// The lists of this repository change with every new API, so no name is written here.
    func testReadsTheListsOfThisRepository() throws {
        let docs = try repository().appendingPathComponent("docs")
        let catalog = try Check.Catalog(
            apiStatus: String(contentsOf: docs.appendingPathComponent("API-STATUS.md"), encoding: .utf8),
            flutterStatus: String(contentsOf: docs.appendingPathComponent("flutter-status.tsv"), encoding: .utf8)
        )
        let missing = try XCTUnwrap(catalog.missing.subtracting(catalog.reported).sorted().first { $0.first?.isUppercase == true })
        XCTAssertEqual(Check.findings(in: "\(missing)()", path: "Demo.swift", catalog: catalog).map(\.kind), [.missing])
    }

    private var apiStatus: String {
        """
        ## 4. Not declared
        <details><summary>Modifiers, Test: 1</summary>

        `missingModifier`

        </details>
        <details><summary>Views: 1</summary>

        `MissingView`

        </details>
        <details><summary>Other types: 0</summary>

        none

        </details>
        <details><summary>Modifiers that are there, but not in every form: 1</summary>

        `partialModifier`

        </details>
        ## 5. Declared, but without any effect
        <details><summary>Modifiers, reported: 1</summary>

        `reportedModifier`

        </details>
        <details><summary>Modifiers, silent: 1</summary>

        `silentModifier`

        </details>
        """
    }
}
