# MeowCam

## Current delivery

The app contains an ARM64 system extension binary and the real host sink. The local build can render captioned video, but cannot register the extension. The build environment exposed zero usable signing identities and no matching provisioning profiles. The activation path, producer-to-extension queue and receiving apps have not been exercised on a provisioned Mac. Treat this as an integration build.

## Prepare an authorized distribution build

1. Use an Apple Developer team allowed to distribute macOS system extensions. Install Xcode and the team's Developer ID Application identity with its private key in your Mac keychain. Apple enrollment and distribution requirements are separate from translation costs. Do not share private keys.
2. Register the host identifier `com.luke.LiveTranslator` and extension identifier `com.luke.LiveTranslator.Camera` with the same team. The host needs System Extension installation. Both need the shared application group `TEAMID.com.luke.LiveTranslator.Camera`, with your real Team ID as prefix. The sandboxed extension uses that string as its CMIO Mach service name. Generate matching Developer ID provisioning profiles for both targets. If the identifiers are unavailable, consistently change them in Packaging/metadata.py, build.sh, Sources/Video.swift, Sources/Sink.m and Camera/Extension.m before signing. Update the device and stream UUIDs if distributing a separate fork.
3. Compare the profiles' allowed entitlements to Packaging/metadata.py. For a team with a different App ID prefix, set the appropriate application identifier prefix in that generator. Check `security find-identity -v -p codesigning` locally. For a distribution build use the actual name of the Developer ID Application identity.
4. From the repository root, run the following after replacing all example values. The signing build uses hardened runtime and secure timestamps. Increment BUILD_NUMBER each time you replace an installed extension.

```sh
export TEAM_ID='YOURTEAMID'
export SIGN_IDENTITY='Developer ID Application: Your Organization (YOURTEAMID)'
export APP_PROFILE="$HOME/Profiles/MeowLingo.provisionprofile"
export CAMERA_PROFILE="$HOME/Profiles/MeowCam.provisionprofile"
export BUILD_NUMBER=6
./build.sh
app="dist/MeowLingo.app"
ext="$app/Contents/Library/SystemExtensions/com.luke.LiveTranslator.Camera.systemextension"
codesign --verify --deep --strict --verbose=2 "$app"
codesign -d --entitlements :- "$app"
codesign -d --entitlements :- "$ext"
```

5. Use your own previously configured Apple notarytool keychain profile. Submit only a release you intend to distribute to Apple for notarization. The following commands use a profile named MeowLingoNotary.

```sh
ditto -c -k --keepParent "$app" MeowLingoForNotary.zip
xcrun notarytool submit MeowLingoForNotary.zip --keychain-profile MeowLingoNotary --wait
```

   Wait for an Accepted result. If rejected, inspect the notary log and fix the specific issue. Run these commands after acceptance.

```sh
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose "$app"
ditto -c -k --keepParent "$app" MeowLingoRelease.zip
```

6. Move the signed app to /Applications. Open it, go to Settings → Camera, choose **Enable MeowCam** and follow the system's approval prompt. Check System Settings → General → Login Items & Extensions → Camera Extensions if prompted. Restart when requested. Verify the identifier with `systemextensionsctl list`. Start translation with the physical camera enabled. Wait for **MeowCam active**. Quit and reopen the calling app to refresh its device list.
7. Test with a consenting second participant. Avoid selecting the physical webcam in both apps. A mirrored self-view is common. Check readable text on the remote side. Confirm that Stop replaces video with a blank frame and releases capture.

**Disable camera output** stops publishing. To remove an activated extension, Stop, open Settings → Camera, choose **Remove camera**, and complete any macOS prompts before deleting the signed host. Never disable SIP or Gatekeeper for this project.

## Engineering notes

The extension is embedded in Contents/Library/SystemExtensions. It publishes fixed 1280 × 720 BGRA video at a nominal 30 fps, with one sink and one source. A producer with the expected signing identifier supplies composited frames through CMIOStreamCopyBufferQueue. Frames are retimed using the host clock. The extension publishes a dark frame when the producer stops. The app limits queue depth and drops frames under pressure. No kernel extension or legacy DAL plug-in is used.

References: [Apple camera extension guide](https://developer.apple.com/documentation/coremediaio/creating-a-camera-extension-with-core-media-i-o), [Apple WWDC22 camera extensions](https://developer.apple.com/videos/play/wwdc2022/10022/), [System Extensions](https://developer.apple.com/documentation/systemextensions).
