import Foundation
import UniformTypeIdentifiers
import _SwiftUICore

extension FlutterBackend {
    static func documentMime(_ identifier: String) -> String? {
        guard let type = UTType(identifier) else { return nil }
        switch type {
        case .image: return "image/*"
        case .movie, .video: return "video/*"
        case .audio: return "audio/*"
        case .text: return "text/*"
        case .data, .item: return "*/*"
        default: return type.preferredMIMEType
        }
    }

    func documents(_ request: FileDialogRequest, onDismiss: @escaping @MainActor () -> Void, completion: @escaping @MainActor ([URL]?) -> Void) -> Bool {
        let folder = request.canChooseDirectories
        let saving = request.kind == .save || request.exportsFolder
        if request.options != FileDialogOptions() { UnsupportedNotes.shared.add("file dialog options") }
        if folder && (request.allowsMultipleSelection || request.contentTypes.count > 1) {
            UnsupportedNotes.shared.add("file dialog: one folder only")
        }
        var types = request.contentTypes.compactMap(Self.documentMime)
        if !folder && types.count != request.contentTypes.count {
            UnsupportedNotes.shared.add("file dialog: unknown MIME type")
            types = ["*/*"]
        }
        var name = request.defaultFilename ?? "Untitled"
        if (name as NSString).pathExtension.isEmpty, let first = request.contentTypes.first, let suffix = UTType(first)?.preferredFilenameExtension {
            name += "." + suffix
        }
        let action = folder ? (saving ? "exportFolder" : "folder") : (saving ? "save" : "open")
        let options = ["mime": types, "name": [name], "multiple": [String(request.allowsMultipleSelection)]]
        return systemActivity(action, options: options, onDismiss: onDismiss) { values in
            guard let values else { return completion([]) }
            if values.isEmpty { return completion(nil) }
            if saving { completion(values.compactMap { URL(string: $0) }) }
            else { completion(values.map { URL(fileURLWithPath: $0) }) }
        }
    }
}
