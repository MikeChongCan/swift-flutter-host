#if os(Android)
import CHost
import dnssd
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
    private var step = "route"
    private var observer: NSObjectProtocol?

    private func waiting(_ next: String) {
        step = next
        sf_log("GATE network waiting for \(step)")
    }

    var outcome: Int32 { lock.withLock { result } }

    func start() {
        sf_log("GATE network waiting for route")
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self, !finished else { return }
            sf_log("GATE network route \(path.status)")
            guard path.status == .satisfied else { return }
            monitor.cancel()
            discover()
        }
        monitor.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 45) { [weak self] in self?.end(-1) }
    }

    private func discover() {
        waiting("first Bonjour result")
        browser.stateUpdateHandler = { [weak self] state in
            sf_log("GATE network browser \(state)")
            switch state {
            case .waiting(.dns(DNSServiceErrorType(dnssd.kDNSServiceErr_PolicyDenied))): self?.end(-2)
            case .failed: self?.end(-3)
            default: break
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, !attempted, !finished else { return }
            sf_log("GATE network Bonjour results=\(results.count)")
            for result in results {
                guard case .service("Network Gate", _, _, _) = result.endpoint else { continue }
                attempted = true
                browser.cancel()
                connect(result.endpoint, rejecting: true)
                return
            }
            if !results.isEmpty { waiting("matching Bonjour result") }
        }
        browser.start(queue: queue)
    }

    private func connect(_ endpoint: NWEndpoint, rejecting: Bool) {
        let attempt = rejecting ? 1 : 2
        waiting("resolve \(attempt)")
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
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: .init("SwiftHost.Network.preparing"),
            object: nil, queue: nil) { [weak self, weak candidate] note in
            guard let self, let candidate, note.object as? ObjectIdentifier == ObjectIdentifier(candidate),
                  let phase = note.userInfo?["phase"] as? String else { return }
            queue.async { [weak self, weak candidate] in
                guard let self, let candidate, candidate === connection, !finished else { return }
                waiting("\(phase) \(attempt)")
            }
        }
        candidate.stateUpdateHandler = { [weak self, weak candidate] state in
            guard let self, let candidate, candidate === connection, !finished else { return }
            sf_log("GATE network connection \(attempt) \(state)")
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
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if value < 0 {
            sf_log("GATE network \(value == -1 ? "timeout" : "failure") step=\(step) Swift=\(value)")
        }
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
