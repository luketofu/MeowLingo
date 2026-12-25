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
    @MainActor func start(locale:String,mic:String?,bundle:String,identity:CaptureIdentity?=nil) async throws {
        let targetApp = mic == nil ? try CallTarget.selected(bundle):nil
        let language=Locale(identifier:locale)
        let modules:[any SpeechModule]
        if SpeechTranscriber.isAvailable,let supported=await SpeechTranscriber.supportedLocale(equivalentTo:language) {
            try Task.checkCancellation()
            let transcriber=SpeechTranscriber(locale:supported,preset:.timeIndexedProgressiveTranscription)
            modules=[transcriber]
            worker=Task.detached(priority:.userInitiated) { [weak self] in
                do {
                    for try await result in transcriber.results {
                        self?.deliver(result.text,result.isFinal,result.range)
                    }
                    if !Task.isCancelled {self?.fail("Recognition ended.")}
                } catch {if !Task.isCancelled{self?.fail(error.localizedDescription)}}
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
                        self?.deliver(result.text,result.isFinal,result.range)
                    }
                    if !Task.isCancelled {self?.fail("Dictation ended.")}
                } catch {if !Task.isCancelled{self?.fail(error.localizedDescription)}}
            }
        } else { throw AppError("macOS has no local speech model for \(locale). Use text input or choose another spoken language.") }
        try Task.checkCancellation()
        if let request=try await AssetInventory.assetInstallationRequest(supporting:modules) {
            try Task.checkCancellation()
            try await request.downloadAndInstall()
        }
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
    @objc private func interruption(){fail("Audio interrupted.")}
    private func deliver(_ result:AttributedString,_ final:Bool,_ range:CMTimeRange){
        let value=String(result.characters)
        let end=range.end.seconds
        var parts=[SpeechWord]()
        var prefix=""
        for run in result.runs {
            let raw=String(result[run.range].characters)
            if let time=run.audioTimeRange,time.duration.seconds>0 {
                parts.append(SpeechWord(text:prefix+raw,start:time.start.seconds,end:time.end.seconds))
                prefix=""
            } else if parts.isEmpty {prefix+=raw}
            else {parts[parts.count-1].text+=raw}
        }
        if parts.isEmpty {parts=[SpeechWord(text:value,start:range.start.seconds,end:end)]}
        let words=parts.flatMap { $0.tokens }
        let text=value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else{return}
        queue.async{ [weak self] in
            guard let self else{return}
            let estimate=self.anchor+end
            let stamp=estimate.isFinite && estimate<=clockNow() && self.anchor>0 ? estimate:nil
            DispatchQueue.main.async{ [weak self] in self?.phrase?(Phrase(text:text,final:final,audioEnd:stamp,words:words,rangeStart:range.start.seconds)) }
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
    private func convertPCM(_ input:AVAudioPCMBuffer)->Bool {
        let format=input.format,n=input.frameLength
        guard n>0,let target,let inputs else{return false}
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
        stopped=true;ready=nil;phrase=nil;failed=nil;callState=nil
        NotificationCenter.default.removeObserver(self)
        worker?.cancel();worker=nil
        call?.stop();call=nil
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

// Retain only the editable tail. Recognition can revise a range or append a new one.
struct SubtitleStream {
    private var through = -Double.infinity
    private var context=""
    private var hypothesisStart:Double?
    private var committedCharacters=0, committedTokens=0
    private var finalizedEnd = -Double.infinity
    private var tail=[SpeechWord]()
    private var anchor:Double?
    var current:Phrase? {
        guard let end=tail.last?.end else{return nil}
        return Phrase(text:tail.map(\.text).joined().trimmingCharacters(in:.whitespacesAndNewlines),
                      final:false,audioEnd:anchor.map{$0+end})
    }

    mutating func finish()->Phrase? {
        guard let phrase=current,let last=tail.last else{return nil}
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
        guard let first=words.first,let last=words.last else{return [phrase]}
        guard last.end>finalizedEnd else{return []}
        if let end=phrase.audioEnd {anchor=end-last.end}
        let start=phrase.rangeStart ?? first.start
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
        if phrase.final {
            finalizedEnd=last.end
            // Keep the lexical boundary for a replay of this same range.
            // A later end timestamp alone doesn't imply another spoken word.
            through=max(through,last.end)
        }
        guard !incoming.isEmpty else{return []}

        // Replace only the revised time range. Clearing the whole tail here
        // drops earlier words when two consecutive results share one card.
        let after=revising ? []:tail.filter{($0.start+$0.end)/2 >= last.end}
        tail.removeAll{($0.start+$0.end)/2 >= start}
        if let left=tail.last?.text.last,let right=incoming[0].text.first,
           left.isASCII && right.isASCII && (left.isLetter || left.isNumber) &&
           (right.isLetter || right.isNumber) {
            incoming[0].text=" "+incoming[0].text
        }
        let merged=tail+incoming
        tail.removeAll(keepingCapacity:true)
        var output=[Phrase]()
        var width=0
        for word in merged+after {
            if let previous=tail.last,let start=tail.first?.start {
                let duration=previous.end-start
                let next=word.text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
                let clause=["and","but","because","so","then","但是","所以","因为","然后","如果"].contains(next)
                if word.start-previous.end >= 0.5 || duration >= 3.8 || width>=52 ||
                    (duration >= 2 && clause) || (phrase.final && word.start >= last.end) {
                    if let done=finish(){output.append(done)}
                }
            }
            if tail.isEmpty {width=0}
            width+=word.text.reduce(0){$0+($1.isASCII ? 1:2)}
            tail.append(word)
            let content=word.text.trimmingCharacters(in:.whitespacesAndNewlines)
            let unquoted=content.reversed().drop(while:{"”’\"」』】）》".contains($0)})
            guard let mark=unquoted.first,let start=tail.first?.start else{continue}
            let duration=word.end-start
            let period=mark=="." && content.count>2 &&
                !["dr.","mr.","mrs.","ms.","e.g.","i.e."].contains(content.lowercased())
            if "。！？!?؟।".contains(mark) || period ||
                (duration>=2 && ",，、；;：:".contains(mark)) ||
                (phrase.final && word.end==last.end) {
                if let done=finish(){output.append(done)}
            }
        }
        if let current {output.append(current)}
        return output
    }
}
