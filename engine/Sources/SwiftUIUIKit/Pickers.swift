import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
import _SwiftUICore

@MainActor
public protocol UIDocumentPickerDelegate: AnyObject {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL])
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController)
}

extension UIDocumentPickerDelegate {
    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {}
    public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {}
}

public enum UIDocumentPickerMode: Int, Sendable { case `import`, open }

/// Opens the system's file dialog when it appears, as `fileImporter` does, and closes its sheet after the answer, as on iOS. A backend without one reports that, and the picker counts as cancelled.
open class UIDocumentPickerViewController: UIViewController, SystemController {
    private var request: FileDialogRequest
    private var isAsking = false
    open weak var delegate: (any UIDocumentPickerDelegate)?

    /// Android returns a cache copy in both modes.
    public init(forOpeningContentTypes contentTypes: [UTType], asCopy: Bool = false) {
        request = FileDialogRequest(kind: .open, contentTypes: contentTypes.map(\.identifier), canChooseDirectories: contentTypes.contains { $0.conforms(to: .directory) })
        super.init(nibName: nil, bundle: nil)
        #if os(Android)
        if !asCopy { note("UIDocumentPickerViewController: cache copy instead of opening in place") }
        #else
        if asCopy { note("UIDocumentPickerViewController asCopy") }
        #endif
    }

    public convenience init(documentTypes: [String], in mode: UIDocumentPickerMode) {
        let types = documentTypes.compactMap { UTType($0) }
        if types.count != documentTypes.count { note("UIDocumentPickerViewController document type") }
        self.init(forOpeningContentTypes: types, asCopy: mode == .import)
    }

    open var directoryURL: URL? {
        get { request.options.defaultDirectory }
        set { request.options.defaultDirectory = newValue }
    }

    open var allowsMultipleSelection: Bool {
        get { request.allowsMultipleSelection }
        set { request.allowsMultipleSelection = newValue }
    }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let backend = view.window?.graph?._backend { show(using: backend) }
    }

    func show(using backend: any RenderBackend) {
        guard !isAsking else { return }
        isAsking = true
        backend.presentFileDialog(request) { [self] urls in
            isAsking = false
            if let urls, !urls.isEmpty { delegate?.documentPicker(self, didPickDocumentsAt: urls) } else { delegate?.documentPickerWasCancelled(self) }
            closeSheet?()
        }
    }
}

@MainActor
public protocol UIImagePickerControllerDelegate: AnyObject {
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any])
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController)
}

extension UIImagePickerControllerDelegate {
    public func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {}
    public func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {}
}

/// There is no camera and no photo library here: no source is available, and a picker that is shown all the same is reported and cancelled.
open class UIImagePickerController: UINavigationController {
    public enum SourceType: Int, Sendable { case photoLibrary, camera, savedPhotosAlbum }

    public struct InfoKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let originalImage = InfoKey(rawValue: "UIImagePickerControllerOriginalImage")
    }

    open class func isSourceTypeAvailable(_ sourceType: SourceType) -> Bool {
        note("UIImagePickerController")
        return false
    }

    open var sourceType = SourceType.photoLibrary
    open weak var delegate: (any UIImagePickerControllerDelegate & UINavigationControllerDelegate)?

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        note("UIImagePickerController")
        delegate?.imagePickerControllerDidCancel(self)
    }
}
