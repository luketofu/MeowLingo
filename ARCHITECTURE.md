# Design and portability

The host is SwiftUI and AppKit. AVFoundation discovers devices, handles microphone authorization and supplies camera buffers. An input-only Core Audio HAL output unit supplies microphone PCM. A Core Audio process tap supplies incoming audio. SpeechAnalyzer runs independently for both audio paths, using SpeechTranscriber when available and DictationTranscriber otherwise. Each lane has a resampler, bounded input stream, transcript revision counter and timed recovery. A separate movable NSPanel displays incoming text.

### Shared microphone

The session owns one SharedMicrophone. Its serial worker resolves the saved device UID at open and on route changes. An empty UID follows the default input. The worker reads connection, rate, channel configuration and hog ownership. It waits on an exclusive or non-mixable device, and never writes hardware properties. The incoming process tap remains independent. Chrome receives text only.

MicrophoneInput.m enables input bus 1 and disables output bus 0. It configures only the unit’s client side for planar Float32 at the device’s current rate and channel count. The real-time callback renders into a preallocated ring and signals a serial drain. This drain hands owned buffers to the diagnostics meter and the outgoing lane. The lane converts to the current speech model’s format on its own queue. A full queue or render failure is surfaced. No feedback or monitoring output is connected.

HAL notifications and a one-second watchdog handle route changes, lost callbacks and recovery. Three seconds without buffers triggers reconnection with a one-to-thirty-second backoff. Valid silent buffers keep the stream open. Reader generations fence late callbacks. A microphone change leaves the recognizer timeline intact. Turning off voice input seals its draft and releases only the outgoing lane. The outgoing analyzer can restart independently during its normal recognition recovery window.

A virtual microphone would require a separate audio device, routing and installation. The built-in microphone was observed serving two independent input clients concurrently. No driver is installed.

Bridge/queue.js implements the translation model cache and incremental queue. Bridge/engine.js calls the global Translator API and probes each requested pair by translating a real sample before capture. It maintains independent pipelines with pending interim coalescing, immediate finals and model reuse. A hidden Chrome tab avoids a timer-based throttle that could otherwise add seconds. The native host rejects stale session and phrase revisions. A local HTTP long poll carries new work as soon as it arrives. Captions return by POST. A repeated request can replay the last matching reply without running the model again. The browser receives neither audio nor video.

## Why Chrome remains open

Chrome documents the API in a supported top-level document. Browser model download may require a user action. A background worker cannot own the Translator API. A genuine desktop Chrome tab provides that document and the gesture surface. The native window opens independently. Once the user starts translation, the app requests a companion tab without activating Chrome. Chrome may require a click to prepare a language pack. Keep the tab open and exempt it from Memory Saver if needed.

Electron embeds Chromium and WKWebView uses WebKit. Neither was assumed to supply Google Chrome's model service. No Electron or WKWebView compatibility claim is made. The actual supported Chrome path comes with a runtime probe. The native app has been tested with live typed translations between English and Mandarin. If the exact API is missing or blocked, the app surfaces the failure. No scraping or alternative translation service is used.

## Rendering

AppKit draws the text overlay only on changes. The compositor uses a pooled BGRA destination and a direct copy at native 720p. VideoToolbox scales mismatched input. Preview, share window and virtual camera sink receive the same composite. The extension uses a separate process, Core Media I/O stream pair and host-clock sample timestamps. The current target is 30 fps, not 60. The native preview and share window do not require the CMIO extension.

## Windows path

1. Retain the Chrome companion document, JSON commands, profile checks, revision handling and engine tests. Launch supported desktop Google Chrome on loopback. Keep per-session authorization and the first-download gesture.
2. Port the host UI to WinUI 3 with a Windows App SDK tray integration. Use Graphics Capture or Media Foundation for the camera, WASAPI capture for the microphone, and process loopback audio where supported. Keep discrete queues and exclude local playback.
3. Apple SpeechAnalyzer has no Windows version. Evaluate a licensed on-device continuous speech engine for the two speech lanes. Keep Chrome Translator unchanged. Validate latency and languages before adopting any new speech component.
4. Render text using DirectWrite and composite with Direct3D. Use a transparent, topmost desktop window for incoming text. Implement a signed Media Foundation virtual camera on supported Windows versions. Package the Windows host and camera components and rerun the six-client test matrix. No Windows binaries are included.

## Interface in 2.2

SwiftUI hosts the existing session. The native settings scene and menu bar act on that same instance. Custom glass is confined to controls with a standard material fallback and an opaque treatment for reduced transparency or higher contrast. The existing speech engine requires macOS 26, so the fallback does not enable earlier operating systems.

Audio handoff to the existing analyzer precedes a read-only meter observation. Each meter exposes an amplitude under a short lock. Only the small waveform views update on a sampling timer. The camera continues to feed AVSampleBufferDisplayLayer directly. The caption renderer chooses its Y coordinate when the text or style changes. An optional position preserves the previous bottom placement when loading older preferences. The floating NSPanel reuses one host while visible. Sharing still uses a separate video layer with no UI controls.

Packaging/refresh-icon.sh rebuilds the icon and preview artwork from the supplied photograph in Packaging/Photograph.png using the crop in Packaging/Icon.m. Design references include the [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/materials) and [SwiftUI Liquid Glass documentation](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views).
