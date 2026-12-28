<div align="center">
  <img src="Packaging/MeowLingoMark.png" alt="MeowLingo cat" width="112" height="112">
  <h1>MeowLingo</h1>
  <p><em>Speak freely. Understand everyone.</em></p>
  <!-- Attach MeowLingo.zip to the GitHub release. -->
  <a href="https://github.com/luketofu/MeowLingo/releases/latest/download/MeowLingo.zip"><img src="Packaging/Download-macOS.svg" width="242" height="48" alt="Download for macOS"></a>
  <p><sub>Apple Silicon · macOS 26 or later · Version 2.3.0 · Build 8</sub></p>
</div>

MeowLingo puts translated captions beside your video call. Speak or type in your language, and read the translation in the **You** panel. Choose a calling app to follow the other person in the **Caller** panel or in a private floating window.

This is a **free, experimental hobby project** I made for fun. There are no accounts, ads, subscriptions, or paid translation APIs.

![MeowLingo on macOS in Dark Mode](screenshots/main-dark.png)

## Try it

1. Download **MeowLingo.zip**, unzip it, and drag **MeowLingo.app** into **Applications**.
2. Open MeowLingo from Finder, Spotlight, or the Dock. Choose **You speak** and **Caller speaks**.
3. Press **Start translation**. The native app uses Google Chrome’s on-device Translator API in a companion tab. Keep that tab open. If Chrome asks, click **Prepare language packs**.
4. Speak, or type a caption and press Return. To try it without recording devices, turn off the microphone and camera before starting.
5. To follow a call, open **Caller** and pick the calling app. Use **Settings → Audio → Check audio** to test the signal without transcribing. Wear headphones to reduce echo. Ask the other person before transcribing.

![English input translated to Mandarin in the native app](screenshots/live-translation.png)

## Shared microphone

**Use the same microphone in WeChat and MeowLingo**

Select the same physical input in both apps. In **Settings → Audio**, check that the device is connected and access is allowed. While idle, **Check microphone** shows the input level for 15 seconds. During translation the meter follows the current input automatically. Look for **Listening** and a moving level as you speak. Switching the microphone keeps the conversation open.

If a device disconnects, reconnect it or select another. An explicit selection stays pinned to that device. Choose **System default** to follow macOS instead. A reported exclusive owner must release the input before it can be shared. You can retry the microphone independently of the caller audio.

Native sharing needs no virtual audio driver. Live compatibility depends on the input device and calling app; see the [shared microphone acceptance checks](TESTING.md#shared-microphone-acceptance).

## Translation Appearance

In **Settings → Appearance → Translation Appearance**, choose **Floating Cards** (the default) or **Classic View**. The choice applies to both speakers and survives relaunch. Switch while translating without losing a draft or restarting capture.

Scroll through each speaker’s cards independently. **Latest** returns to the newest phrase. **Conversation history** shows completed phrases from both speakers in order. Stop keeps the conversation in memory for review. Starting a fresh session or quitting clears it.

## What you need

- An Apple Silicon Mac running macOS 26 or later.
- Desktop Google Chrome 138 or later with the built-in Translator API available for your language pair. The first use may require internet access for language packs.
- Microphone and camera permissions for the inputs you choose. macOS uses the Screen & System Audio Recording permission for incoming audio.

Apple Speech handles transcription on your Mac. Chrome receives text for translation. MeowLingo saves preferences locally and does not write recordings or conversation history to disk. [Privacy details](PRIVACY.md)

## Camera and private subtitles

Open **Conversation → Open clean video window** with the camera active. Share just that window in a calling app that supports window sharing. Your outgoing captions appear on the video. Incoming captions stay in your private overlay.

![Translated subtitles in the camera preview](screenshots/camera-subtitles.png)

*The camera image is blurred for privacy. The app translated the typed sample sentence and displayed both lines on the live preview.*

**MeowCam** is the included Core Media I/O extension. This locally signed build cannot register it as a selectable webcam. A provisioned Apple signing identity and macOS approval are required. [MeowCam setup](CAMERA.md)

<details>
<summary>Light Mode, subtitle controls, camera settings and About</summary>

![MeowLingo in Light Mode](screenshots/main-light.png)

![Subtitle appearance and floating window settings](screenshots/settings.png)

![Camera settings and the MeowCam signing requirement](screenshots/camera-settings.png)

![About MeowLingo 2.2.2](screenshots/about.png)

</details>

## Tested and experimental features

In 2.2.2, the native window, actual English and Mandarin typed translations in both directions, microphone startup, camera preview and translated video captions were checked on Apple Silicon. The preview reported 30 fps during a short test. Spoken recognition accuracy, sustained performance, incoming call audio and external virtual camera output still need live testing. [Test notes](TESTING.md)

### macOS security

The downloadable app is signed locally and has no Apple notarization. macOS may warn that the developer can’t be verified or prevent the app from opening. If that happens, review the source and build it locally. Keep Gatekeeper and System Integrity Protection enabled.

## Build it yourself

Open **MeowLingo.xcodeproj**, select **MeowLingo → My Mac**, and build or run with Xcode. See [Xcode setup](XCODE.md).

For the shell build, install Apple’s Command Line Tools with the macOS 26 or newer SDK, Swift 6.2 or later, Clang, and Python 3. From the repository root, run

```sh
chmod +x build.sh swift.sh Packaging/refresh-icon.sh Tests/*.sh
./build.sh
open dist/MeowLingo.app
```

No package manager is required. [Xcode project](XCODE.md) · [Full instructions](INSTALL.md) · [How it works](ARCHITECTURE.md) · [Changes](CHANGELOG.md) · [Credits and notices](NOTICES.md)

**Made by Luke.**
