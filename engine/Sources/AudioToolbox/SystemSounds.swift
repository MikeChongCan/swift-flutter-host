import AndroidMedia
import CoreFoundation
import Foundation

public typealias SystemSoundID = UInt32
public let kSystemSoundID_Vibrate: SystemSoundID = 4095
public let kAudioServicesNoError: Int32 = 0
public let kAudioServicesSystemSoundUnspecifiedError: Int32 = -1500

public func AudioServicesCreateSystemSoundID(_ fileURL: CFURL, _ soundID: UnsafeMutablePointer<SystemSoundID>) -> Int32 {
    var path = [UInt8](repeating: 0, count: 4097)
    guard CFURLGetFileSystemRepresentation(fileURL, true, &path, path.count) else {
        print("AudioServicesCreateSystemSoundID: a local file URL is required")
        return kAudioServicesSystemSoundUnspecifiedError
    }
    return createSound(path: String(decoding: path.prefix { $0 != 0 }, as: UTF8.self), id: soundID)
}

public func AudioServicesCreateSystemSoundID(_ fileURL: URL, _ soundID: UnsafeMutablePointer<SystemSoundID>) -> Int32 {
    guard fileURL.isFileURL else {
        print("AudioServicesCreateSystemSoundID: a local file URL is required")
        return kAudioServicesSystemSoundUnspecifiedError
    }
    return createSound(path: fileURL.path, id: soundID)
}

private func createSound(path: String, id: UnsafeMutablePointer<SystemSoundID>) -> Int32 {
    guard let result = AndroidMedia.call("sound.create", ["path": path]),
          let sound = SystemSoundID(String(decoding: result, as: UTF8.self)) else {
        print("AudioServicesCreateSystemSoundID: the Android decoder could not open this sound")
        return kAudioServicesSystemSoundUnspecifiedError
    }
    id.pointee = sound
    return kAudioServicesNoError
}

public func AudioServicesDisposeSystemSoundID(_ soundID: SystemSoundID) -> Int32 {
    guard AndroidMedia.call("sound.dispose", ["id": soundID]) != nil else {
        print("AudioServicesDisposeSystemSoundID: unknown sound")
        return kAudioServicesSystemSoundUnspecifiedError
    }
    return kAudioServicesNoError
}

public func AudioServicesPlaySystemSound(_ soundID: SystemSoundID) { play(soundID, alert: false) }
public func AudioServicesPlayAlertSound(_ soundID: SystemSoundID) { play(soundID, alert: true) }

public func AudioServicesPlaySystemSoundWithCompletion(_ soundID: SystemSoundID, _ completion: (() -> Void)?) {
    play(soundID, alert: false, completion: completion.map(SoundCompletion.init))
}

public func AudioServicesPlayAlertSoundWithCompletion(_ soundID: SystemSoundID, _ completion: (() -> Void)?) {
    play(soundID, alert: true, completion: completion.map(SoundCompletion.init))
}

private final class SoundCompletion: @unchecked Sendable {
    let finish: () -> Void
    init(_ finish: @escaping () -> Void) { self.finish = finish }
}

private func play(_ soundID: SystemSoundID, alert: Bool, completion: SoundCompletion? = nil) {
    guard let completion else {
        if AndroidMedia.call("sound.play", ["id": soundID, "alert": alert]) == nil {
            print("AudioServicesPlaySystemSound: sound or vibration unavailable")
        }
        return
    }
    let event = AndroidMedia.allocateListenerID()
    DispatchQueue.main.async {
        AndroidMedia.listeners[event] = { _, _ in
            AndroidMedia.listeners[event] = nil
            completion.finish()
        }
        if AndroidMedia.call("sound.play", ["id": soundID, "alert": alert, "event": event]) == nil {
            print("AudioServicesPlaySystemSound: sound or vibration unavailable")
            AndroidMedia.listeners[event]?(0, nil)
        }
    }
}
