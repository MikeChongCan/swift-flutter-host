import SwiftUI
import UIKit

private struct Viewport: Encodable {
    let name: String
    let width, height: CGFloat
    let rtl, largeText: Bool
    let compactWidth, compactHeight: Bool

    init(_ name: String, _ width: CGFloat, _ height: CGFloat, rtl: Bool = false, largeText: Bool = false,
         compactWidth: Bool = true, compactHeight: Bool = false) {
        self.name = name
        self.width = width
        self.height = height
        self.rtl = rtl
        self.largeText = largeText
        self.compactWidth = compactWidth
        self.compactHeight = compactHeight
    }

    static let all = [
        Viewport("phone-narrow", 320, 640),
        Viewport("phone", 393, 752),
        Viewport("phone-wide-rtl", 430, 820, rtl: true),
        Viewport("phone-large-text", 393, 752, largeText: true),
        Viewport("phone-landscape", 740, 375, compactWidth: false, compactHeight: true),
        Viewport("tablet", 1024, 768, compactWidth: false),
        Viewport("tablet-split", 375, 768),
        Viewport("fold-cover", 344, 780),
        Viewport("fold-open", 700, 780, compactWidth: false),
        Viewport("fold-open-rtl-large-text", 700, 780, rtl: true, largeText: true, compactWidth: false),
    ]
}

private struct Recording: Encodable {
    let osVersion: String
    let scale: CGFloat
    let screens: [String]
    let viewports: [Viewport]
    let measurements: [String: [String: [String: [CGFloat]]]]
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = RecorderScene.self
        return configuration
    }
}

final class RecorderScene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let parent = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = parent
        window.makeKeyAndVisible()
        self.window = window
        Task { await record(in: parent, scale: window.traitCollection.displayScale) }
    }

    private func record(in parent: UIViewController, scale: CGFloat) async {
        let documents = URL.documentsDirectory
        do {
            var measurements: [String: [String: [String: [CGFloat]]]] = [:]
            for viewport in Viewport.all {
                for screen in LayoutScreen.allCases {
                    let samples = await sample(screen, viewport, in: parent)
                    guard samples["viewport"] != nil, samples["content"] != nil, samples.count >= 3 else {
                        throw RecordingError.missing("\(viewport.name)/\(screen.rawValue) only reported \(samples.keys.sorted())")
                    }
                    measurements[viewport.name, default: [:]][screen.rawValue] = samples
                }
            }
            let recording = Recording(osVersion: UIDevice.current.systemVersion, scale: scale,
                                      screens: LayoutScreen.allCases.map(\.rawValue), viewports: Viewport.all, measurements: measurements)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(recording).write(to: documents.appending(path: "layout.json"), options: .atomic)
        } catch {
            try? Data("\(error)\n".utf8).write(to: documents.appending(path: "layout-error.txt"), options: .atomic)
        }
    }

    private func sample(_ screen: LayoutScreen, _ viewport: Viewport, in parent: UIViewController) async -> [String: [CGFloat]] {
        let samples = LayoutSamples()
        let direction: LayoutDirection = viewport.rtl ? .rightToLeft : .leftToRight
        let hosting = UIHostingController(rootView: LayoutScreenView(screen: screen, samples: samples)
            .environment(\.layoutDirection, direction))
        hosting.safeAreaRegions = []
        hosting.traitOverrides.horizontalSizeClass = viewport.compactWidth ? .compact : .regular
        hosting.traitOverrides.verticalSizeClass = viewport.compactHeight ? .compact : .regular
        hosting.traitOverrides.preferredContentSizeCategory = viewport.largeText ? .accessibilityLarge : .large
        parent.addChild(hosting)
        let view = hosting.view!
        view.semanticContentAttribute = viewport.rtl ? .forceRightToLeft : .forceLeftToRight
        view.frame = CGRect(x: 0, y: 0, width: viewport.width, height: viewport.height)
        parent.view.addSubview(view)
        hosting.didMove(toParent: parent)
        view.layoutIfNeeded()
        var previous: [String: [CGFloat]] = [:]
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(20))
            if samples.frames == previous, previous.count >= 3 { break }
            previous = samples.frames
        }
        hosting.willMove(toParent: nil)
        view.removeFromSuperview()
        hosting.removeFromParent()
        return samples.frames
    }
}

private enum RecordingError: Error { case missing(String) }
