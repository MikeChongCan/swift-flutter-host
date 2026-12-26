import Foundation
@testable import PostHog
import Testing
import _SwiftUICore

/// One after the other: the list of reports is shared.
@Suite(.serialized) struct PostHogTests {
    private func reports(_ action: () throws -> Void) rethrows -> [String] {
        _ = UnsupportedNotes.shared.take()
        try action()
        return UnsupportedNotes.shared.take()
    }

    /// With all that records by itself turned off.
    private func quiet(_ token: String = "phc_test") -> PostHogConfig {
        let config = PostHogConfig(projectToken: token, host: "https://example.com")
        config.captureApplicationLifecycleEvents = false
        config.captureScreenViews = false
        config.preloadFeatureFlags = false
        config.surveys = false
        return config
    }

    @Test func whatWouldBeSentIsReportedOnce() {
        let sdk = PostHogSDK()
        #expect(reports { sdk.setup(quiet()) } == [])
        #expect(reports {
            for name in ["a", "b"] { sdk.capture(name) }
            sdk.capture("c", properties: ["d": 1])
        } == ["PostHogSDK.capture"])
        #expect(reports { sdk.identify("user", userProperties: ["a": "b"]) } == ["PostHogSDK.identify"])
        #expect(reports { sdk.identify("") } == [], "the SDK refuses it")
        #expect(reports {
            sdk.register(["a": 1])
            sdk.reset()
        } == [], "no events in the SDK either")
    }

    @Test func whatTheConfigurationTurnsOnIsReported() {
        let config = quiet()
        config.sessionReplay = true
        config.captureApplicationLifecycleEvents = true
        #expect(reports { PostHogSDK().setup(config) } == ["PostHogConfig.captureApplicationLifecycleEvents", "PostHogConfig.sessionReplay"])
        #expect(reports { PostHogSDK().setup(PostHogConfig(projectToken: "phc_test")) } == [
            "PostHogConfig.captureApplicationLifecycleEvents", "PostHogConfig.captureScreenViews", "PostHogConfig.preloadFeatureFlags", "PostHogConfig.surveys",
        ], "the defaults of the SDK")
    }

    @Test func withoutSetupOrATokenThereIsNothingToSend() {
        let sdk = PostHogSDK()
        #expect(reports { sdk.capture("a") } == [])
        let empty = PostHogConfig(projectToken: " \n")
        #expect(empty.projectToken == "")
        #expect(reports {
            sdk.setup(empty)
            sdk.capture("a")
            sdk.optIn()
            sdk.identify("user")
        } == [])
        sdk.setup(quiet())
        #expect(reports { sdk.capture("a") } == ["PostHogSDK.capture"], "a setup without a token does not count")
    }

    @Test func aUserWhoOptedOutSendsNoEvents() {
        let sdk = PostHogSDK(), config = quiet()
        config.optOut = true
        config.sessionReplay = true
        #expect(reports {
            sdk.setup(config)
            sdk.capture("a")
            sdk.identify("user")
        } == [])
        #expect(reports { sdk.optIn() } == ["PostHogConfig.sessionReplay"])
        #expect(reports { sdk.optIn() } == [])
        let flags = quiet()
        (flags.optOut, flags.preloadFeatureFlags) = (true, true)
        #expect(reports { PostHogSDK().setup(flags) } == ["PostHogConfig.preloadFeatureFlags"], "the SDK loads them all the same")
        #expect(reports { sdk.capture("a") } == ["PostHogSDK.capture"])
        #expect(reports {
            sdk.optOut()
            sdk.capture("a")
        } == [])
    }

    @Test func onlyTheFirstSetupCounts() {
        let sdk = PostHogSDK(), second = quiet()
        sdk.setup(quiet())
        second.sessionReplay = true
        #expect(reports { sdk.setup(second) } == [])
    }

    @Test func anEmptyOrBrokenHostIsTheDefaultOne() {
        #expect(quiet().host.absoluteString == "https://example.com")
        for host in ["", "  ", "http://["] { #expect(PostHogConfig(projectToken: "a", host: host).host.absoluteString == PostHogConfig.defaultHost) }
        #expect(PostHogConfig(projectToken: "a").host.absoluteString == PostHogConfig.defaultHost)
    }

    @Test func everyThreadMayUseIt() async {
        let sdk = PostHogSDK()
        sdk.setup(quiet())
        _ = UnsupportedNotes.shared.take()
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<100 { group.addTask { index.isMultiple(of: 2) ? sdk.capture("a") : index.isMultiple(of: 3) ? sdk.optOut() : sdk.optIn() } }
        }
        sdk.optIn()
        #expect(reports { sdk.capture("a") } == ["PostHogSDK.capture"])
    }

    @MainActor @Test func aMaskedViewIsTheViewItself() {
        let text = Text("secret")
        var masked: [Any] = []
        let reported = reports { masked = [text.postHogMask(), text.postHogMask(false)] }
        #expect(masked.map { $0 as? Text } == [text, text])
        #expect(reported == [], "there is no recording that could show it")
    }
}
