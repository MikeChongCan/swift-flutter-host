import Foundation

/// The certificates offered by a peer, leaf first. Their presence alone says
/// nothing about trust. The verifier decides whether this peer is acceptable.
public final class SecTrust: Sendable {
    fileprivate let certificates: [SecCertificate]

    public init(derChain: [Data]) {
        certificates = derChain.map(SecCertificate.init)
    }
}

public struct SecCertificate: Sendable {
    fileprivate let der: Data
}

public func SecTrustCopyCertificateChain(_ trust: SecTrust) -> [Any]? {
    trust.certificates.isEmpty ? nil : trust.certificates
}

public func SecCertificateCopyData(_ certificate: SecCertificate) -> Data {
    certificate.der
}
