import Foundation
import _SwiftUICore

// The names of PostHog's SDK for iOS that apps use, so that their files compile on Android and Windows. Nothing is recorded, stored or sent.
// What the SDK would record or send is reported instead (`UnsupportedNotes`; the backend shows each name once).

/// What the SDK would record by itself. Defaults as in the SDK.
public final class PostHogConfig {
    public static let defaultHost = "https://us.i.posthog.com"

    public let projectToken: String
    public let host: URL

    public var captureApplicationLifecycleEvents = true
    public var captureScreenViews = true
    public var captureElementInteractions = false
    public var sessionReplay = false
    public let sessionReplayConfig = PostHogSessionReplayConfig()
    public var preloadFeatureFlags = true
    public var surveys = true
    /// True: no event would be sent and no session recorded, so neither is reported.
    public var optOut = false

    /// An empty or invalid `host` is the default one.
    public init(projectToken: String, host: String = defaultHost) {
        self.projectToken = projectToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        self.host = (host.isEmpty ? nil : URL(string: host)) ?? URL(string: Self.defaultHost)!
    }

    /// The flags cannot be read with the names here. The SDK loads them also for a user who has opted out.
    fileprivate var flags: [String] { preloadFeatureFlags ? ["PostHogConfig.preloadFeatureFlags"] : [] }

    fileprivate var automatic: [String] {
        [
            ("captureApplicationLifecycleEvents", captureApplicationLifecycleEvents), ("captureScreenViews", captureScreenViews),
            ("captureElementInteractions", captureElementInteractions), ("sessionReplay", sessionReplay),
            ("surveys", surveys),
        ].filter(\.1).map { "PostHogConfig.\($0.0)" }
    }
}

/// How a session would be recorded. `PostHogConfig.sessionReplay` is what is reported.
public final class PostHogSessionReplayConfig {
    public var screenshotMode = false
    public var maskAllTextInputs = true
    public var maskAllImages = true
    public var maskAllSandboxedViews = true
    public var captureNetworkTelemetry = true
    public var captureLogs = false
}

/// Any thread may use it. As the SDK, it takes no event before `setup`, without a token, and after `optOut`: then none is reported either.
public final class PostHogSDK: @unchecked Sendable {
    public static let shared = PostHogSDK()

    private let lock = NSLock()
    /// Nil before `setup`.
    private var config: PostHogConfig?

    init() {}

    /// Counts once. Reports what `config` turns on.
    public func setup(_ config: PostHogConfig) {
        lock.withLock {
            guard self.config == nil, !config.projectToken.isEmpty else { return }
            self.config = config
            (config.flags + (config.optOut ? [] : config.automatic)).forEach(UnsupportedNotes.shared.add)
        }
    }

    /// Reported: the event is not sent.
    public func capture(_ event: String) { capture(event, properties: nil) }

    /// Reported: the event is not sent.
    public func capture(_ event: String, properties: [String: Any]? = nil) { wouldSend("PostHogSDK.capture") }

    /// Reported: the user is not sent.
    public func identify(_ distinctId: String, userProperties: [String: Any]? = nil) {
        if !distinctId.isEmpty { wouldSend("PostHogSDK.identify") }
    }

    /// The SDK adds them to each event. There are none, so they are not kept.
    public func register(_ properties: [String: Any]) {}

    /// The SDK forgets the user and the registered properties, and sends no event. Nothing of them is kept here.
    public func reset() {}

    /// Reports what the configuration turns on, if the user was opted out until now.
    public func optIn() {
        lock.withLock {
            guard let config, config.optOut else { return }
            config.optOut = false
            config.automatic.forEach(UnsupportedNotes.shared.add)
        }
    }

    /// Until `optIn` or the end of the app: unlike the SDK's it is not stored. Nothing is ever sent, so only the reports come back.
    public func optOut() { lock.withLock { config?.optOut = true } }

    private func wouldSend(_ api: String) {
        if lock.withLock({ config?.optOut == false }) { UnsupportedNotes.shared.add(api) }
    }
}

extension View {
    /// The view itself. In the SDK it hides the view in recorded sessions; here no session is recorded, so there is nothing to hide or to report.
    public func postHogMask(_ isEnabled: Bool = true) -> some View { self }
}
