#if os(Android)
import Foundation
import Network
import Security

/// A fresh TLS fixture advertises on the test LAN. No application bytes are sent.
private final class NetworkCheck: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Int32 = 0
    private let queue = DispatchQueue(label: "network.check")
    private let monitor = NWPathMonitor()
    private let browser = NWBrowser(for: .bonjour(type: "_swiftcheck._tcp", domain: nil), using: .tcp)
    private var connection: NWConnection?
    private var leaf: Data?
    private var attempted = false
    private var finished = false

    var outcome: Int32 { lock.withLock { result } }

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self, path.status == .satisfied, !finished else { return }
            monitor.cancel()
            discover()
        }
        monitor.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 45) { [weak self] in self?.end(-1) }
    }

    private func discover() {
        browser.stateUpdateHandler = { [weak self] state in
            switch state {
            case .waiting(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))): self?.end(-2)
            case .failed: self?.end(-3)
            default: break
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, !attempted, !finished else { return }
            for result in results {
                guard case .service("Network Gate", _, _, _) = result.endpoint else { continue }
                attempted = true
                browser.cancel()
                connect(result.endpoint, rejecting: true)
                return
            }
        }
        browser.start(queue: queue)
    }

    private func connect(_ endpoint: NWEndpoint, rejecting: Bool) {
        let options = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_verify_block(options.securityProtocolOptions, { [weak self] _, reference, reply in
            let trust = sec_trust_copy_ref(reference).takeRetainedValue()
            guard let self, !finished, let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                  let first = chain.first else { reply(false); return }
            let der = SecCertificateCopyData(first)
            if rejecting { leaf = der }
            reply(!rejecting && !der.isEmpty && der == leaf)
        }, queue)
        let candidate = NWConnection(to: endpoint, using: NWParameters(tls: options))
        connection = candidate
        candidate.stateUpdateHandler = { [weak self, weak candidate] state in
            guard let self, let candidate, candidate === connection, !finished else { return }
            switch state {
            case .failed(.tls) where rejecting && leaf?.isEmpty == false:
                candidate.cancel()
                connect(endpoint, rejecting: false)
            case .ready:
                end(!rejecting && candidate.currentPath?.status == .satisfied ? 1 : -4)
            case .waiting:
                end(candidate.currentPath?.unsatisfiedReason == .localNetworkDenied ? -2 : -5)
            case .failed: end(rejecting ? -6 : -7)
            default: break
            }
        }
        candidate.start(queue: queue)
    }

    private func end(_ value: Int32) {
        guard !finished else { return }
        finished = true
        monitor.cancel()
        browser.cancel()
        connection?.cancel()
        connection = nil
        lock.withLock { result = value }
    }
}

private let networkCheck = NetworkCheck()

@_cdecl("gate0_local_network")
public func gate0LocalNetwork(_ start: Int32) -> Int32 {
    if start != 0 { networkCheck.start() }
    return networkCheck.outcome
}
#endif
