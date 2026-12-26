import Foundation

/// Environment hook to the backend's way to show a file (`quickLookPreview`).
public struct FilePreviewPresenter: @unchecked Sendable {
    let action: @MainActor (URL, @escaping @MainActor (Bool) -> Void) -> Void
    /// `completion`: whether something shows the file.
    @MainActor public func present(_ file: URL, completion: @escaping @MainActor (Bool) -> Void) { action(file, completion) }
}

private struct FilePreviewKey: EnvironmentKey {
    static let defaultValue = FilePreviewPresenter { _, completion in completion(false) }
}

extension EnvironmentValues {
    public var _filePreview: FilePreviewPresenter {
        get { self[FilePreviewKey.self] }
        set { self[FilePreviewKey.self] = newValue }
    }
}

extension RenderBackend {
    public func previewFile(_ file: URL, completion: @escaping @MainActor (Bool) -> Void) {
        UnsupportedNotes.shared.add("quickLookPreview")
        completion(false)
    }
}
