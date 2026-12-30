import Foundation
import _SwiftUICore

public enum PHAuthorizationStatus: Int, Sendable { case notDetermined, restricted, denied, authorized, limited }

public enum PHAccessLevel: Int, Sendable { case addOnly = 1, readWrite }

/// The library itself cannot be read here. The picker needs no permission.
public final class PHPhotoLibrary: NSObject {
    /// Direct library access is unavailable. The system picker grants access to each chosen item.
    public class func authorizationStatus(for accessLevel: PHAccessLevel) -> PHAuthorizationStatus {
        UnsupportedNotes.shared.add("PHPhotoLibrary.authorizationStatus(for:)")
        return .restricted
    }
}
