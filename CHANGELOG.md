# Changelog

## 2.3.0 · Build 8 — Microphone fixed

- Replace outgoing AVCaptureSession microphone capture with one input-only Core Audio AUHAL reader, using software format conversion without changing hardware settings or requesting exclusive access.
- Keep the translation session, draft and caller audio intact when selecting, muting or retrying the microphone.
- Recover from device disconnections, format changes and stalled callbacks with bounded retries; preserve an explicitly selected device.
- Add microphone permission, format, level, ownership and capture diagnostics plus an idle 15-second level check.
- Update Xcode and shell build wiring, including the subtitle presenter source in the Xcode target, and expand microphone lifecycle/conversion/session regression coverage.
- Keep Chrome translation, caller process taps, MeowCam implementation and artwork unchanged. This local build is ad hoc signed and unnotarized; MeowCam activation requires an Apple-provisioned build. See TESTING.md for real-call acceptance steps.

## 2.2.3 · Build 6

- Choose Floating Cards or Classic View for both speakers in Settings → Appearance. Switch during a session and keep your draft, reading position and history.
- Review completed phrases in memory. Follow long speech in separate scrolling feeds and return to the newest card with Latest.
- Improve phrase boundaries, repeated speech handling, late translations and recovery after a lost reply.
- Capture a calling app or all system audio with Core Audio process taps. Check the signal, follow helper processes and retry caller capture.
- Scale longer video and floating subtitles to fit more text.
- Add a shared Xcode project and schemes for MeowLingo and MeowCam alongside the command-line build.

## 2.2.2 · Native macOS

- Renamed the app MeowLingo and its Core Media I/O extension MeowCam.
- Adopted the original fisheye cat photograph for the app icon, camera placeholder and translation companion.
- Kept the existing language, appearance, device and subtitle preferences.
- Kept the SwiftUI conversation window, Apple Speech recognition, Chrome translation engine, camera compositor and floating subtitles.
- Requested background activation for the Chrome companion after Start. Added a guard against launching the helper after a session has stopped.
- Added desktop bundle checks for the Apple frameworks, packaged icons and embedded extension.

The local build requires Apple Silicon and macOS 26 or later. MeowCam activation still requires Apple signing and provisioning.
