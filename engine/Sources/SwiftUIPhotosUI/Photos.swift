import Foundation

public enum PHAuthorizationStatus: Int, Sendable { case notDetermined, restricted, denied, authorized, limited }

public enum PHAccessLevel: Int, Sendable { case addOnly = 1, readWrite }

/// The library itself cannot be read here. The picker needs no permission.
public final class PHPhotoLibrary: NSObject {
    /// Always `notDetermined`, which is the truth: nobody has asked the user, and nothing here can.
    public class func authorizationStatus(for accessLevel: PHAccessLevel) -> PHAuthorizationStatus { .notDetermined }
}
