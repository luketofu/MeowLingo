# Changelog

## 2.2.2 · Native macOS

- Renamed the app MeowLingo and its Core Media I/O extension MeowCam.
- Adopted the original fisheye cat photograph for the app icon, camera placeholder and translation companion.
- Kept the existing language, appearance, device and subtitle preferences.
- Kept the SwiftUI conversation window, Apple Speech recognition, Chrome translation engine, camera compositor and floating subtitles.
- Requested background activation for the Chrome companion after Start. Added a guard against launching the helper after a session has stopped.
- Added desktop bundle checks for the Apple frameworks, packaged icons and embedded extension.

The local build requires Apple Silicon and macOS 26 or later. MeowCam activation still requires Apple signing and provisioning.
