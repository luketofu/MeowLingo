# Privacy and security

The app opens a local Chrome tab after Start. The app begins its selected capture paths only after the model check succeeds. Stop to release audio, stop the camera, close the video window and clear live text. Closing the controller also stops its session. Muting yourself in the calling app does not mute MeowLingo’s separate microphone. The menu bar control can stop translation.

| Permission | Purpose |
| --- | --- |
| Microphone | Selected input for your voice. Turn it off for typed input. |
| Camera | Physical camera for preview and captioned video. |
| Screen & System Audio Recording | ScreenCaptureKit audio from a selected app or all system audio. Only an audio output is attached. No screen images are consumed. |
| Camera extension approval | Only needed for an Apple-provisioned virtual camera build. |

The app does not record audio, video, captions or history to disk. It saves preferences, including device identifiers, languages, incoming app, window position and appearance, on the Mac. Apple SpeechAnalyzer uses local speech models. There is no cloud recognition fallback. Chrome receives source text for local translation. Downloading packs or updating Chrome and macOS may require internet access. Browser history may contain the local companion address. Browser extensions, operating system diagnostics and your calling provider operate under their own policies.

The bridge is restricted to 127.0.0.1 on TCP port 48734. A new local tab uses a fresh session value, sent in the URL fragment and a custom request header. The bridge checks Host, Origin, path, type, size and the session value. Assets contain no conversation. Text is transient. There is no remote server, analytics, paid API or application account. Keep the Chrome tab URL private and use a trusted Chrome profile. A local process with access to your browser or session can pose a risk.

Only outgoing captions are burned into video. Any app with camera access that selects the active virtual camera can receive that video. With window sharing, choose the dedicated video window. Full display sharing may expose floating captions, private messages and controls. System audio mode can include unrelated content. Tell participants that speech is being transcribed and obtain their consent before use.

## Interface preferences

MeowLingo saves recent language identifiers, selection counts and the last chosen incoming source on the Mac. Use Settings → Languages to clear language suggestions. The level meters sample existing speech buffers after they enter recognition and keep only short-lived numeric amplitudes. No extra microphone or call capture is opened. Floating subtitle overrides and accessibility preferences are local.
