import Foundation
import _SwiftUICore
#if os(Android)
import SwiftUIPortability
#endif

public enum UIUserInterfaceIdiom: Int, Sendable { case unspecified = -1, phone, pad }

@MainActor
public final class UIDevice: NSObject {
    public static let current = UIDevice()

    /// The system the app runs on: "Android", "Linux", "Windows", "macOS".
    public var systemName: String {
        #if os(Android)
        "Android"
        #elseif os(Linux)
        "Linux"
        #elseif os(Windows)
        "Windows"
        #else
        "macOS"
        #endif
    }

    public var systemVersion: String {
        #if os(Android)
        // As in the settings ("16"). Foundation would give the version of the Linux kernel.
        return AndroidDevice.systemVersion
        #else
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion)" + (version.patchVersion == 0 ? "" : ".\(version.patchVersion)")
        #endif
    }

    /// A pad where the newest window is at least 600 points wide and high, Android's own limit for a tablet. So a narrow window beside another
    /// app counts as a phone. Before the first window: a phone.
    public var userInterfaceIdiom: UIUserInterfaceIdiom {
        let size = ViewGraph._live.last?.proposedSize
        return min(size?.width ?? 0, size?.height ?? 0) >= 600 ? .pad : .phone
    }
}
