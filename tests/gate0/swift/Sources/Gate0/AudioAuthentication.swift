#if os(Android)
import AudioToolbox
import AVFoundation
import Foundation
import LocalAuthentication
import Observation
import _SwiftUICore

@MainActor @Observable
private final class AudioAuthenticationChecks: AVAudioPlayerDelegate {
    var audio = "Audio pending"
    var authentication = "Authentication pending"
    var prompt = "Choose a policy"
    private var active: LAContext?
    private var completed = 0
    private var failed = false
    private var soundCompletions = 0

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if flag { completed += 1 }
        else { failed = true }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        failed = true
    }

    private struct CheckFailure: Error {
        let check: String
        init(_ check: String) { self.check = check }
    }

    func checkAudio() async {
        do {
            let signal = tone()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
            try signal.write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let file = try AVAudioPlayer(contentsOf: url)
            let player = try AVAudioPlayer(data: signal)
            guard file.duration == player.duration, abs(player.duration - 0.6) < 0.02,
                  player.numberOfChannels == 1, player.data == signal, file.url == url else {
                throw CheckFailure("file, buffer, and format")
            }
            guard file.play() else { throw CheckFailure("local file playback") }
            let fileClock = try await waitForClock(file, past: 0.02, check: "local file clock")
            file.stop()
            do {
                _ = try AVAudioPlayer(data: Data())
                throw CheckFailure("malformed input accepted")
            } catch let failure as CheckFailure {
                throw failure
            } catch {}

            player.setVolume(0.28, fadeDuration: 0.03)
            player.pan = -0.2
            player.rate = 1.25
            player.enableRate = true
            guard player.volume == 0.28, player.pan == -0.2, player.rate == 1.25, player.enableRate else {
                throw CheckFailure("volume, pan or rate")
            }
            player.currentTime = 0.12
            guard player.prepareToPlay(), player.play() else { throw CheckFailure("start after seek") }
            let bufferClock = try await waitForClock(player, past: 0.14, check: "buffer clock after seek")
            player.pause()
            let paused = player.currentTime
            try await Task.sleep(for: .milliseconds(100))
            guard !player.isPlaying, abs(player.currentTime - paused) < 0.04 else { throw CheckFailure("pause") }
            player.stop()
            guard abs(player.currentTime - paused) < 0.04, player.prepareToPlay() else {
                throw CheckFailure("stop and prepare")
            }

            player.delegate = self
            player.currentTime = 0
            player.numberOfLoops = 1
            completed = 0
            failed = false
            guard player.play() else { throw CheckFailure("loop start") }
            let start = ContinuousClock.now
            for _ in 0..<60 where completed == 0 && !failed { try await Task.sleep(for: .milliseconds(30)) }
            guard completed == 1, !failed, !player.isPlaying,
                  start.duration(to: .now) >= .milliseconds(780) else {
                throw CheckFailure("one repeat and one completion")
            }

            var sound: SystemSoundID = 0
            guard AudioServicesCreateSystemSoundID(url, &sound) == 0 else { throw CheckFailure("sound creation") }
            defer { _ = AudioServicesDisposeSystemSoundID(sound) }
            soundCompletions = 0
            AudioServicesPlaySystemSoundWithCompletion(sound) { self.soundCompletions += 1 }
            for _ in 0..<60 where soundCompletions == 0 { try await Task.sleep(for: .milliseconds(30)) }
            guard soundCompletions == 1 else { throw CheckFailure("sound completion") }
            audio = "Audio PASS data, file, seek, pause, stop, loop, system sound. File clock \(fileClock), buffer clock \(bufferClock)"
        } catch let failure as CheckFailure {
            audio = "Audio FAIL \(failure.check)"
        } catch {
            audio = "Audio FAIL \(error.localizedDescription)"
        }
    }

    private func waitForClock(_ player: AVAudioPlayer, past target: TimeInterval, check: String) async throws -> Duration {
        let start = ContinuousClock.now
        // The decoder and the device's audio route can start after play() returns.
        while true {
            let playing = player.isPlaying
            let position = player.currentTime
            let elapsed = start.duration(to: .now)
            if playing && position > target { return elapsed }
            guard elapsed < .seconds(2) else {
                throw CheckFailure("\(check) after \(elapsed) (playing=\(playing), position=\(position))")
            }
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    func checkAuthentication() async {
        let context = LAContext()
        var error: NSError?
        let biometric = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        let unavailable = error?.code
        if !biometric {
            let result = await authenticate(context, .deviceOwnerAuthenticationWithBiometrics)
            guard let unavailable, Int(result) == unavailable else {
                authentication = "Authentication FAIL unregistered biometric policy"
                return
            }
        }
        context.interactionNotAllowed = true
        let noninteractive = await authenticate(context, .deviceOwnerAuthentication)
        guard Int(noninteractive) == LAError.Code.notInteractive.rawValue else {
            authentication = "Authentication FAIL noninteractive policy"
            return
        }
        context.invalidate()
        let invalid = await authenticate(context, .deviceOwnerAuthentication)
        guard Int(invalid) == LAError.Code.invalidContext.rawValue else {
            authentication = "Authentication FAIL invalidated context"
            return
        }
        let interrupted = LAContext()
        let canceled: Int? = await withCheckedContinuation { reply in
            interrupted.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Verify device ownership") { _, error in
                reply.resume(returning: (error as? LAError)?.code.rawValue)
            }
            interrupted.invalidate()
        }
        guard canceled == LAError.Code.appCancel.rawValue else {
            authentication = "Authentication FAIL app cancellation"
            return
        }
        authentication = "Authentication PASS biometric=\(biometric) error=\(unavailable ?? 0) canceled=\(canceled ?? 0)"
    }

    func request(_ policy: LAPolicy, cancelAfterOpening: Bool = false) async {
        guard active == nil else { return }
        let context = LAContext()
        active = context
        prompt = "Authentication requested"
        let cancellation = cancelAfterOpening ? Task {
            try await Task.sleep(for: .seconds(1))
            context.invalidate()
        } : nil
        let result = await authenticate(context, policy)
        cancellation?.cancel()
        prompt = result == "0" ? "Authentication granted" : "Authentication ended \(result)"
        active = nil
    }

    private func authenticate(_ context: LAContext, _ policy: LAPolicy) async -> String {
        do { return try await context.evaluatePolicy(policy, localizedReason: "Verify device ownership") ? "0" : "failed" }
        catch let error as LAError { return String(error.code.rawValue) }
        catch { return "unknown error" }
    }

    private func tone() -> Data {
        let sampleRate = 16_000, samples = 9_600
        var result = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { result.append(contentsOf: $0) }
        }
        func label(_ value: String) { result.append(contentsOf: value.utf8) }
        label("RIFF")
        append(UInt32(36 + samples * 2))
        label("WAVEfmt ")
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        label("data")
        append(UInt32(samples * 2))
        for sample in 0..<samples {
            let angle = Double(sample) * Double.pi * 2 * 440 / Double(sampleRate)
            let taper = min(1, Double(min(sample, samples - 1 - sample)) / 256)
            append(Int16(sin(angle) * taper * 3_000))
        }
        return result
    }
}

struct AudioAuthenticationScreen: View {
    @State private var checks = AudioAuthenticationChecks()

    var body: some View {
        VStack(spacing: 16) {
            Text(checks.audio)
            Text(checks.authentication)
            Button("Use biometrics") { Task { await checks.request(.deviceOwnerAuthenticationWithBiometrics) } }
            Button("Use screen lock") { Task { await checks.request(.deviceOwnerAuthentication) } }
            Button("Cancel an open prompt") { Task { await checks.request(.deviceOwnerAuthentication, cancelAfterOpening: true) } }
            Text(checks.prompt)
        }
        .padding()
        .task {
            await checks.checkAudio()
            await checks.checkAuthentication()
        }
    }
}
#endif
