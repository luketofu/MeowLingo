# Testing MeowLingo 2.2.2

Run these commands from the repository root on an Apple Silicon Mac with the Apple Command Line Tools installed.

```sh
./build.sh
./Tests/run.sh
./Tests/views.sh
python3 Tests/Bundle.py
```

The native tests use in-memory frames and audio buffers. The JavaScriptCore tests substitute controllable models to check ordering, cancellation and caching. They cannot establish whether Chrome supports a language pair. The separate live check below exercises the actual Chrome service.

To save test views for visual review, pass a new directory to `./Tests/views.sh`. The README screenshots were captured separately from the running native app. The translation examples use typed sample sentences. The camera image is blurred for privacy, with the original bilingual captions and controls visible. The Camera settings screenshot shows the signing requirement on this build.

## Results from the Apple Silicon build

| Check | Observed |
| --- | --- |
| App launch | The native conversation window opened in Standby. Chrome was already running. Its tab list did not change on launch. |
| Live Chrome Translator | Typed English to Mandarin and Mandarin to English returned translated text in the Mac app. Two individual submissions showed 19 ms and 34 ms. These are typed-caption timings, not estimates of speech or call latency. |
| Camera | The built-in MacBook camera produced a preview showing 30 fps during a short check. No sustained rate or external camera output was established. |
| Microphone | Apple Speech reached Listening. No complete utterance was observed in that interval. Recognition accuracy still needs a spoken test. |
| Automated checks | 25 native checks, 11 translation-controller checks and 11 SwiftUI renderings completed. The bundle check confirmed the required frameworks, matching identifiers, ten icon representations and code signature integrity. |
| MeowCam | The extension compiled and was embedded. No Apple signing team or provisioning was available. Registration and live output to calling apps remain unverified. |

## Live checks

1. Start MeowLingo with the microphone, camera and incoming audio off. Check for the native conversation window and no new browser tab. Select English and Mandarin. Press Start and check that the companion appears only now. If asked, approve the language pack in Chrome.
2. Type a new phrase and press Return. Check both texts. Swap the languages, wait for Live and test the other direction. Stop and restart. Close the companion while running and check for a clear interruption message.
3. Turn on the microphone. Speak a full sentence and check that the original and translation update before the last word. Stop and confirm capture ends. Test a disconnected microphone and denied access separately.
4. Turn on the camera, check the preview rate in Settings → Advanced and send a typed caption. Confirm that the clean video window shows the same outgoing caption and that private caller text never appears there.
5. With headphones and a consenting participant, choose the calling app as the incoming source. Check each direction separately, then both together. Test floating subtitles, muting, moving and resizing, sleep and wake, and the subtitle timeout. Check language and device preferences after relaunch.
6. Only on a provisioned build, follow [MeowCam setup](CAMERA.md). Check discovery, remote frame rate and caption visibility independently for WeChat, Discord, Zoom, Google Meet, Teams and WhatsApp. Never infer remote output from the local preview.

For precise measurement, time the end of an audible phrase to the translated text appearing on the receiving display. Separate cold starts from warm sessions. A compositor benchmark does not measure that delay.
