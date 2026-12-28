# Install MeowLingo

## From a release

1. Download the **MeowLingo.zip** asset attached to a GitHub Release. GitHub’s automatically generated source archives contain the source files.
2. Double-click the ZIP in Finder, then move **MeowLingo.app** to Applications. Quit any previous copy before switching.
3. Open the app and choose two languages. Select a microphone and camera using the small arrows in the preview. The camera and microphone start only after you press Start and the model is ready.
4. For a quiet first test, turn both devices off, leave incoming audio off, press Start, then type “Good morning” and press Return.
5. To see incoming captions, open the calling application, select it under **Caller** and allow system audio access if prompted. Some apps route audio through a helper process. Use headphones to avoid duplicate speech.

The app uses native SwiftUI windows. Opening it does not start a web interface. After Start, a local companion tab in desktop Google Chrome hosts the built-in Translator API. Allow the first language pack download if required. Closing or suspending the tab can interrupt translation. Stop and start again to reconnect.

## Shared microphone with a calling app

Select the same physical microphone in MeowLingo and the calling app. In **Settings → Audio**, use **Check microphone** for an idle 15-second level check; during translation, diagnostics reuse the live reader. Switching or muting the microphone leaves the current conversation and incoming caller capture open. A pinned disconnected device waits for reconnection; **System default** follows macOS instead. No virtual audio driver is required. Review the [hardware and call acceptance checks](TESTING.md#shared-microphone-acceptance) for device-specific limitations.

## Security and permissions

The local signature checks integrity. It does not establish a verified Apple Developer identity. This experimental build has no Apple notarization. If macOS blocks the downloaded app, review and build the source yourself. Do not disable Gatekeeper or System Integrity Protection.

Synced folders can attach Finder metadata to an unpacked app, which can cause a strict signature check to report unexpected Finder information. Extract the original ZIP in a local, unsynced folder such as Downloads and move the app to Applications. Keep the ZIP intact for distribution.

Only enable the permissions you use. Review microphone, camera and Screen & System Audio Recording access in **System Settings → Privacy & Security**. The supplied build cannot activate MeowCam. You can share the clean video window with translated captions instead. See [CAMERA.md](CAMERA.md) for the separately provisioned camera workflow.

## Build locally

Use an Apple Silicon Mac on macOS 26 or newer, the Apple Command Line Tools or Xcode with the macOS 26 or newer SDK, Swift 6.2+, Clang, codesign and Python 3. Install desktop Google Chrome separately for translation. No npm, Python packages, OBS, or hosted server are required.

In Terminal, change into the folder containing build.sh and run

```sh
chmod +x build.sh swift.sh Tests/*.sh Packaging/refresh-icon.sh
./build.sh
python3 Tests/Bundle.py
open dist/MeowLingo.app
```

The build writes to dist and replaces a previous generated MeowLingo.app there. It does not install the camera extension. Run `./Tests/run.sh` for logic, audio buffer and compositor tests, and `./Tests/views.sh` for interface checks. Use `./Packaging/refresh-icon.sh` only if you need to regenerate artwork from the original photo.

## Shortcuts

| Action | Keys |
| --- | --- |
| Start or stop | ⌘ Return |
| Swap languages | ⇧ ⌘ S |
| Floating subtitles | ⇧ ⌘ F |
| Settings | ⌘ , |
