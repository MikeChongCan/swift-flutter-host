#if os(Android)
import AVFoundation
import Foundation
import ImageIO
import Network
import PDFKit
import PinnedHTTPS
import Security
import Vision

// Export the probes so the release linker must retain the calls even when CI
// only builds the library. On a device, initialize the Android plugin first.
@_cdecl("everything_keychain")
public func everythingKeychain() -> Int32 {
    var bytes = Data(count: 16)
    let random = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress) }
    guard random == errSecSuccess else { return random }
    let item: [String: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "archive-test",
                               kSecAttrAccount: UUID().uuidString]
    var insertion = item
    insertion[kSecValueData] = bytes
    let added = SecItemAdd(insertion, nil)
    guard added == errSecSuccess else { return added }

    var query = item
    query[kSecReturnData] = true
    var result: Security.CFTypeRef?
    let read = SecItemCopyMatching(query, &result)
    let deleted = SecItemDelete(item)
    guard read == errSecSuccess else { return read }
    return result as? Data == bytes ? deleted : errSecDecode
}

// Call from Dart on the main thread. Reading permission does not open the camera.
@_cdecl("everything_camera")
public func everythingCamera() -> Int32 {
    MainActor.assumeIsolated { AVCaptureDevice.authorizationStatus(for: .video) == .authorized ? 1 : 0 }
}

@_cdecl("everything_pdf")
public func everythingPDF(_ bytes: UnsafePointer<UInt8>, _ count: Int) -> Int {
    guard count > 0 else { return -1 }
    return PDFDocument(data: Data(bytes: bytes, count: count))?.pageCount ?? -1
}

@_cdecl("everything_recognize")
public func everythingRecognize(_ bytes: UnsafePointer<UInt8>, _ count: Int) -> Int {
    guard count > 0, let source = CGImageSourceCreateWithData(Data(bytes: bytes, count: count), nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return -1 }
    let request = VNRecognizeTextRequest()
    do {
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results?.count ?? -1
    } catch {
        return -1
    }
}

// Both completion functions run on a worker thread.
@_cdecl("everything_network")
public func everythingNetwork(_ complete: @escaping @Sendable @convention(c) (Int32) -> Void) {
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { path in
        monitor.cancel()
        complete(path.status == .satisfied ? 1 : 0)
    }
    monitor.start(queue: .global())
}

private final class RejectPeer: PinnedHTTPS.URLSessionDelegate {
    func urlSession(_ session: PinnedHTTPS.URLSession, didReceive challenge: PinnedHTTPS.URLAuthenticationChallenge) async
        -> (PinnedHTTPS.URLSession.AuthChallengeDisposition, PinnedHTTPS.URLCredential?) {
        (.cancelAuthenticationChallenge, nil)
    }
}

@_cdecl("everything_pinned")
public func everythingPinned(_ complete: @escaping @Sendable @convention(c) (Int32) -> Void) {
    Task {
        let session = PinnedHTTPS.URLSession(configuration: .ephemeral, delegate: RejectPeer())
        defer { session.finishTasksAndInvalidate() }
        // The pinned client must refuse a cleartext URL before opening a socket.
        let request = PinnedHTTPS.URLRequest(url: URL(string: "http://127.0.0.1/")!)
        do {
            _ = try await session.data(for: request)
            complete(0)
        } catch {
            complete((error as? URLError)?.code == .badURL ? 1 : 0)
        }
    }
}
#endif
