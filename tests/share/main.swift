import Foundation

let files = FileManager.default
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let source = root.appendingPathComponent("source")
try files.createDirectory(at: source.appendingPathComponent("empty"), withIntermediateDirectories: true)
try files.createDirectory(at: source.appendingPathComponent("nested"), withIntermediateDirectories: true)
try Data(repeating: 42, count: 131_073).write(to: source.appendingPathComponent("nested/café.bin"))
try Data().write(to: source.appendingPathComponent("zero"))
var temporary: URL?
var saved: Result<Void, Error>?
try UploadSnapshot.withURL(source) { url in
    temporary = url
    saved = Result { try files.copyItem(at: url, to: root.appendingPathComponent("snapshot.zip")) }
}
guard let temporary, let saved else { fatalError("Upload accessor was not called") }
try saved.get()
precondition(!files.fileExists(atPath: temporary.path))
