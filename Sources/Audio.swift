@preconcurrency import AVFoundation
import ScreenCaptureKit
import Speech

func clockNow()->Double {ProcessInfo.processInfo.systemUptime}
struct Phrase {
    let text:String
    let final:Bool
    let audioEnd:Double?
}

// A separate analyzer, resampler and audio clock per direction. Never render captured sound.
final class SpeechLane:NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue=DispatchQueue(label:"Luke.audio."+UUID().uuidString,qos:.userInitiated)
    private var deviceSession:AVCaptureSession?
    private var call:SCStream?
    private var worker:Task<Void,Never>?
    private var analyzer:SpeechAnalyzer?
    private var inputs:AsyncStream<AnalyzerInput>.Continuation?
    private var target:AVAudioFormat?
    private var converter:AVAudioConverter?
    private var fed:Double=0,anchor:Double=0
    private var stopped=false
    private var invalidFrames=0
    var meter:LevelMeter?
    var phrase:((Phrase)->Void)?
    var failed:((String)->Void)?
    var ready:(()->Void)?
    private func fail(_ message:String) {
        DispatchQueue.main.async { [weak self] in
            guard let self,!self.stopped else{return}
            self.failed?(message)
        }
    }
    @MainActor func start(locale:String,mic:String?,bundle:String) async throws {
        let language=Locale(identifier:locale)
        let modules:[any SpeechModule]
        if SpeechTranscriber.isAvailable,let supported=await SpeechTranscriber.supportedLocale(equivalentTo:language) {
            let transcriber=SpeechTranscriber(locale:supported,preset:.progressiveTranscription)
            modules=[transcriber]
            worker=Task { [weak self] in
                do {
                    for try await result in transcriber.results {
                        self?.deliver(String(result.text.characters),result.isFinal,result.range.end.seconds)
                    }
                    if !Task.isCancelled {self?.fail("Recognition ended.")}
                } catch {if !Task.isCancelled{self?.fail(error.localizedDescription)}}
            }
        } else if let supported=await DictationTranscriber.supportedLocale(equivalentTo:language){
            let transcriber=DictationTranscriber(locale:supported,preset:.progressiveLongDictation)
            modules=[transcriber]
            worker=Task { [weak self] in
                do {
                    for try await result in transcriber.results {
                        self?.deliver(String(result.text.characters),result.isFinal,result.range.end.seconds)
                    }
                    if !Task.isCancelled {self?.fail("Dictation ended.")}
                } catch {if !Task.isCancelled{self?.fail(error.localizedDescription)}}
            }
        } else { throw AppError("macOS has no local speech model for \(locale). Use text input or choose another spoken language.") }
        try Task.checkCancellation()
        if let request=try await AssetInventory.assetInstallationRequest(supporting:modules) {try await request.downloadAndInstall()}
        try Task.checkCancellation()
        guard let format=await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:modules) else{throw AppError("No compatible audio format.")}
        guard !stopped else{throw CancellationError()}
        let (stream,writer)=AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy:.bufferingNewest(96))
        target=format;inputs=writer
        let engine=SpeechAnalyzer(modules:modules)
        analyzer=engine
        try await engine.start(inputSequence:stream)
        try Task.checkCancellation()
        if let mic {
            guard await AVCaptureDevice.requestAccess(for:.audio) else{throw AppError("Allow microphone access in System Settings.")}
            try Task.checkCancellation()
            guard let device=mic.isEmpty ? AVCaptureDevice.default(for:.audio) : AVCaptureDevice(uniqueID:mic) else{throw AppError("Reconnect or change your microphone.")}
            let session=AVCaptureSession(), output=AVCaptureAudioDataOutput()
            let input=try AVCaptureDeviceInput(device:device)
            guard session.canAddInput(input) else{throw AppError("Microphone unavailable.")}
            session.addInput(input)
            guard session.canAddOutput(output) else{throw AppError("Could not route microphone audio.")}
            session.addOutput(output);output.setSampleBufferDelegate(self,queue:queue)
            deviceSession=session
            NotificationCenter.default.addObserver(self,selector:#selector(interruption),name:AVCaptureSession.runtimeErrorNotification,object:session)
            NotificationCenter.default.addObserver(self,selector:#selector(interruption),name:AVCaptureSession.interruptionEndedNotification,object:session)
            queue.async{[weak self] in
                session.startRunning()
                if !session.isRunning{self?.fail("Microphone interrupted.");return}
                DispatchQueue.main.async{self?.ready?()}
            }
        } else {
            let sources=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:false)
            try Task.checkCancellation()
            guard let display=sources.displays.first else{throw AppError("No active display.")}
            let filter:SCContentFilter
            if bundle.isEmpty{
                let own=sources.applications.filter{$0.bundleIdentifier==Bundle.main.bundleIdentifier}
                filter=SCContentFilter(display:display,excludingApplications:own,exceptingWindows:[])
            }else{
                let apps=sources.applications.filter{$0.bundleIdentifier==bundle}
                guard !apps.isEmpty else{throw AppError("Open the selected calling app before starting.")}
                filter=SCContentFilter(display:display,including:apps,exceptingWindows:[])
            }
            let cfg=SCStreamConfiguration()
            cfg.capturesAudio=true;cfg.excludesCurrentProcessAudio=true;cfg.captureMicrophone=false
            cfg.sampleRate=48000;cfg.channelCount=1
            cfg.width=2;cfg.height=2;cfg.minimumFrameInterval=CMTime(value:1,timescale:1);cfg.showsCursor=false
            let capture=SCStream(filter:filter,configuration:cfg,delegate:self)
            try capture.addStreamOutput(self,type:.audio,sampleHandlerQueue:queue)
            call=capture
            try await capture.startCapture()
            if stopped || Task.isCancelled {try? await capture.stopCapture();return}
            ready?()
        }
    }
    @objc private func interruption(){fail("Audio interrupted.")}
    private func deliver(_ value:String,_ final:Bool,_ end:Double){
        let text=value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else{return}
        queue.async{ [weak self] in
            guard let self else{return}
            let estimate=self.anchor+end
            let stamp=estimate.isFinite && estimate<=clockNow() && self.anchor>0 ? estimate:nil
            DispatchQueue.main.async{ [weak self] in self?.phrase?(Phrase(text:text,final:final,audioEnd:stamp)) }
        }
    }
    func stream(_ stream:SCStream,didStopWithError error:Error){fail(error.localizedDescription)}
    func stream(_ stream:SCStream,didOutputSampleBuffer sampleBuffer:CMSampleBuffer,of type:SCStreamOutputType){if type == .audio {feed(sampleBuffer)}}
    func captureOutput(_ output:AVCaptureOutput,didOutput sampleBuffer:CMSampleBuffer,from connection:AVCaptureConnection){feed(sampleBuffer)}
    private func feed(_ sample:CMSampleBuffer){
        if !convert(sample) {
            invalidFrames+=1
            if invalidFrames==60{fail("Audio format changed.")}
        } else{invalidFrames=0}
    }
    private func convert(_ sample:CMSampleBuffer)->Bool {
        let n=CMSampleBufferGetNumSamples(sample)
        guard n>0,let target,let inputs,let desc=sample.formatDescription,
              let asbd=CMAudioFormatDescriptionGetStreamBasicDescription(desc),
              let format=AVAudioFormat(streamDescription:asbd),
              let input=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(n)) else{return false}
        input.frameLength=AVAudioFrameCount(n)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample,at:0,frameCount:Int32(n),into:input.mutableAudioBufferList)==noErr else{return false}
        if converter?.inputFormat != format {converter=AVAudioConverter(from:format,to:target)}
        let length=AVAudioFrameCount(ceil(Double(n)*target.sampleRate/format.sampleRate)+64)
        guard let converter,let output=AVAudioPCMBuffer(pcmFormat:target,frameCapacity:length) else{return false}
        var sent=false,error:NSError?
        let state=converter.convert(to:output,error:&error){ _,status in
            if sent{status.pointee = .noDataNow;return nil}
            sent=true;status.pointee = .haveData;return input
        }
        guard state != .error else{return false}
        if output.frameLength>0 {
            fed+=Double(output.frameLength)/target.sampleRate
            anchor=clockNow()-fed
            if case .dropped = inputs.yield(AnalyzerInput(buffer:output)){fail("Speech processing fell behind.")}
            meter?.observe(output)
        }
        return true
    }
    func stop(){
        stopped=true;ready=nil;phrase=nil;failed=nil
        NotificationCenter.default.removeObserver(self)
        worker?.cancel();worker=nil
        if let call{Task{try? await call.stopCapture()}}
        if let analyzer{Task{await analyzer.cancelAndFinishNow()}}
        let mic=deviceSession
        queue.async { [self] in
            mic?.stopRunning()
            inputs?.finish();inputs=nil;converter=nil
        }
    }
}

#if TESTING
extension SpeechLane {
    static func audioProbe(_ source:CMSampleBuffer) -> Bool {
        let l=SpeechLane()
        let (stream,writer)=AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy:.bufferingNewest(8))
        l.inputs=writer
        l.target=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false)
        return withExtendedLifetime(stream) {
            let ok=l.convert(source)
            writer.finish()
            return ok && l.fed>0 && l.fed<0.12
        }
    }
}
#endif
