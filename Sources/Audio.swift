@preconcurrency import AVFoundation
import Speech

func clockNow()->Double {ProcessInfo.processInfo.systemUptime}
struct Phrase {
    let text:String
    let final:Bool
    let audioEnd:Double?
    var words:[SpeechWord]=[]
    var rangeStart:Double?
}

// A separate analyzer, resampler and audio clock per direction. Never render captured sound.
final class SpeechLane:NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue=DispatchQueue(label:"Luke.audio."+UUID().uuidString,qos:.userInitiated)
    private var deviceSession:AVCaptureSession?
    private var call:CallAudio?
    var callState:((String)->Void)?
    private var worker:Task<Void,Never>?
    private var analyzer:SpeechAnalyzer?
    private var detector:Task<Void,Never>?
    private var recovery:Task<Void,Never>?
    private var speechLocale:String?
    private var generation=0, failures=0
    private(set) var reconnecting=false
    // Capture-queue only. Retain unacknowledged audio briefly in memory so an
    // analyzer restart can replay the gap on exactly the same sample timeline.
    private var replay=[(start:Double,time:Double,input:AnalyzerInput)]()
    private var replayHead=0
    private var recovering=false
    private var replayThrough=0.0
    private var acknowledged=0.0
    private var inputs:AsyncStream<AnalyzerInput>.Continuation?
    private var target:AVAudioFormat?
    private var converter:AVAudioConverter?
    private var samples:Int64=0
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
    @MainActor func start(locale:String,mic:String?,bundle:String,identity:CaptureIdentity?=nil) async throws {
        let targetApp = mic == nil ? try CallTarget.selected(bundle):nil
        speechLocale=locale
        try await openAnalyzer(locale:locale)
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
            guard let targetApp,let identity else{throw AppError("Choose a calling app first.")}
            let tap=CallAudio(queue:queue,receive:{ [weak self] pcm in
                guard let self else{return}
                self.checkConversion(self.convertPCM(pcm))
            },state:{ [weak self] text in
                DispatchQueue.main.async{[weak self] in self?.callState?(text)}
            },failure:{ [weak self] message in self?.fail(message) })
            call=tap
            try await tap.start(targetApp,identity:identity)
            try Task.checkCancellation()
        }
    }
    @MainActor private func openAnalyzer(locale:String) async throws {
        generation+=1
        let epoch=generation
        // Let Apple timestamp contiguous samples. Only results need an offset
        // when we replay unacknowledged audio into a fresh recognizer.
        let offset=queue.sync { replayHead < replay.count ? replay[replayHead].start:fed }
        let language=Locale(identifier:locale)
        var modules:[any SpeechModule]
        if SpeechTranscriber.isAvailable,let supported=await SpeechTranscriber.supportedLocale(equivalentTo:language) {
            try Task.checkCancellation()
            let transcriber=SpeechTranscriber(locale:supported,preset:.timeIndexedProgressiveTranscription)
            modules=[transcriber]
            worker=Task.detached(priority:.userInitiated) { [weak self] in
                do {
                    for try await result in transcriber.results {
                        self?.deliver(result.text,result.isFinal,result.range,epoch,offset)
                    }
                    if !Task.isCancelled {self?.recognitionEnded(epoch,"Recognition ended.")}
                } catch {if !Task.isCancelled{self?.recognitionEnded(epoch,error.localizedDescription)}}
            }
        } else if let supported=await DictationTranscriber.supportedLocale(equivalentTo:language){
            try Task.checkCancellation()
            var preset=DictationTranscriber.Preset.progressiveLongDictation
            preset.attributeOptions.insert(.audioTimeRange)
            let transcriber=DictationTranscriber(locale:supported,preset:preset)
            modules=[transcriber]
            worker=Task.detached(priority:.userInitiated) { [weak self] in
                do {
                    for try await result in transcriber.results {
                        self?.deliver(result.text,result.isFinal,result.range,epoch,offset)
                    }
                    if !Task.isCancelled {self?.recognitionEnded(epoch,"Dictation ended.")}
                } catch {if !Task.isCancelled{self?.recognitionEnded(epoch,error.localizedDescription)}}
            }
        } else { throw AppError("macOS has no local speech model for \(locale). Use text input or choose another spoken language.") }
        try Task.checkCancellation()
        if speechLocale != nil {
            let vad = SpeechDetector(detectionOptions:.init(sensitivityLevel:.medium),reportResults:true)
            modules.append(vad)
            detector=Task.detached(priority:.userInitiated) { [weak self] in
                // The local PCM gate remains available if a detector stops.
                do {
                    for try await event in vad.results {
                        if Task.isCancelled {return}
                        self?.meter?.detect(speech:event.speechDetected,through:offset+event.range.end.seconds)
                    }
                } catch {return}
            }
        }
        if let request=try await AssetInventory.assetInstallationRequest(supporting:modules) {
            try Task.checkCancellation()
            try await request.downloadAndInstall()
        }
        try Task.checkCancellation()
        guard let format=await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:modules) else{throw AppError("No compatible audio format.")}
        guard !stopped else{throw CancellationError()}
        let (stream,writer)=AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy:.bufferingOldest(2048))
        let engine=SpeechAnalyzer(modules:modules)
        analyzer=engine
        try await engine.start(inputSequence:stream)
        try Task.checkCancellation()
        guard !stopped,epoch==generation else{throw CancellationError()}
        try queue.sync {
            if let target, target != format { throw AppError("Speech audio format changed.") }
            target=format
            inputs=writer
            for frame in replay.dropFirst(replayHead) {
                if case .dropped=writer.yield(frame.input) {throw AppError("Recognition recovery queue full.")}
            }
            recovering=false
        }
    }

    private func recognitionEnded(_ epoch:Int,_ message:String) {
        // Drain transcript callbacks already enqueued before replacing the worker.
        queue.async { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self,!self.stopped,self.generation==epoch else{return}
                self.resumeRecognition(message)
            }
        }
    }
    @MainActor private func resumeRecognition(_ message:String) {
        guard let locale=speechLocale, failures<3 else {fail(message);return}
        failures+=1
        generation+=1
        reconnecting=true
        detector?.cancel()
        worker?.cancel()
        let old=analyzer
        queue.sync {
            recovering=true
            replayThrough=fed
            inputs?.finish()
            inputs=nil
        }
        recovery=Task { [weak self] in
            await old?.cancelAndFinishNow()
            guard let self,!self.stopped,!Task.isCancelled else{return}
            do {
                try await self.openAnalyzer(locale:locale)
                self.reconnecting=false
            } catch {
                if !Task.isCancelled {self.fail(error.localizedDescription)}
            }
        }
    }
    // Ask for the last in-progress words without stopping the audio stream.
    @MainActor func settle() async {
        guard !stopped,!reconnecting,let analyzer else {return}
        do { try await analyzer.finalize(through:nil) }
        catch { /* Recognition can already have finalized this range. */ }
    }
    @objc private func interruption(){fail("Audio interrupted.")}
    private func deliver(_ result:AttributedString,_ final:Bool,_ range:CMTimeRange,_ epoch:Int,_ offset:Double){
        let value=String(result.characters)
        let end=offset+range.end.seconds
        var parts=[SpeechWord]()
        var prefix=""
        for run in result.runs {
            let raw=String(result[run.range].characters)
            if let time=run.audioTimeRange,time.duration.seconds>0 {
                parts.append(SpeechWord(text:prefix+raw,start:offset+time.start.seconds,end:offset+time.end.seconds))
                prefix=""
            } else if parts.isEmpty {prefix+=raw}
            else {parts[parts.count-1].text+=raw}
        }
        if parts.isEmpty {parts=[SpeechWord(text:value,start:offset+range.start.seconds,end:end)]}
        let words=parts.flatMap { $0.tokens }
        let text=value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else{return}
        queue.async{ [weak self] in
            guard let self else{return}
            // Replayed partials must catch up to the interrupted clock before
            // they can replace the visible transcript.
            if !final && end < self.replayThrough {return}
            let estimate=self.anchor+end
            let stamp=estimate.isFinite && estimate<=clockNow() && self.anchor>0 ? estimate:nil
            DispatchQueue.main.async{ [weak self] in
                guard let self,!self.stopped,self.generation==epoch else{return}
                self.failures=0
                self.phrase?(Phrase(text:text,final:final,audioEnd:stamp,words:words,rangeStart:offset+range.start.seconds))
                // A volatile range may extend into words still being decoded.
                // Retire replay audio only at an immutable ASR boundary.
                if final,self.speechLocale != nil {
                    self.queue.async {
                        self.acknowledged=max(self.acknowledged,end)
                        self.trimReplay()
                    }
                }
            }
        }
    }
    func captureOutput(_ output:AVCaptureOutput,didOutput sampleBuffer:CMSampleBuffer,from connection:AVCaptureConnection){feed(sampleBuffer)}
    private func feed(_ sample:CMSampleBuffer){
        checkConversion(convert(sample))
    }
    private func checkConversion(_ valid:Bool){
        if !valid {
            invalidFrames+=1
            if invalidFrames==60{fail("Audio format changed.")}
        } else{invalidFrames=0}
    }
    private func convert(_ sample:CMSampleBuffer)->Bool {
        let n=CMSampleBufferGetNumSamples(sample)
        guard n>0,let desc=sample.formatDescription,
              let asbd=CMAudioFormatDescriptionGetStreamBasicDescription(desc),
              let format=AVAudioFormat(streamDescription:asbd),
              let input=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(n)) else{return false}
        input.frameLength=AVAudioFrameCount(n)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample,at:0,frameCount:Int32(n),into:input.mutableAudioBufferList)==noErr else{return false}
        return convertPCM(input)
    }
    private func trimReplay() {
        let through=max(acknowledged,fed-(recovering ? 20:8))
        while replayHead<replay.count && replay[replayHead].time<=through {replayHead+=1}
        if replayHead>64 {
            replay.removeFirst(replayHead)
            replayHead=0
        }
    }
    private func convertPCM(_ input:AVAudioPCMBuffer)->Bool {
        let format=input.format,n=input.frameLength
        guard n>0,let target,inputs != nil || recovering else{return false}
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
            let start=fed
            samples+=Int64(output.frameLength)
            fed=Double(samples)/target.sampleRate
            anchor=clockNow()-fed
            let input=AnalyzerInput(buffer:output)
            if speechLocale != nil {
                if recovering, replayHead<replay.count, fed-replay[replayHead].time>20 {
                    fail("Recognition could not recover within 20 seconds.")
                    return false
                }
                replay.append((start,fed,input))
                trimReplay()
            }
            if case .dropped = inputs?.yield(input){fail("Speech processing fell behind.")}
            meter?.observe(output)
        }
        return true
    }
    func stop(){
        stopped=true;ready=nil;phrase=nil;failed=nil;callState=nil
        NotificationCenter.default.removeObserver(self)
        recovery?.cancel();recovery=nil
        detector?.cancel();detector=nil
        worker?.cancel();worker=nil
        call?.stop();call=nil
        if let analyzer{Task{await analyzer.cancelAndFinishNow()}}
        let mic=deviceSession
        queue.async { [self] in
            mic?.stopRunning()
            inputs?.finish();inputs=nil;converter=nil;replay.removeAll();replayHead=0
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

struct SpeechWord:Sendable {
    var text:String
    let start:Double,end:Double

    // Volatile results sometimes have only a phrase time range. Keep the exact
    // source spelling and spacing, and estimate internal times only for those runs.
    var tokens:[SpeechWord] {
        guard text.count>1 else{return [self]}
        var boundaries=[String.Index]()
        text.enumerateSubstrings(in:text.startIndex..<text.endIndex,options:[.byWords,.substringNotRequired]) { _,range,_,_ in
            boundaries.append(range.lowerBound)
        }
        guard boundaries.count>1 else{return [self]}
        boundaries[0]=text.startIndex
        boundaries.append(text.endIndex)
        let count=Double(boundaries.count-1)
        return (0..<(boundaries.count-1)).map { i in
            let raw=String(text[boundaries[i]..<boundaries[i+1]])
            return SpeechWord(text:raw,start:start+(end-start)*Double(i)/count,
                              end:start+(end-start)*Double(i+1)/count)
        }
    }
}

// Each direction owns one independent utterance. Recognition boundaries can
// revise it. Only the session commits it on sampled silence or explicit finish.
struct SubtitleStream {
    private var retained = ""
    private var retainedEnd: Double?
    private var liveText = ""
    private var lastRangeEnd = -Double.infinity
    private(set) var lastRangeFinal = false
    private var windowPrefix: (index:Int, text:String)?

    // A device interruption can reset Apple's time origin. Retain all the words
    // but never compare timestamps from two different analyzer clocks.
    mutating func changeClock() {
        let active = current
        self = SubtitleStream()
        retained = active?.text ?? ""
        liveText = retained
        retainedEnd = active?.audioEnd
    }
    private var through = -Double.infinity
    private var context=""
    private var hypothesisStart:Double?
    private var committedCharacters=0, committedTokens=0
    private var finalizedEnd = -Double.infinity
    private var tail=[SpeechWord]()
    private var anchor:Double?
    var current:Phrase? {
        guard !liveText.isEmpty else { return nil }
        return Phrase(text:liveText,final:false,audioEnd:tail.last.flatMap { word in
            anchor.map { $0 + word.end }
        } ?? retainedEnd)
    }

    mutating func finish()->Phrase? {
        guard let phrase=current else{return nil}
        retained=""; retainedEnd=nil; liveText=""; windowPrefix=nil
        guard let last=tail.last else {
            return Phrase(text:phrase.text,final:true,audioEnd:phrase.audioEnd)
        }
        finalizedEnd=max(finalizedEnd,last.end)
        let key=Self.key(phrase.text)
        // A card can include words from earlier, adjacent recognition ranges.
        // Only count words belonging to the window that can still be revised.
        if let start=hypothesisStart {
            for word in tail where (word.start+word.end)/2 >= start {
                committedCharacters+=Self.key(word.text).count
                committedTokens+=1
            }
        }
        context=String((context+key).suffix(24))
        through=max(through,last.end)
        tail.removeAll(keepingCapacity:true)
        return Phrase(text:phrase.text,final:true,audioEnd:phrase.audioEnd)
    }

    private static func key(_ text:String)->String {
        text.lowercased().filter{$0.isLetter || $0.isNumber}
    }

    // Use a small suffix to locate an already displayed prefix. The normal
    // path touches only the last few committed words even in a growing result.
    private func boundary(in words:[SpeechWord])->(skip:Int,remainder:SpeechWord?) {
        let expected=context.suffix(committedCharacters)
        if committedTokens<=words.count {
            var suffix=""
            for word in words.prefix(committedTokens).reversed() {
                suffix=Self.key(word.text)+suffix
                if suffix.count>=expected.count {break}
            }
            if suffix.hasSuffix(expected) {return (committedTokens,nil)}
        }

        // Token boundaries, spelling and punctuation may change between a
        // progressive result and the final transcript. Align near the old cut.
        var length=0, best=0, bestMatch=0, distance=Int.max
        var suffix=""
        for (index,word) in words.enumerated() {
            let token=Self.key(word.text)
            let offset=committedCharacters-length
            if offset>0 && offset<token.count && (suffix+token.prefix(offset)).hasSuffix(expected) {
                // A new run can span both sides of a Mandarin or Japanese cut.
                var remaining=offset
                for i in word.text.indices {
                    let c=word.text[i]
                    guard c.isLetter || c.isNumber else{continue}
                    if remaining==0 {
                        if !c.isASCII {
                            let time=word.start+(word.end-word.start)*Double(offset)/Double(token.count)
                            return (index+1,SpeechWord(text:String(word.text[i...]),start:time,end:word.end))
                        }
                        break
                    }
                    remaining-=1
                }
            }
            length+=token.count
            suffix=String((suffix+token).suffix(24))
            let delta=abs(length-committedCharacters)
            if length>committedCharacters+12 {break}
            if delta>12 {continue}
            let matching=zip(expected.reversed(),suffix.reversed()).prefix{$0==$1}.count
            let score=matching>=min(4,expected.count) ? matching:0
            if score>bestMatch || (score==bestMatch && delta<distance) {
                bestMatch=score;distance=delta;best=index+1
            }
        }
        return (distance==Int.max ? words.count:best,nil)
    }

    mutating func update(_ phrase:Phrase)->[Phrase] {
        let words=phrase.words
        guard let first=words.first,let last=words.last,first.start.isFinite,last.end.isFinite,last.end>first.start else {
            return untimed(phrase)
        }
        guard last.end>finalizedEnd else{return []}
        if let end=phrase.audioEnd {anchor=end-last.end}
        var start=phrase.rangeStart ?? first.start
        // Apple can align a final more tightly than the volatile range it
        // replaces. Match its opening words or whole range before splicing,
        // otherwise the provisional first and last tokens can survive twice.
        if !lastRangeFinal, let prior=hypothesisStart, prior != start,
           let window=windowPrefix, start<lastRangeEnd, last.end>prior {
            let old=Self.key(tail.dropFirst(window.index).prefix(4).map(\.text).joined())
            let new=Self.key(words.prefix(4).map(\.text).joined())
            let common=zip(old,new).prefix{$0==$1}.count
            let matching = common>=min(6,min(old.count,new.count)) && common>0
            let realigned = phrase.final && abs(start-prior)<0.65 &&
                abs(last.end-lastRangeEnd)<1.25 && words.count >= tail.count-window.index-1
            let fullRevision: Bool
            if phrase.final && !matching && !realigned {
                let oldText=Self.key(tail.dropFirst(window.index).map(\.text).joined())
                let newText=Self.key(phrase.text)
                // A narrower final may report only the end of a complete
                // hypothesis. Its audio start is not a lexical cut point.
                // In particular, approximate volatile word times can be off
                // by a whole second after silence. Preserve the exact overlap.
                let suffixOnly = newText.count >= 4 && oldText.hasSuffix(newText)
                let leadingNoise = oldText.count >= 4 && newText.hasSuffix(oldText) &&
                    phrase.text.first?.isPunctuation == true
                if start > prior, last.end <= lastRangeEnd+0.1, suffixOnly || leadingNoise {
                    lastRangeFinal=true
                    return []
                }
                fullRevision=oldText.count>=4 && newText.contains(oldText)
            } else { fullRevision=false }
            if matching || realigned || fullRevision {start=prior}
        }
        let revising=hypothesisStart==start
        let skip:Int
        var remainder:SpeechWord?
        if revising {
            (skip,remainder)=committedCharacters>0 ? boundary(in:words):(0,nil)
            if skip != committedTokens && remainder==nil && skip<words.count {
                committedTokens=skip
                committedCharacters=words.prefix(skip).reduce(0){$0+Self.key($1.text).count}
            }
        } else {
            hypothesisStart=start
            skip=words.prefix{($0.start+$0.end)/2 <= through}.count
            committedTokens=skip
            committedCharacters=words.prefix(skip).reduce(0){$0+Self.key($1.text).count}
        }
        var incoming=Array(words.dropFirst(skip))
        if let remainder {incoming.insert(remainder,at:0)}
        guard !incoming.isEmpty else {return []}
        // Apple can deliver punctuation alone after silence, including as
        // the only remainder of a cumulative final. Never open a new turn
        // for it. Keep punctuation on a live turn and even one-word answers.
        if liveText.isEmpty && !incoming.contains(where:{ Self.hasContent($0.text) }) {return []}
        let prior=liveText
        // Only discard words covered by this revision. A late result for
        // an earlier range must not remove the words spoken after it.
        let upper = revising && !lastRangeFinal ? max(lastRangeEnd,last.end):last.end
        lastRangeEnd=last.end
        lastRangeFinal=phrase.final
        if let end=tail.last?.end, start < end {
            // Cumulative hypotheses repeatedly replace the same suffix.
            // Reuse the prefix, even after many minutes of uninterrupted speech.
            let cached = revising ? windowPrefix:nil
            let lower = cached?.index ?? tail.firstIndex { ($0.start+$0.end)*0.5 >= start } ?? tail.endIndex
            let right = tail[lower...].firstIndex { ($0.start+$0.end)*0.5 >= upper } ?? tail.endIndex
            if let cached {liveText=cached.text}
            else {
                liveText=retained
                for item in tail[..<lower] {Self.append(item.text,to:&liveText)}
            }
            windowPrefix=(lower,liveText)
            tail.replaceSubrange(lower..<right,with:incoming)
            for item in tail[lower...] { Self.append(item.text,to:&liveText) }
        } else {
            windowPrefix=(tail.count,liveText)
            tail.append(contentsOf:incoming)
            for item in incoming { Self.append(item.text,to:&liveText) }
        }
        guard liveText != prior,let current else{return []}
        return [current]
    }
    private static func hasContent(_ value:String)->Bool {
        value.contains { !$0.isWhitespace && !$0.isPunctuation }
    }
    // Fallback for a recognizer with no usable time indices. Cumulative text
    // replaces its draft, while overlapping suffixes join at word boundaries.
    private mutating func untimed(_ phrase:Phrase)->[Phrase] {
        let text=phrase.text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,!liveText.isEmpty || Self.hasContent(text) else{return []}
        let old=liveText
        if text.hasPrefix(old) { liveText=text }
        else {
            let a=SpeechWord(text:old,start:0,end:1).tokens.map(\.text)
            let b=SpeechWord(text:text,start:0,end:1).tokens.map(\.text)
            let limit=min(a.count,b.count)
            var overlap=limit
            while overlap>0 && a.suffix(overlap).map(Self.key) != b.prefix(overlap).map(Self.key) {overlap-=1}
            if overlap==0 && !lastRangeFinal && a.first.map(Self.key)==b.first.map(Self.key) {
                liveText=text
            } else if overlap<b.count {
                Self.append(b.dropFirst(overlap).joined(),to:&liveText)
            }
        }
        let result=liveText
        changeClock()
        retained=result;liveText=result;retainedEnd=phrase.audioEnd
        lastRangeFinal=phrase.final
        guard result != old,let current else{return []}
        return [current]
    }
    private static func append(_ raw:String, to text:inout String) {
        let token=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let right=token.first else{return}
        if let left=text.last, raw.first?.isWhitespace == true ||
           (spaced(right) && (right.isLetter || right.isNumber) &&
           ((spaced(left) && (left.isLetter || left.isNumber)) || ",.;:!?".contains(left))) {
            text.append(" ")
        }
        text+=token
    }
    private static func spaced(_ c: Character) -> Bool {
        guard let value=c.unicodeScalars.first?.value else {return false}
        return value < 0x250 || (0xAC00...0xD7A3).contains(value)
    }
}

#if SPEECH_REPLAY
extension SpeechLane {
    @MainActor func prepareReplay(_ locale:String) async throws {
        speechLocale=locale
        try await openAnalyzer(locale:locale)
    }
    @MainActor func restartReplay() {resumeRecognition("Test interruption")}
    func replayBlock(_ buffer:AVAudioPCMBuffer) throws {
        guard queue.sync(execute:{ convertPCM(buffer) }) else {throw AppError("Audio conversion failed.")}
    }
}
#endif
