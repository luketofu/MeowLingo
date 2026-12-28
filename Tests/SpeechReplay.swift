// Standalone integration test entry point. Only compiled by speech-replay.sh.
// Exercise the real local speech and translation services on generated voice,
// without recording devices, using MeowLingo's own Session, bridge and timeline.
import SwiftUI
import AVFoundation

private final class VoiceEnd:NSObject,AVSpeechSynthesizerDelegate {
    let writer:AsyncStream<AVAudioPCMBuffer>.Continuation
    init(_ writer:AsyncStream<AVAudioPCMBuffer>.Continuation){self.writer=writer}
    func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didFinish utterance:AVSpeechUtterance) {
        writer.finish()
    }
}

@main struct SpeechReplay:App {
    @StateObject private var session=Session()
    @ViewState private var status="Ready"
    @ViewState private var events=""
    @ViewState private var busy=false
    @ViewState private var rapid=false
    var body:some Scene {
        Window("MeowLingo • Speech regression",id:"speech-test"){
            HStack(spacing:18) {
                Conversation(session:session,horizontal:false).frame(width:360,height:490)
                Divider()
                VStack(alignment:.leading) {
                    HStack {
                        Button("English"){run("en")}
                        Button("Mandarin"){run("zh")}
                        Button("Restart during English"){run("en",restart:true)}
                        Button("Two turns"){run("en",turns:true)}
                        Button("Long speech"){run("en",long:true)}
                    }.disabled(busy)
                    HStack {
                        Button("Caller English"){run("en",caller:true)}
                        Button("Caller Mandarin"){run("zh",caller:true)}
                        Button("Caller restart"){run("en",restart:true,caller:true)}
                        Button("Caller pauses"){run("zh",turns:true,caller:true)}
                    }.disabled(busy)
                    HStack {
                        ForEach([10,30,60,300],id:\.self) { seconds in
                            Button("EN \(seconds)s"){run("en",caller:true,duration:seconds)}
                            Button("ZH \(seconds)s"){run("zh",caller:true,duration:seconds)}
                        }
                    }.disabled(busy)
                    Toggle("Rapid speech",isOn:$rapid).disabled(busy)
                    Text(status).textSelection(.enabled)
                    ScrollView {Text(events).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}
                }.padding().frame(width:700,height:455)
            }.padding(14).frame(height:530)
                .onDisappear {session.stop()}
        }
    }
    @MainActor private func run(_ language:String,restart:Bool=false,long:Bool=false,turns:Bool=false,caller:Bool=false,duration:Int=0) {
        guard !busy,Bundle.main.bundleIdentifier=="com.luke.MeowLingo.SpeechReplay" else{return}
        busy=true
        events=""
        status="Preparing local models"
        let side=caller ? "in":"out"
        let meter=caller ? session.callerMeter:session.micMeter
        let feed=caller ? session.incomingFeed:session.outgoingFeed
        let display=caller ? session.callerSubtitles:session.outgoingSubtitles
        let city=language=="zh" ? "重庆是一座非常有趣的城市，因为那里有令人惊叹的建筑、美丽的山脉，还有直接穿过居民楼的列车。":"Chongqing is a very interesting city because it has incredible architecture, beautiful mountains, and trains that pass directly through residential buildings."
        let sample=caller ? city:language=="zh" ? "我不知道这个能不能用，但是我叫卢克。":"I don't know if this is working or not, but my name is Luke."
        let passage="Today I went to the supermarket and bought some fruit for my family. After that we walked home together and cooked a delicious meal."
        var script=long ? Array(repeating:passage,count:10)+[sample]:(turns ? [sample,sample]:[sample])
        let locale=language=="zh" ? "zh-CN":"en-US"
        let lane=SpeechLane()
        let other=language=="zh" ? "en":"zh"
        session.prefs=Settings(from:caller ? other:language,to:caller ? language:other,
            call:caller ? "replay":"off",outgoing:false,useCamera:false,floating:false)
        session.outgoingSubtitles.restoreDefaults()
        session.start()
        session.attachReplay(lane,side:side)
        lane.meter=meter
        session.lanes[side]?.status="Listening"

        var finalRanges=[String]()
        var healthy=true
        lane.failed={message in healthy=false;events+="Error "+message+"\n"}
        lane.phrase={p in
            if p.final { finalRanges.append(p.text) }
            session.accept(side,p)
            let range=String(format:"%.2f..%.2f",p.rangeStart ?? -1,p.words.last?.end ?? -1)
            events=String((events+"\(range) \(p.final ? "F":"P") \(p.text)\n").suffix(1600))
        }
        Task { @MainActor in
            defer {lane.stop();session.stop();busy=false}
            do {
                try await lane.prepareReplay(locale)
                for _ in 0..<900 where !session.prepared {
                    try await Task.sleep(for:.milliseconds(100))
                }
                guard session.prepared else {throw AppError(session.chrome)}
                status="Preparing synthesized speech"
                var segments=[String:[AVAudioPCMBuffer]]()
                for text in Set(script) {
                    let synth=AVSpeechSynthesizer()
                    let voice=AVSpeechUtterance(string:text)
                    voice.voice=AVSpeechSynthesisVoice(language:locale)
                    if rapid {voice.rate=0.56}
                    let (stream,writer)=AsyncStream<AVAudioPCMBuffer>.makeStream()
                    let end=VoiceEnd(writer)
                    synth.delegate=end
                    synth.write(voice) { buffer in
                        guard let pcm=buffer as? AVAudioPCMBuffer,pcm.frameLength>1 else{writer.finish();return}
                        writer.yield(pcm)
                    }
                    for await input in stream { segments[text,default:[]].append(input) }
                    withExtendedLifetime((synth,end)){}
                }
                if duration>0, let blocks=segments[sample] {
                    let length=blocks.reduce(0.0){$0+Double($1.frameLength)/$1.format.sampleRate}
                    guard length>0.1 else {throw AppError("No usable speech.")}
                    script=Array(repeating:sample,count:Int(ceil(Double(duration)/length)))
                }
                var seconds=0.0, restarted=false, format:AVAudioFormat?
                func deliver(_ pcm:AVAudioPCMBuffer) throws {
                    if caller {try lane.replayBlock(pcm)}
                    else if !lane.acceptMicrophone(pcm) {throw AppError("Microphone delivery overloaded.")}
                }
                func feedSilence(_ format: AVAudioFormat, count:Int) async throws {
                    let n=AVAudioFrameCount(format.sampleRate/20)
                    let quiet=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:n)!
                    quiet.frameLength=n
                    for buffer in UnsafeMutableAudioBufferListPointer(quiet.mutableAudioBufferList) {
                        memset(buffer.mData!,0,Int(buffer.mDataByteSize))
                    }
                    for _ in 0..<count {
                        try deliver(quiet)
                        try await Task.sleep(for:.milliseconds(50))
                    }
                }
                for (i,text) in script.enumerated() {
                    if turns,let format,i==1 {
                        try await feedSilence(format,count:45)
                        session.outgoingSubtitles.setPause(0.3)
                        session.outgoingSubtitles.setSpeed(0.8)
                    }
                    guard let blocks=segments[text] else {throw AppError("No voice samples available.")}
                    for input in blocks {
                        format=input.format
                        let duration=Double(input.frameLength)/input.format.sampleRate
                        if restart && !restarted && seconds>1.95 {
                            lane.restartReplay()
                            restarted=true
                        }
                        try deliver(input)
                        seconds+=duration
                        status=String(format:"%.1f s • %d cards • ",seconds,feed.cards.count)+String((session.lanes[side]?.original ?? "").suffix(120))
                        try await Task.sleep(for:.seconds(duration))
                    }
                }
                status="Measuring silence"
                guard let format else{throw AppError("No voice samples available.")}
                try await feedSilence(format,count:70)
                for _ in 0..<30 where session.history.last?.complete != true {
                    try await Task.sleep(for:.milliseconds(100))
                }
                let all=session.history.map{$0.original+" / "+$0.translation}.joined(separator:" • ")
                let page=display.visible?.translation ?? "(expired)"
                status=String(format:"Finished %.2f s, %d finalized, %d cards, %d requests, quiet %.1f s",seconds,session.history.count,feed.cards.count,session.lanes[side]?.seq ?? 0,meter.quiet)
                func normalized(_ s:String)->String {s.lowercased().filter{$0.isLetter || $0.isNumber}}
                let full=session.history.map(\.original).joined()
                let opposite=caller ? session.outgoingFeed:session.incomingFeed
                status+=" • \(finalRanges.count) ASR ranges • \(script.count) passages • \(opposite.cards.count) other cards"
                status+=" • match ASR \(normalized(finalRanges.joined())==normalized(full)) • match script \(normalized(script.joined())==normalized(full)) • complete \(healthy && !session.history.isEmpty && session.history.count==feed.cards.count && session.history.allSatisfy(\.complete))"
                events="History: "+all+"\nVideo: "+page+"\nFinal ranges: "+finalRanges.joined(separator:" | ")+"\n"+events
            } catch { status="Failed "+error.localizedDescription }
        }
    }
}
