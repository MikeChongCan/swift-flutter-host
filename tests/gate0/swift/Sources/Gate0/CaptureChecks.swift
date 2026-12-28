#if os(Android)
import AVFoundation
import CHost
import SwiftUIUIKit
import _SwiftUICore

struct CaptureChecks: View {
    @State private var model: Probe?
    @State private var message = "Waiting for permission"
    @State private var picture: UIImage?
    @State private var passed: Set<String> = []

    var body: some View {
        VStack(spacing: 12) {
            Text(message)
            if let model {
                LiveCamera(model: model).id(model.qr).frame(height: 320)
                HStack {
                    Button(model.qr ? "Photo mode" : "QR mode") { open(!model.qr) }
                    Button("Torch") { model.light() }
                    if !model.qr { Button("Take photo") { model.capture() } }
                }
            } else {
                Button("Retry") { open(false) }
            }
            if let picture { Image(uiImage: picture).resizable().scaledToFit().frame(height: 120) }
        }
        .task {
            Task.detached {
                // Independent of camera hardware and permission.
                await checkPictures()
                checkPDF()
                await checkOCR()
            }
            if await AVCaptureDevice.requestAccess(for: .video) { open(false) }
            else { message = "Camera permission denied" }
        }
        .onDisappear { model?.session.stopRunning(); model = nil }
    }

    private func open(_ qr: Bool) {
        model?.session.stopRunning()
        model = nil
        guard let probe = Probe(qr: qr) else { message = "No rear camera or access"; return }
        probe.report = { name, ok, data in
            message = "\(name) \(ok ? "PASS" : "FAIL")"
            sf_log("GATE capture \(message)")
            if let data { picture = UIImage(data: data) }
            if ok && passed.insert(name).inserted && passed.count == 3 { sf_log("GATE capture DONE 3/3") }
        }
        message = qr ? "Point at a QR code" : "Check rotation, torch and resume"
        model = probe
    }
}

private struct LiveCamera: UIViewRepresentable {
    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }
    let model: Probe
    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        let layer = view.layer as! AVCaptureVideoPreviewLayer
        layer.session = model.session
        layer.videoGravity = .resizeAspectFill
        let session = model.session
        DispatchQueue.global().async { session.startRunning() }
        return view
    }
    func updateUIView(_ view: Preview, context: Context) {}
    static func dismantleUIView(_ view: Preview, coordinator: ()) {
        (view.layer as? AVCaptureVideoPreviewLayer)?.session = nil
    }
}

@MainActor private final class Probe: AVCapturePhotoCaptureDelegate, AVCaptureMetadataOutputObjectsDelegate {
    let qr: Bool
    let session = AVCaptureSession()
    let device: AVCaptureDevice
    let photo = AVCapturePhotoOutput()
    var report: ((String, Bool, Data?) -> Void)?

    init?(qr: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        self.device = device
        self.qr = qr
        session.addInput(input)
        if qr {
            let metadata = AVCaptureMetadataOutput()
            session.addOutput(metadata)
            metadata.metadataObjectTypes = [.qr]
            metadata.setMetadataObjectsDelegate(self, queue: .main)
        } else { session.addOutput(photo) }
    }

    func light() {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            let mode: AVCaptureDevice.TorchMode = device.torchMode == .on ? .off : .on
            device.torchMode = mode
            report?("torch", device.hasTorch && device.torchMode == mode, nil)
        } catch { report?("torch", false, nil) }
    }

    func capture() {
        let angle = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil).videoRotationAngleForHorizonLevelCapture
        photo.connection(with: .video)?.videoRotationAngle = angle
        let options = AVCapturePhotoSettings()
        if photo.supportedFlashModes.contains(.auto) { options.flashMode = .auto }
        photo.capturePhoto(with: options, delegate: self)
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        let bytes = photo.fileDataRepresentation()
        MainActor.assumeIsolated { report?("jpeg", bytes?.starts(with: [255, 216]) == true, bytes) }
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        let read = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue?.isEmpty == false
        MainActor.assumeIsolated { report?("qr", read, nil) }
    }
}
#endif
