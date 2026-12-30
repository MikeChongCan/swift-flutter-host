import AndroidMedia
@_exported import Foundation

@MainActor @preconcurrency
public protocol AVAudioPlayerDelegate: AnyObject {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool)
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?)
}

public extension AVAudioPlayerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {}
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {}
}

private enum AudioPlayerError: LocalizedError {
    case fileURLRequired
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .fileURLRequired: "AVAudioPlayer needs an audio file URL."
        case .decodingFailed: "The Android audio decoder could not read this audio."
        }
    }
}

/// Playback of a file or buffer through the device's audio decoder.
public final class AVAudioPlayer: NSObject, @unchecked Sendable {
    private let id: Int64
    private let delegateLock = NSLock()
    private weak var callback: (any AVAudioPlayerDelegate)?

    public let url: URL?
    public let data: Data?
    public let duration: TimeInterval
    public let numberOfChannels: Int

    public var delegate: (any AVAudioPlayerDelegate)? {
        get { delegateLock.withLock { callback } }
        set { delegateLock.withLock { callback = newValue } }
    }

    public convenience init(contentsOf url: URL) throws {
        try self.init(contentsOf: url, fileTypeHint: nil)
    }

    public convenience init(contentsOf url: URL, fileTypeHint hint: String?) throws {
        guard url.isFileURL else { throw AudioPlayerError.fileURLRequired }
        try self.init(url: url, data: nil, hint: hint)
    }

    public convenience init(data: Data) throws {
        try self.init(data: data, fileTypeHint: nil)
    }

    public convenience init(data: Data, fileTypeHint hint: String?) throws {
        try self.init(url: nil, data: data, hint: hint)
    }

    private init(url: URL?, data: Data?, hint: String?) throws {
        id = AndroidMedia.allocateListenerID()
        self.url = url
        self.data = data
        if hint != nil { print("AVAudioPlayer: Android detects the audio format from its contents.") }
        guard let result = AndroidMedia.call("audio.open", ["id": id, "path": url?.path ?? ""], data: data ?? Data()) else {
            throw AudioPlayerError.decodingFailed
        }
        let fields = String(decoding: result, as: UTF8.self).split(separator: ",")
        guard fields.count == 2, let duration = Double(fields[0]), let channels = Int(fields[1]) else {
            _ = AndroidMedia.call("audio.release", ["id": id])
            throw AudioPlayerError.decodingFailed
        }
        self.duration = duration
        numberOfChannels = channels
        super.init()
        DispatchQueue.main.async { [weak self, id] in
            guard self != nil else { return }
            AndroidMedia.listeners[id] = { [weak self] kind, _ in
                guard let self, let delegate else { return }
                if kind == 1 { delegate.audioPlayerDidFinishPlaying(self, successfully: true) }
                if kind == 2 { delegate.audioPlayerDecodeErrorDidOccur(self, error: AudioPlayerError.decodingFailed) }
            }
        }
    }

    deinit {
        _ = AndroidMedia.call("audio.release", ["id": id])
        DispatchQueue.main.async { [id] in AndroidMedia.listeners[id] = nil }
    }

    private func command(_ name: String, _ options: [String: Any] = [:]) -> String? {
        var request = options
        request["id"] = id
        guard let data = AndroidMedia.call("audio." + name, request) else {
            print("AVAudioPlayer: \(name) failed")
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    @discardableResult public func prepareToPlay() -> Bool { command("prepare") == "true" }
    @discardableResult public func play() -> Bool { command("play") == "true" }
    public func pause() { _ = command("pause") }
    public func stop() { _ = command("stop") }

    /// Gate-only sampling on Android's audio looper, independent of Swift's main queue.
    @_spi(PlaybackDiagnostics) public func _playWithClockProbe() -> Bool {
        command("play", ["clockProbe": true]) == "true"
    }

    @_spi(PlaybackDiagnostics) public func _takeClockProbe() -> String? { command("clockProbe") }

    public var isPlaying: Bool { command("playing") == "true" }

    public var currentTime: TimeInterval {
        get { command("position").flatMap(Double.init) ?? 0 }
        set {
            guard newValue.isFinite else { return }
            _ = command("seek", ["value": min(max(0, newValue), duration)])
        }
    }

    public var volume: Float {
        get { command("volume").flatMap(Float.init) ?? 0 }
        set { setVolume(newValue, fadeDuration: 0) }
    }

    public func setVolume(_ volume: Float, fadeDuration: TimeInterval) {
        guard volume.isFinite, fadeDuration.isFinite else { return }
        _ = command("volume", ["value": min(max(0, volume), 1), "milliseconds": max(0, fadeDuration) * 1000])
    }

    public var pan: Float {
        get { command("pan").flatMap(Float.init) ?? 0 }
        set {
            guard newValue.isFinite else { return }
            _ = command("pan", ["value": min(max(-1, newValue), 1)])
        }
    }

    public var enableRate: Bool {
        get { command("rateEnabled") == "true" }
        set { _ = command("rateEnabled", ["value": newValue]) }
    }

    public var rate: Float {
        get { command("rate").flatMap(Float.init) ?? 1 }
        set {
            guard newValue.isFinite else { return }
            _ = command("rate", ["value": min(max(0.5, newValue), 2)])
        }
    }

    public var numberOfLoops: Int {
        get { command("loops").flatMap(Int.init) ?? 0 }
        set { _ = command("loops", ["value": newValue]) }
    }

    /// MediaPlayer does not expose its output clock.
    @available(*, unavailable, message: "Android MediaPlayer has no audio device clock.")
    public var deviceCurrentTime: TimeInterval { fatalError() }

    @available(*, unavailable, message: "Android MediaPlayer cannot schedule playback against the audio device clock.")
    public func play(atTime time: TimeInterval) -> Bool { fatalError() }
}
