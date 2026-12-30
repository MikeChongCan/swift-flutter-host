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

    @available(*, unavailable, message: "Use the programmatic initializer")
    public required init?(coder: NSCoder) { return nil }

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

/// The system camera writes the original image. Use PhotosPicker for the library.
open class UIImagePickerController: UINavigationController, SystemController {
    public enum SourceType: Int, Sendable { case photoLibrary, camera, savedPhotosAlbum }

    public struct InfoKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let originalImage = InfoKey(rawValue: "UIImagePickerControllerOriginalImage")
    }

    open class func isSourceTypeAvailable(_ sourceType: SourceType) -> Bool {
        #if os(Android)
        if sourceType == .camera {
            return ViewGraph._live.last?._backend?.systemActivity("hasCamera", options: [:], completion: { _ in }) == true
        }
        #endif
        note("UIImagePickerController")
        return false
    }

    open var sourceType = SourceType.photoLibrary
    open var allowsEditing = false
    open var mediaTypes = ["public.image"]
    open weak var delegate: (any UIImagePickerControllerDelegate & UINavigationControllerDelegate)?
    private var showing = false
    override var drawsItself: Bool { false }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let backend = view.window?.graph?._backend { show(using: backend) }
    }

    func show(using backend: any RenderBackend) {
        guard !showing else { return }
        showing = true
        if allowsEditing { note("UIImagePickerController allowsEditing") }
        if mediaTypes != ["public.image"] { note("UIImagePickerController: only photos") }
        guard sourceType == .camera, mediaTypes.contains("public.image"),
              backend.systemActivity("camera", options: [:], completion: { [self] result in
            guard let path = result?.first else {
                if result == nil { note("UIImagePickerController capture failed") }
                return finish(nil)
            }
            if path == "denied" {
                note("UIImagePickerController camera permission denied")
                return finish(nil)
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let url = URL(fileURLWithPath: path)
                let image = (try? Data(contentsOf: url)).flatMap { UIImage(data: $0) }
                try? FileManager.default.removeItem(at: url)
                DispatchQueue.main.async { [self] in
                    if image == nil { note("UIImagePickerController invalid picture") }
                    finish(image)
                }
            }
        }) else {
            note("UIImagePickerController")
            return finish(nil)
        }
    }

    private func finish(_ image: UIImage?) {
        showing = false
        if let image { delegate?.imagePickerController(self, didFinishPickingMediaWithInfo: [.originalImage: image]) }
        else { delegate?.imagePickerControllerDidCancel(self) }
        closeSheet?()
    }
}
