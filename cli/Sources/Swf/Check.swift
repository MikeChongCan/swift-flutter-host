import ArgumentParser
import Foundation

struct Check: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "check",
        abstract: "Check Swift files for APIs missing from the framework."
    )

    @Argument(help: "A Swift file or directory (defaults to the current directory).")
    var path: String?

    @Flag(name: .long, help: "Also fail for APIs that report as unsupported or have no effect.")
    var strict = false

    mutating func run() throws {
        let repo = try repository()
        let apiStatus = try String(contentsOf: repo.appending(path: "docs/API-STATUS.md"), encoding: .utf8)
        let flutterStatus = try String(contentsOf: repo.appending(path: "docs/flutter-status.tsv"), encoding: .utf8)
        let catalog = try Catalog(apiStatus: apiStatus, flutterStatus: flutterStatus)
        let input = URL(filePath: path ?? ".", relativeTo: cwd).standardizedFileURL
        let files = try Self.swiftFiles(at: input)
        guard !files.isEmpty else {
            throw ValidationError("No Swift files found in \(input.path). Run `\(toolName) check <Swift file or directory>` with a Swift source path.")
        }
        let base = input.hasDirectoryPath ? input : input.deletingLastPathComponent()
        var findings: [Finding] = []
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            let displayPath = Self.relativePath(file, to: base)
            findings += Self.findings(in: source, path: displayPath, catalog: catalog)
        }

        for finding in findings {
            print("\(finding.path):\(finding.line): \(finding.message)")
        }
        print("Checked \(files.count) Swift file(s).")
        print("Source check cannot resolve Swift overloads or types, evaluate runtime values, or verify what Flutter draws. Build and run the app to check those.")

        let hasMissing = findings.contains { $0.kind == .missing }
        let hasRuntimeIssue = findings.contains { $0.kind != .missing }
        if hasMissing || (strict && hasRuntimeIssue) { throw ExitCode.failure }
    }

    static func findings(in source: String, path: String, catalog: Catalog) -> [Finding] {
        let code = codeOnly(source.replacingOccurrences(of: "\r\n", with: "\n"))
        let tokens = identifiers(in: code)
        var findings: [Finding] = []
        for (index, token) in tokens.enumerated() {
            if let required = catalog.context[token.name] {
                guard index > 0, tokens[index - 1].name == required else { continue }
            } else if token.name.first?.isLowercase == true && !token.member { continue }
            if catalog.missing.contains(token.name) {
                findings.append(Finding(path: path, line: token.line, api: token.name, kind: .missing))
            } else if catalog.reported.contains(token.name) {
                findings.append(Finding(path: path, line: token.line, api: token.name, kind: .reported))
            } else if catalog.silent.contains(token.name) {
                findings.append(Finding(path: path, line: token.line, api: token.name, kind: .silent))
            }
        }
        return findings
    }

    static func swiftFiles(at input: URL) throws -> [URL] {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: input.path, isDirectory: &isDirectory) else {
            throw ValidationError("Path not found: \(input.path). Run `\(toolName) check <Swift file or directory>`.")
        }
        if !isDirectory.boolValue {
            guard input.pathExtension == "swift" else {
                throw ValidationError("Expected a Swift file or directory: \(input.path). Run `\(toolName) check <Swift file or directory>`.")
            }
            return [input]
        }

        let ignored: Set<String> = ["build", "framework", "Carthage", "Derived", "DerivedData", "node_modules", "Pods"]
        var result: [URL] = []
        func walk(_ directory: URL) throws {
            let children = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                      options: [.skipsHiddenFiles])
            for child in children.sorted(by: { $0.path < $1.path }) {
                let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values.isSymbolicLink == true { continue }
                if values.isDirectory == true {
                    if !ignored.contains(child.lastPathComponent) { try walk(child) }
                } else if child.pathExtension == "swift" {
                    result.append(child)
                }
            }
        }
        try walk(input)
        return result
    }

    private static func relativePath(_ file: URL, to base: URL) -> String {
        let filePath = file.standardizedFileURL.path
        let basePath = base.standardizedFileURL.path
        let prefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        return filePath.hasPrefix(prefix) ? String(filePath.dropFirst(prefix.count)) : filePath
    }

    private static func codeOnly(_ source: String) -> String {
        var chars = Array(source)
        var i = 0
        var blockDepth = 0
        var inLineComment = false
        var stringEnd: [Character] = []
        while i < chars.count {
            if inLineComment {
                if chars[i] == "\n" { inLineComment = false } else { chars[i] = " " }
                i += 1
                continue
            }
            if blockDepth > 0 {
                if i + 1 < chars.count && chars[i] == "/" && chars[i + 1] == "*" {
                    chars[i] = " "; chars[i + 1] = " "; blockDepth += 1; i += 2
                } else if i + 1 < chars.count && chars[i] == "*" && chars[i + 1] == "/" {
                    chars[i] = " "; chars[i + 1] = " "; blockDepth -= 1; i += 2
                } else {
                    if chars[i] != "\n" { chars[i] = " " }; i += 1
                }
                continue
            }
            if !stringEnd.isEmpty {
                if i + stringEnd.count <= chars.count && Array(chars[i..<(i + stringEnd.count)]) == stringEnd {
                    for j in i..<(i + stringEnd.count) { chars[j] = " " }
                    i += stringEnd.count
                    stringEnd = []
                } else if chars[i] == "\\" && i + 1 < chars.count {
                    chars[i] = " "
                    if chars[i + 1] != "\n" { chars[i + 1] = " " }
                    i += 2
                } else {
                    if chars[i] != "\n" { chars[i] = " " }
                    i += 1
                }
                continue
            }
            if i + 1 < chars.count && chars[i] == "/" && chars[i + 1] == "/" {
                chars[i] = " "; chars[i + 1] = " "; inLineComment = true; i += 2
            } else if i + 1 < chars.count && chars[i] == "/" && chars[i + 1] == "*" {
                chars[i] = " "; chars[i + 1] = " "; blockDepth = 1; i += 2
            } else if chars[i] == "\"" {
                let triple = i + 2 < chars.count && chars[i + 1] == "\"" && chars[i + 2] == "\""
                stringEnd = triple ? ["\"", "\"", "\""] : ["\""]
                for j in i..<(i + stringEnd.count) { chars[j] = " " }
                i += stringEnd.count
            } else {
                i += 1
            }
        }
        return String(chars)
    }

    private static func identifiers(in source: String) -> [Token] {
        let chars = Array(source)
        var result: [Token] = []
        var i = 0
        var line = 1
        while i < chars.count {
            if chars[i] == "\n" { line += 1; i += 1; continue }
            guard isIdentifierStart(chars[i]) else { i += 1; continue }
            let member = chars[..<i].last(where: { !$0.isWhitespace }) == "."
            let start = i
            let tokenLine = line
            i += 1
            while i < chars.count && isIdentifierContinue(chars[i]) { i += 1 }
            result.append(Token(name: String(chars[start..<i]), line: tokenLine, member: member))
        }
        return result
    }

    private static func isIdentifierStart(_ char: Character) -> Bool {
        char == "_" || char.isASCII && char.isLetter
    }

    private static func isIdentifierContinue(_ char: Character) -> Bool {
        isIdentifierStart(char) || char.isASCII && char.isNumber
    }

    struct Catalog {
        let missing: Set<String>
        let reported: Set<String>
        let silent: Set<String>

        var context: [String: String] = [:]

        init(apiStatus: String, flutterStatus: String) throws {
            var missing = Set<String>()
            var reported = Set<String>()
            var silent = Set<String>()
            var category = ""
            for line in apiStatus.split(whereSeparator: \.isNewline) {
                if line.hasPrefix("<details><summary>") {
                    category = String(line.dropFirst("<details><summary>".count).prefix { $0 != ":" })
                } else if line.hasPrefix("`") {
                    let parts = line.split(separator: "`", omittingEmptySubsequences: false)
                    let names = stride(from: 1, to: parts.count, by: 2).map { i in
                        String(parts[i].prefix { $0 != "(" })
                    }
                    switch category {
                    case "Modifiers, reported": reported.formUnion(names)
                    case "Modifiers, silent": silent.formUnion(names)
                    case "Views", "Other types": missing.formUnion(names)
                    default:
                        if category.hasPrefix("Modifiers, ") { missing.formUnion(names) }
                    }
                }
            }
            guard !missing.isEmpty, !reported.isEmpty, flutterStatus.hasPrefix("view or modifier\treported as missing") else {
                throw ValidationError("Missing API inventory. Run tools/api-status.sh and try again.")
            }

            for row in flutterStatus.split(whereSeparator: \.isNewline).dropFirst() {
                let fields = row.split(separator: "\t")
                guard fields.count == 2 else { continue }
                let sample = fields[0]
                // Only attribute a conditional report to the form exercised by the sample.
                switch sample {
                case "Button, bordered style": context["bordered"] = "buttonStyle"
                case "Button, bordered prominent style": context["borderedProminent"] = "buttonStyle"
                case "Image, resizable(capInsets:)": context["capInsets"] = "resizable"
                case "UIKit: Image(uiImage:)": context["uiImage"] = "Image"
                default:
                    if sample.wholeMatch(of: /[a-zA-Z]+(\([a-zA-Z]+\))?/) != nil {
                        reported.insert(String(sample.prefix { $0 != "(" }))
                    }
                }
            }
            reported.formUnion(context.keys)
            self.missing = missing
            self.reported = reported
            self.silent = silent
        }
    }

    struct Finding: Equatable {
        enum Kind: Equatable { case missing, reported, silent }
        let path: String
        let line: Int
        let api: String
        let kind: Kind

        var message: String {
            switch kind {
            case .missing: return "\(api) is not declared by the framework."
            case .reported: return "\(api) has a reported limitation on Flutter."
            case .silent: return "\(api) is declared but has no effect."
            }
        }
    }

    private struct Token {
        let name: String
        let line: Int
        let member: Bool
    }
}
