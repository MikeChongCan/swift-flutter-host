@_exported import Foundation
import AndroidMedia
import SwiftUIUIKit
import _SwiftUICore

public enum AVMediaType: Sendable { case video }
public enum AVAuthorizationStatus: Sendable { case authorized, notDetermined, denied, restricted }
public enum AVLayerVideoGravity { case resizeAspect, resizeAspectFill }
private enum CaptureError: Error { case unavailable }

@MainActor private func number(_ action: String, _ id: Int64 = -1) -> Int? {
    AndroidMedia.call("camera." + action, ["id": id]).flatMap { Int(String(decoding: $0, as: UTF8.self)) }
}

@MainActor public final class AVCaptureDevice {
    public enum FlashMode { case off, auto }
    public enum TorchMode { case off, on }

    public static func authorizationStatus(for type: AVMediaType) -> AVAuthorizationStatus {
        switch number("status") {
        case 1: .authorized
        case 0: .notDetermined
        case 2: .denied
        default: .restricted
        }
    }

    private static var requests: [CheckedContinuation<Bool, Never>] = []
    public static func requestAccess(for type: AVMediaType) async -> Bool {
        if authorizationStatus(for: type) == .authorized { return true }
        return await withCheckedContinuation { continuation in
            requests.append(continuation)
            guard requests.count == 1 else { return }
            AndroidMedia.listeners[-1] = { kind, _ in
                AndroidMedia.listeners[-1] = nil
                let waiting = requests
                requests.removeAll()
                for request in waiting { request.resume(returning: kind == 1) }
            }
            if number("request") == nil { AndroidMedia.listeners[-1]?(0, nil) }
        }
    }

    public static func `default`(for type: AVMediaType) -> AVCaptureDevice? {
        number("available") == 1 ? AVCaptureDevice() : nil
    }

    fileprivate weak var session: AVCaptureSession?
    public var hasTorch: Bool { number("flash") == 1 }
    private var locked = false
    public func lockForConfiguration() throws {
        guard !locked, session?.active == true else { throw CaptureError.unavailable }
        locked = true
    }
    public func unlockForConfiguration() { locked = false }
    public var torchMode: TorchMode {
        get { number("torch", session?.id ?? -1) == 1 ? .on : .off }
        set {
            guard locked, let session, AndroidMedia.call("camera.light", ["id": session.id, "on": newValue == .on]) != nil else {
                print("AVCaptureDevice: torch unavailable")
                return
            }
        }
    }

    @MainActor public final class RotationCoordinator {
        private let device: AVCaptureDevice
        public init(device: AVCaptureDevice, previewLayer: AVCaptureVideoPreviewLayer?) { self.device = device }
        public var videoRotationAngleForHorizonLevelCapture: CGFloat {
            CGFloat(number("angle", device.session?.id ?? -1) ?? 0)
        }
    }
}

@MainActor public final class AVCaptureDeviceInput {
    public let device: AVCaptureDevice
    public init(device: AVCaptureDevice) throws {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { throw CaptureError.unavailable }
        self.device = device
    }
}

@MainActor public final class AVCaptureVideoPreviewLayer: CALayer, _TextureLayer {
    public var videoGravity: AVLayerVideoGravity = .resizeAspect
    public var session: AVCaptureSession? {
        didSet {
            guard oldValue !== session else { return }
            oldValue?.detach()
            session?.attach()
        }
    }
    public var _textureID: Int { session?.textureID ?? -1 }
    public var _textureFill: Bool { videoGravity == .resizeAspectFill }
    isolated deinit { session?.detach() }
}

@MainActor public final class AVCaptureConnection {
    public fileprivate(set) var isActive = false
    public var videoRotationAngle: CGFloat = 0
    public func isVideoRotationAngleSupported(_ angle: CGFloat) -> Bool {
        [0, 90, 180, 270].contains(angle)
    }
}

@MainActor public class AVCaptureOutput {
    fileprivate let video = AVCaptureConnection()
    fileprivate weak var session: AVCaptureSession?
    public func connection(with type: AVMediaType) -> AVCaptureConnection? { session == nil ? nil : video }
}

public class AVMetadataObject {
    public enum ObjectType { case qr }
}
public final class AVMetadataMachineReadableCodeObject: AVMetadataObject {
    public let stringValue: String?
    fileprivate init(_ value: String) { stringValue = value }
}
public protocol AVCaptureMetadataOutputObjectsDelegate: AnyObject {
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection)
}
@MainActor public final class AVCaptureMetadataOutput: AVCaptureOutput {
    public override init() { super.init() }
    public var metadataObjectTypes: [AVMetadataObject.ObjectType] = []
    public var availableMetadataObjectTypes: [AVMetadataObject.ObjectType] { [.qr] }
    fileprivate weak var delegate: AVCaptureMetadataOutputObjectsDelegate?
    public func setMetadataObjectsDelegate(_ delegate: AVCaptureMetadataOutputObjectsDelegate?, queue: DispatchQueue?) {
        if delegate != nil && queue !== DispatchQueue.main { print("AVCaptureMetadataOutput: callbacks use the main queue") }
        self.delegate = delegate
    }
}

public final class AVCapturePhotoSettings {
    public init() {}
    public var flashMode: AVCaptureDevice.FlashMode = .off
}
public final class AVCapturePhoto {
    fileprivate let data: Data?
    fileprivate init(_ data: Data?) { self.data = data }
    public func fileDataRepresentation() -> Data? { data }
}
public protocol AVCapturePhotoCaptureDelegate: AnyObject {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?)
}
@MainActor public final class AVCapturePhotoOutput: AVCaptureOutput {
    public override init() { super.init() }
    public var supportedFlashModes: [AVCaptureDevice.FlashMode] {
        number("autoFlash") == 1 ? [.off, .auto] : [.off]
    }
    private var pending: AVCapturePhotoCaptureDelegate?
    public func capturePhoto(with settings: AVCapturePhotoSettings, delegate: AVCapturePhotoCaptureDelegate) {
        guard pending == nil, video.isActive, let session, video.isVideoRotationAngleSupported(video.videoRotationAngle) else {
            delegate.photoOutput(self, didFinishProcessingPhoto: AVCapturePhoto(nil), error: CaptureError.unavailable)
            return
        }
        pending = delegate
        if AndroidMedia.call("camera.take", ["id": session.id, "angle": Int(video.videoRotationAngle),
                                             "flash": settings.flashMode == .auto]) == nil { finish(nil) }
    }
    fileprivate func finish(_ data: Data?) {
        let delegate = pending
        pending = nil
        delegate?.photoOutput(self, didFinishProcessingPhoto: AVCapturePhoto(data), error: data == nil ? CaptureError.unavailable : nil)
    }
}

@MainActor public final class AVCaptureSession {
    public enum Preset { case photo }
    public var sessionPreset: Preset = .photo
    public private(set) var inputs: [AVCaptureDeviceInput] = []
    private var output: AVCaptureOutput?
    // Flutter texture IDs restart in each engine. Camera commands and queued
    // callbacks need a process-unique stream ID even when textures coincide.
    private static var nextStream: Int64 = 0
    fileprivate var textureID = -1
    fileprivate var id: Int64 = -1
    fileprivate var active: Bool { output?.video.isActive == true }
    private var configuring = false
    private let lock = NSLock()
    private nonisolated(unsafe) var requested = false
    public init() {}
    public func beginConfiguration() { configuring = true }
    public func commitConfiguration() { configuring = false; if isRunning { start() } }
    public func canAddInput(_ input: AVCaptureDeviceInput) -> Bool { inputs.isEmpty && input.device.session == nil }
    public func canAddOutput(_ output: AVCaptureOutput) -> Bool { self.output == nil && output.session == nil }
    public func addInput(_ input: AVCaptureDeviceInput) {
        guard canAddInput(input) else { print("AVCaptureSession: one rear input supported"); return }
        inputs.append(input)
        input.device.session = self
    }
    public func addOutput(_ output: AVCaptureOutput) {
        guard canAddOutput(output) else { print("AVCaptureSession: one output supported"); return }
        self.output = output
        output.session = self
    }

    // Camera2 opens asynchronously. The connection becomes active only after configuration.
    public nonisolated var isRunning: Bool { lock.withLock { requested } }
    public nonisolated func startRunning() {
        lock.withLock { requested = true }
        DispatchQueue.main.async { self.start() }
    }
    public nonisolated func stopRunning() {
        lock.withLock { requested = false }
        DispatchQueue.main.async {
            if self.id >= 0 { _ = number("stop", self.id) }
            self.inactive()
        }
    }
    private func start() {
        guard isRunning, !configuring else { return }
        guard id >= 0, !inputs.isEmpty, let output,
              AndroidMedia.call("camera.start", ["id": id, "qr": output is AVCaptureMetadataOutput]) != nil else {
            print("AVCaptureSession: cannot start capture")
            lock.withLock { requested = false }
            return
        }
    }
    private func inactive() {
        output?.video.isActive = false
        (output as? AVCapturePhotoOutput)?.finish(nil)
    }
    fileprivate func detach() {
        guard id >= 0 else { return }
        AndroidMedia.listeners[id] = nil
        _ = number("release", id)
        id = -1
        textureID = -1
        inactive()
    }
    fileprivate func attach() {
        detach()
        Self.nextStream += 1
        guard let texture = number("create", Self.nextStream), texture >= 0 else { return }
        id = Self.nextStream
        textureID = texture
        AndroidMedia.listeners[id] = { [weak self] kind, data in
            guard let self else { return }
            switch kind {
            case 1: output?.video.isActive = isRunning
            case 2: (output as? AVCapturePhotoOutput)?.finish(data)
            case 3:
                guard active, isRunning, let metadata = output as? AVCaptureMetadataOutput,
                      metadata.metadataObjectTypes.contains(.qr), let data, let value = String(data: data, encoding: .utf8) else { return }
                metadata.delegate?.metadataOutput(metadata, didOutput: [AVMetadataMachineReadableCodeObject(value)], from: metadata.video)
            default: inactive()
            }
        }
        if isRunning { start() }
    }
}
