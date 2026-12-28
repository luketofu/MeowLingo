# Testing MeowLingo

## Shared microphone acceptance

1. Choose the MacBook microphone in MeowLingo and the calling app. With both idle, open **Settings → Audio**. Permission may be unrequested on a newly signed build. Start **Check microphone**, speak, verify a changing level and confirm it returns to Off after 15 seconds. No speech recognition runs in this check.
2. For a local sharing test, open macOS **System Settings → Sound → Input** with that same mic selected. Verify both meters move. Stop and restart MeowLingo’s check. Confirm the system meter continues. Repeat with MeowLingo first. A driver can omit ownership information. “No exclusive owner” alone cannot establish that either stream is intelligible.
3. With a consenting call partner, test WeChat first, then MeowLingo first. Listen in both directions and check that the partner hears one clear voice through the physical mic. Start and stop translation three times while speaking. Separately mute and unmute MeowLingo, leaving the call active. Check that caller translation continues during the mute.
4. Repeat on a USB microphone and Bluetooth headset. Change the selection in MeowLingo while translating. Confirm hardware format, level and listening status update. Verify the call keeps its selected input. Unplug a pinned USB mic, confirm the disconnect warning and reconnect it. Check the original input returns without changing the system default. Repeat with System default and a deliberate route change.
5. Keep the call active for at least 30 minutes. Every five minutes, compare a fresh spoken phrase, outgoing transcript, translated preview and receiving video with a provisioned MeowCam build. Check the partner still hears clear speech. Log format, status and numeric errors only. Repeat for other clients as needed. No recordings are necessary.

The native tests use a simulated clock for the 30-minute reader exercise. Replay feeds synthesized buffers into the outgoing delivery queue. Neither test establishes call quality or Bluetooth headset behavior.

## Automated tests

Run these commands from the repository root on an Apple Silicon Mac with the Apple Command Line Tools installed.

```sh
./build.sh
./Tests/run.sh
./Tests/views.sh
python3 Tests/Bundle.py
```

The native tests use in-memory frames and audio buffers. The JavaScriptCore tests substitute controllable models to check ordering, cancellation and caching. They cannot establish whether Chrome supports a language pair. The separate live check below exercises the actual Chrome service.

To save views for visual review, pass a new directory to `./Tests/views.sh`. The view tests use example content. The README retains earlier release screenshots, including a blurred camera preview.

## Translation Appearance

Open **Settings → Appearance → Translation Appearance**. A new installation starts in **Floating Cards**. The two thumbnails use fixed example text to keep live conversations private.

1. Start translation and send a caption. Leave a second caption unsent.
2. Select **Classic View**. Check that both You and Caller show the original text containers, the draft remains editable and the session stays Live.
3. Submit the draft. Switch back to **Floating Cards** and check that both translations appear in order. The history button should show the same completed phrases throughout.
4. Choose **Classic View**, quit and relaunch. Check the selected thumbnail and both panels. Switch back to **Floating Cards** to restore the default.
5. Repeat with System, Light and Dark selected. Alternate clicks on the thumbnails, titles, checkmarks and descriptions. Exactly one option should be selected after each click. Close and reopen Settings to confirm it matches both speakers.
6. Scroll to an earlier phrase, receive another caption and switch to Classic and back. Resize the window until all the cards fit, then shrink it. Check that your reading position survives and **Latest** returns to the bottom.
7. In an authorized test call with headphones, enable both audio sources and monitor MeowCam in a second app. Switch ten times while both participants speak. Check the audio meters, frame continuity, translation times and history. A local ad hoc build cannot register the camera extension.

`./Tests/views.sh` renders the selector and the conversation simultaneously with two in-flight translations. It checks both directions, 100 repeated preference changes, view resizing, late captions, object lifetimes and redundant frame updates. It uses isolated appearance preferences and replayed input. Hardware, permission prompts and virtual camera registration require a separate call test.

## Translation cards

Open the MeowLingo scheme in Xcode and run on My Mac. You and Caller each have their own scrolling feed. The blue border marks the active speech segment. A completed segment may still be waiting for a translation.

- Run `./Tests/run.sh` for timed English and Mandarin recognition replays, including punctuation, pauses, overlapping ranges, changing word boundaries and a five-minute growing result.
- Run `./Tests/views.sh build/card-renders` for the native session and SwiftUI checks. The ten-minute uninterrupted replay feeds 2,400 words while delaying the first translation, then checks order, identity, duplicate replies and the final text of every card. It also checks interruption recovery and empty replies.
- In a live call, scroll up in Caller while You continues updating. Confirm that new caller cards leave your reading position unchanged. Select **Latest** and check the next card. Let video subtitles expire and confirm that the cards remain visible. Stop, review history and start a fresh session to confirm both feeds clear.
- After a companion interruption, restart with the same language pair. Completed cards should remain and unfinished cards should resume. A language change must never translate an old card using a new pair.

The replays use timestamps and controlled replies. Measure speech recognition accuracy and call latency separately with live audio.

## Earlier Apple Silicon build results (2.2.2)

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
