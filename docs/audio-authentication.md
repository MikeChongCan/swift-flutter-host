# Audio and device authentication

## Audio playback

Android packages can import `AVFoundation` or `AVFAudio` and use `AVAudioPlayer` with a local file or data. Android chooses the decoder from the audio contents. The player exposes duration, channels, playback position, seek, pause, stop, volume, pan, rate, loop count, and the finish and decode-error delegate callbacks. A player that stops keeps its current time and prepares again on its next play.

`play()` starts the Android player. The first position update can arrive later, after the decoder and audio output start. `currentTime` reads the native position and reports the seek target while a seek is pending.

The Android decoder supplies the supported audio formats. `fileTypeHint` is advisory on Android and emits a diagnostic. `play(atTime:)` and `deviceCurrentTime` report a compiler error because Android's media player cannot schedule against its output sample clock. Level metering and audio session configuration are outside this API.

`AudioToolbox` supports creating, playing, and disposing of local system sounds up to 30 seconds, playback completion, and `kSystemSoundID_Vibrate`. Use the sound IDs returned by `AudioServicesCreateSystemSoundID` or the vibration ID. Other IDs log an unavailable sound. Android uses its system volume for these sounds. An alert follows Android's silent or vibrate mode. The package includes the vibration permission.

## Device authentication

On Android, `LAContext` evaluates `deviceOwnerAuthenticationWithBiometrics` and `deviceOwnerAuthentication`. Android 11 and later use the system prompt with strong biometrics and, for device-owner authentication, the device PIN, pattern, or password. Android 9 and 10 use a fingerprint backed by a per-use Android Keystore key for biometric authentication and the system screen-lock prompt for device-owner authentication. The framework receives only the result.

Capability checks, callback and async evaluation, cancellation, and invalidation return typed `LAError` codes. The framework cancels an active prompt when the activity detaches. With device credentials, Android sets the button labels. The package includes the normal biometric permissions, including the fingerprint permission for Android 9 and 10.

## Android test app

Run the Gate 0 app with the intent extra `cold=audio-auth`. It plays a generated tone from data and a file, checks seek and pause, verifies one repeat and one delegate callback, and checks the completion of a system sound. The file and buffer each have up to two seconds to show an advancing native playback position. It also checks biometric availability and error handling. The run ends with `GATE A7 DONE`.

Use **Use biometrics** or **Use screen lock** on the same page to verify the real system prompt. **Cancel an open prompt** starts device-owner authentication and cancels it after one second. The test logs grant or cancellation separately. A biometric success check requires a device with an enrolled, supported biometric. [Test screen](../tests/gate0/swift/Sources/Gate0/AudioAuthentication.swift)
