import AndroidMedia
import Foundation

public enum LAPolicy: Int, Sendable {
    case deviceOwnerAuthenticationWithBiometrics = 1
    case deviceOwnerAuthentication = 2
}

public enum LABiometryType: Int, Sendable {
    case none = 0
    case touchID = 1
    case faceID = 2
}

public let LAErrorDomain = "com.apple.LocalAuthentication"

public struct LAError: CustomNSError, LocalizedError, Sendable {
    public enum Code: Int, Sendable {
        case authenticationFailed = -1
        case userCancel = -2
        case userFallback = -3
        case systemCancel = -4
        case passcodeNotSet = -5
        case biometryNotAvailable = -6
        case biometryNotEnrolled = -7
        case biometryLockout = -8
        case appCancel = -9
        case invalidContext = -10
        case notInteractive = -1004
    }

    public let code: Code
    public init(_ code: Code) { self.code = code }

    public static var errorDomain: String { LAErrorDomain }
    public var errorCode: Int { code.rawValue }
    public var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: errorDescription ?? "Authentication failed."] }

    public var errorDescription: String? {
        switch code {
        case .authenticationFailed: "Authentication failed."
        case .userCancel: "The user canceled authentication."
        case .userFallback: "The user selected the fallback."
        case .systemCancel: "The system canceled authentication."
        case .passcodeNotSet: "A device screen lock has not been set."
        case .biometryNotAvailable: "Strong biometrics are unavailable."
        case .biometryNotEnrolled: "No strong biometric is enrolled."
        case .biometryLockout: "The device locked biometric authentication."
        case .appCancel: "The app canceled authentication."
        case .invalidContext: "This authentication context has been invalidated."
        case .notInteractive: "This context cannot display an authentication prompt."
        }
    }
}

/// Uses the system credential screen or strong biometric prompt for the current activity.
public final class LAContext: NSObject, @unchecked Sendable {
    private enum State: Equatable { case idle, evaluating(Int64), invalid }
    private struct Configuration {
        var reason = ""
        var fallback: String?
        var cancel: String?
        var noninteractive = false
    }
    private struct Status: Decodable {
        let code: Int
        let biometry: Int
    }

    private let lock = NSLock()
    private var state = State.idle
    private var configuration = Configuration()

    public var localizedReason: String {
        get { lock.withLock { configuration.reason } }
        set { lock.withLock { configuration.reason = newValue } }
    }

    public var localizedFallbackTitle: String? {
        get { lock.withLock { configuration.fallback } }
        set { lock.withLock { configuration.fallback = newValue } }
    }

    public var localizedCancelTitle: String? {
        get { lock.withLock { configuration.cancel } }
        set { lock.withLock { configuration.cancel = newValue } }
    }

    public var interactionNotAllowed: Bool {
        get { lock.withLock { configuration.noninteractive } }
        set { lock.withLock { configuration.noninteractive = newValue } }
    }

    private func status(_ policy: LAPolicy) -> Status? {
        guard let data = AndroidMedia.call("auth.status", ["policy": policy.rawValue]) else { return nil }
        return try? JSONDecoder().decode(Status.self, from: data)
    }

    public var biometryType: LABiometryType {
        guard let type = status(.deviceOwnerAuthenticationWithBiometrics)?.biometry else { return .none }
        return LABiometryType(rawValue: type) ?? .none
    }

    public func canEvaluatePolicy(_ policy: LAPolicy, error: UnsafeMutablePointer<NSError?>?) -> Bool {
        if lock.withLock({ state == .invalid }) {
            error?.pointee = LAError(.invalidContext) as NSError
            return false
        }
        let code = status(policy)?.code ?? LAError.Code.biometryNotAvailable.rawValue
        guard code != 0 else {
            error?.pointee = nil
            return true
        }
        error?.pointee = LAError(LAError.Code(rawValue: code) ?? .authenticationFailed) as NSError
        return false
    }

    public func evaluatePolicy(_ policy: LAPolicy, localizedReason: String, reply: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        let id = AndroidMedia.allocateListenerID()
        let settings: Result<Configuration, LAError> = lock.withLock {
            guard state != .invalid else { return .failure(LAError(.invalidContext)) }
            guard state == .idle, !configuration.noninteractive else { return .failure(LAError(.notInteractive)) }
            state = .evaluating(id)
            return .success(configuration)
        }
        DispatchQueue.main.async {
            guard case .success(let config) = settings else {
                if case .failure(let error) = settings { reply(false, error) }
                return
            }
            guard self.lock.withLock({ self.state == .evaluating(id) }) else {
                reply(false, LAError(.appCancel))
                return
            }

            let reason = localizedReason.isEmpty ? config.reason : localizedReason
            AndroidMedia.listeners[id] = { code, _ in
                AndroidMedia.listeners[id] = nil
                let completed = self.lock.withLock {
                    guard self.state == .evaluating(id) else { return false }
                    self.state = .idle
                    return true
                }
                if !completed {
                    reply(false, LAError(.appCancel))
                } else if code == 0 {
                    reply(true, nil)
                } else {
                    reply(false, LAError(LAError.Code(rawValue: Int(code)) ?? .authenticationFailed))
                }
            }
            guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                print("LAContext: the system prompt needs a nonempty reason")
                AndroidMedia.listeners[id]?(Int32(LAError.Code.notInteractive.rawValue), nil)
                return
            }
            if AndroidMedia.call("auth.start", [
                "id": id, "policy": policy.rawValue, "reason": reason,
                "cancel": config.cancel ?? "", "fallback": config.fallback ?? "",
            ]) == nil {
                AndroidMedia.listeners[id]?(Int32(LAError.Code.notInteractive.rawValue), nil)
            }
        }
    }

    public func evaluatePolicy(_ policy: LAPolicy, localizedReason: String) async throws -> Bool {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                evaluatePolicy(policy, localizedReason: localizedReason) { success, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: success) }
                }
            }
        } onCancel: {
            self.invalidate()
        }
    }

    public func invalidate() {
        let previous = lock.withLock {
            let old = state
            state = .invalid
            return old
        }
        guard case .evaluating(let id) = previous else { return }
        DispatchQueue.main.async {
            _ = AndroidMedia.call("auth.cancel", ["id": id])
            AndroidMedia.listeners[id]?(Int32(LAError.Code.appCancel.rawValue), nil)
        }
    }

    @available(*, unavailable, message: "Android does not expose reusable biometric authentication state to apps.")
    public var touchIDAuthenticationAllowableReuseDuration: TimeInterval { fatalError() }
}
