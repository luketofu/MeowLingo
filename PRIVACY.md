# Privacy and security

The app opens a local Chrome tab after Start. The app begins its selected translation capture paths only after the model check succeeds. Separately, Check audio opens the selected caller audio source to measure its signal without transcription. Stop releases audio and the camera and hides the video window and floating subtitles. Conversation cards remain visible in memory for review. Starting a fresh session clears both feeds. A device change or retry after a companion interruption keeps the current conversation. Quit MeowLingo to clear it immediately.

**Settings → Audio → Check microphone** starts a separate, explicitly requested level check while translation is idle. It uses the selected microphone even when voice translation is off. It runs for up to 15 seconds after the permission response and stops when you leave the pane, choose Stop check or start translation. It computes input levels in memory without transcribing, writing recordings or sending audio. During translation, diagnostics observe the same capture stream. Opening the pane alone only checks device information and permission. Exclusive access is shown as a process ID when the device reports one.

Closing the controller also stops its session. Muting yourself in the calling app does not mute MeowLingo’s separate microphone. The menu bar control can stop translation.

| Permission | Purpose |
| --- | --- |
| Microphone | Selected input for your voice. Turn it off for typed input. |
| Camera | Physical camera for preview and captioned video. |
| Screen & System Audio Recording | A Core Audio process tap receives the selected app’s output or all system audio. No display images are captured. |
| Camera extension approval | Only needed for an Apple-provisioned virtual camera build. |

For microphone and caller recognition recovery, each input has its own temporary in-memory buffer. Each buffer retains recent audio since the last confirmed range, normally up to eight seconds plus a small block of processed samples. During an analyzer restart the recovery window can extend to 20 seconds. Stop releases the buffer.

The app does not record audio, video, captions or history to disk. It saves preferences, including device identifiers, languages, incoming app, window position, transcript mode, font size, collapsed state and appearance, on the Mac. Apple SpeechAnalyzer uses local speech models. There is no cloud recognition fallback. Chrome receives source text for local translation. Downloading packs or updating Chrome and macOS may require internet access. Browser history may contain the local companion address. Browser extensions, operating system diagnostics and your calling provider operate under their own policies.

The bridge is restricted to 127.0.0.1 on TCP port 48734. A new local tab uses a fresh session value, sent in the URL fragment and a custom request header. The bridge checks Host, Origin, path, type, size and the session value. Assets contain no conversation. Text is transient. There is no remote server, analytics, paid API or application account. Keep the Chrome tab URL private and use a trusted Chrome profile. A local process with access to your browser or session can pose a risk.

Only outgoing captions are burned into video. Any app with camera access that selects the active virtual camera can receive that video. With window sharing, choose the dedicated video window. Full display sharing may expose floating captions, private messages and controls. System audio mode can include unrelated content. Tell participants that speech is being transcribed and obtain their consent before use.

## Interface preferences

MeowLingo saves recent language identifiers, selection counts and the last chosen incoming source on the Mac. Use Settings → Languages to clear language suggestions. The level meters sample existing speech buffers after they enter recognition and keep only short-lived numeric amplitudes. During translation, meters reuse the existing capture streams. Floating subtitle overrides and accessibility preferences are local.
