# MeowLingo in Xcode

Open **MeowLingo.xcodeproj** in this directory. Select **MeowLingo** in the scheme menu and **My Mac** as the destination. Use an Apple Silicon Mac with the macOS 26 SDK or newer. The deployment target is macOS 26.

| Action | Shortcut |
| --- | --- |
| Build the app and embedded MeowCam extension | ⌘B |
| Run the SwiftUI app in Debug | ⌘R |
| Stop the debug session | ⌘. |
| Toggle the Canvas while editing Xcode/Canvas.swift | ⌥⌘Return |

For interactive previews, open **Xcode → Canvas.swift** in the project navigator, choose **Editor → Canvas** and click **Resume** if prompted. Choose **Conversation** or **Settings** and use Live mode. Both previews use the real views and start idle. Use the running app to test permissions and hardware.

## Running the application

Quit any older MeowLingo instance before starting translation. Both builds use the same local translation port and preferences. Opening the main window does not start capture. After **Start translation**, desktop Google Chrome runs the existing built-in Translator API in a companion tab. Allow the relevant language packs when prompted.

Under **Settings → Audio**, **Check microphone** tests the selected input for 15 seconds while idle. During translation, the input meter shares the live microphone reader. See [the shared microphone checks](TESTING.md#shared-microphone-acceptance).

The Caller picker selects an app or all system audio. **Settings → Audio → Check audio** checks the selected output without transcribing. The screen preflight in Capture diagnostics is informational. Core Audio handles incoming sound. Local rebuilds can change the signing hash, so macOS may ask for permission again.

## Targets and signing

- **MeowLingo** compiles the existing Swift sources and the three Objective-C support files for the microphone, caller tap and camera sink. The bridging header is **Sources/Host.h**. The app retains the bundle ID **com.luke.LiveTranslator**.
- **MeowCam** compiles **Camera/Extension.m** as a Core Media I/O system extension. The app depends on it and embeds **com.luke.LiveTranslator.Camera.systemextension** under **Contents/Library/SystemExtensions**. Always run the host scheme.
- **Debug** and **Release** use local signing. These builds keep the preview, caller captions and clean video window available. They cannot register MeowCam with macOS. The Debug build includes the preview library. Release uses a single app executable.
- **Provisioned** is optional. It uses a Developer ID Application identity, the shared app group, the system extension install entitlement and separate host and extension profiles. Read [CAMERA.md](CAMERA.md) for Apple requirements. Set the following in the ignored file **Xcode/Signing.local.xcconfig**, using matching entries from your installed profiles.

```xcconfig
MEOW_TEAM_ID = YOUR_TEAM_ID
MEOW_APP_PROFILE = Host profile name
MEOW_CAMERA_PROFILE = Camera extension profile name
```

Choose Provisioned only with the matching credentials. For an authorized archive, edit the scheme's Archive action and choose Provisioned. Do not commit credentials, profiles or the local signing file. Follow the notarization and installation checks in CAMERA.md before distributing.

## Command line checks

Run these commands from the directory containing the project. The isolated build folder keeps the existing dist app untouched.

```sh
xcodebuild -project MeowLingo.xcodeproj -scheme MeowLingo -destination 'platform=macOS,arch=arm64' -configuration Debug -derivedDataPath build/Xcode build
python3 Tests/Bundle.py build/Xcode/Build/Products/Debug/MeowLingo.app
./Tests/run.sh
./Tests/views.sh
```

Use Release in both paths to verify the optimized build. The existing test programs have their own entry points and remain separate from the application target. The existing **./build.sh** still creates **dist/MeowLingo.app** independently of Xcode. Use **OUTPUT_DIR=build/Fallback ./build.sh** to leave dist untouched.

When updating the version or permissions, keep the Xcode configuration and plists aligned with **Packaging/metadata.py**. The Bridge folder must stay intact in Resources. The original photo and icon artwork remain in Packaging.
