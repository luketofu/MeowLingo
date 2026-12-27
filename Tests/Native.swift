import AVFoundation
import Foundation
@main struct NativeTests {
    static func main() throws {
        setbuf(stdout,nil);var passed=0
        func check(_ v:Bool,_ name:String){
            guard v else {fatalError(name)}
            print("PASS",name);passed+=1
        }
        for seconds in [10,30,60,300,600,1800] {
            for sample in [" Yesterday I went to the shopping mall and wanted to buy something for my mother",
                           "昨天我去了购物中心想给妈妈买一件礼物但是所有东西都太贵了所以我决定回家"] {
                let words=sample.first==" " ? sample.split(separator:" ").map{" "+$0}:sample.map(String.init)
                for step in [0.12,0.32,0.78] {
                    for pauses in [false,true] {
                        for resetClock in [false,true] {
                            var stream=SubtitleStream(),spoken="",completed="",time=0.0,i=0
                            var window=[SpeechWord]()
                            while time<Double(seconds) {
                                let word=words[i%words.count]
                                spoken+=word
                                window.append(SpeechWord(text:word,start:time,end:time+step))
                                time+=step
                                let final=i%31==30
                                let updates=stream.update(Phrase(text:"",final:final,audioEnd:time,words:window))
                                precondition(updates.allSatisfy{!$0.final})
                                if final {
                                    window.removeAll()
                                    if resetClock {stream.changeClock()}
                                }
                                if pauses && i%9==8 {time+=0.65}
                                i+=1
                            }
                            completed+=stream.finish()?.text ?? ""
                            precondition(completed.filter{!$0.isWhitespace}==spoken.filter{!$0.isWhitespace})
                        }
                    }
                }
            }
            check(true,"Continuous and restarting English and Mandarin timed recognition replay, fast/normal/slow, continuous/paused, \(seconds)s")
        }
        var correction=SubtitleStream()
        func revised(_ value:String,_ final:Bool)->[Phrase] {
            correction.update(Phrase(text:value,final:final,audioEnd:1,words:[SpeechWord(text:value,start:0,end:1)]))
        }
        check(revised("shop",false).first?.text=="shop" && revised("shopping",true).first?.text=="shopping" &&
              revised("shopping",true).isEmpty,"revised hypothesis and repeated final")
        func timed(_ source:String,_ begin:Double,_ end:Double,final:Bool=false)->Phrase {
            let words=SpeechWord(text:source,start:begin,end:end).tokens
            return Phrase(text:source,final:final,audioEnd:end,words:words,rangeStart:begin)
        }
        var retimed=SubtitleStream()
        _=retimed.update(timed("Good morning.",0,1,final:true))
        _=retimed.finish()
        let replay=retimed.update(timed("Good morning.",0,1.8,final:true))
        check(replay.isEmpty,"a repeated final with a stretched timestamp produces no duplicate card")
        let extended=retimed.update(timed("Good morning. How are you?",0,2.1,final:true))
        check(extended.map(\.text)==["How are you?"],"a cumulative final after a timing change keeps all new words")
        _=retimed.finish()
        let repeated=retimed.update(timed("Good morning.",2.2,3.4,final:true))
        check(repeated.map(\.text)==["Good morning."],"the same words spoken later remain a new phrase")
        var speech=SubtitleStream()
        let firstPart=speech.update(timed("I would",0,0.45,final:true))
        let secondPart=speech.update(timed("like to",0.46,0.85,final:true))
        let sentence=speech.update(timed("see the sea.",0.86,1.8,final:true))
        check(firstPart.first?.final==false && secondPart.first?.text=="I would like to" &&
              sentence.map(\.text)==["I would like to see the sea."] && sentence.first?.final==false && speech.finish()?.text=="I would like to see the sea.",
              "short outgoing recognition finals form one contextual sentence")
        _=speech.update(timed("See you",2,2.45,final:true))
        let gap=speech.update(timed("tomorrow",3.3,3.8,final:true))
        check(gap.map(\.text)==["See you tomorrow"] && gap.map(\.final)==[false],
              "timestamp gaps and subthreshold hesitations cannot finalize microphone speech")
        var zh=SubtitleStream()
        _=zh.update(timed("我们",0,0.4,final:true))
        _=zh.update(timed("一起",0.4,0.8,final:true))
        check(zh.update(timed("去吃饭吧。",0.8,1.5,final:true)).map(\.text)==["我们一起去吃饭吧。"],
              "Mandarin ranges join without inserted spaces")
        for fragment in ["I was walking", "昨天我去公园"] {
            for step in [0.13,0.32,0.74] {
                var stream=SubtitleStream(),spoken="",result="",count=0
                for index in 0..<800 {
                    let t=Double(index)*step
                    spoken+=fragment
                    let values=stream.update(timed(fragment,t,t+step,final:true))
                    for value in values where value.final {result+=value.text;count+=1}
                }
                result+=stream.finish()?.text ?? ""
                check(result.filter{!$0.isWhitespace}==spoken.filter{!$0.isWhitespace} && count==0,
                      "outgoing continuous range replay, \(Int(800*step)) seconds, no implicit splits")
            }
        }
        var luke=SubtitleStream()
        let full="I don't know if this is working or not, but my name is Luke."
        for phrase in [timed("I don't know",0,1,final:true),timed("if this is working or not,",1,3,final:true),
                       timed("but my name is look.",3,4.5),timed("but my name is Luke.",3,4.5,final:true)] {
            precondition(luke.update(phrase).allSatisfy{!$0.final})
        }
        check(luke.current?.text==full && luke.finish()?.text==full && luke.finish()==nil,
              "Luke sentence keeps all three ASR finals, comma, conjunction and corrected name")
        var noClock=SubtitleStream()
        for part in ["I don't know","know if this is working or not,","but my name is Luke."] {
            _=noClock.update(Phrase(text:part,final:true,audioEnd:nil))
        }
        check(noClock.finish()?.text==full,"unindexed recognition ranges accumulate with lexical overlap")
        var restart=SubtitleStream()
        _=restart.update(timed("I don't know",0,1,final:true))
        restart.changeClock()
        _=restart.update(timed("if this is working",0,1))
        _=restart.update(timed("if this is working or not,",0,2,final:true))
        restart.changeClock()
        _=restart.update(timed("but my name is Luke.",0,1,final:true))
        check(restart.finish()?.text==full,"two analyzer clock resets retain one complete utterance")
        var rolling=SubtitleStream()
        _=rolling.update(timed("one two three",0,3,final:true))
        _=rolling.update(timed("two three four five",1,5,final:true))
        _=rolling.update(timed("two THREE",1,3,final:true))
        check(rolling.finish()?.text=="one two THREE four five","a retimed overlapping correction preserves later speech")
        var drift=SubtitleStream()
        _=drift.update(timed("Today I went to the supermarket and bought some fruit for my family.",48.60,52.88))
        _=drift.update(timed("Today I went to the supermarket and bought some fruit for my family.",48.78,52.08,final:true))
        _=drift.update(timed("After that we walked home together and cooked a delicious meal.",52.14,56.71))
        _=drift.update(timed("After that, we walked home together and cooked a delicious meal.",52.62,55.74,final:true))
        check(drift.finish()?.text=="Today I went to the supermarket and bought some fruit for my family. After that, we walked home together and cooked a delicious meal.",
              "Apple final bounds shifted by 480 ms replace the entire draft exactly once")
        var narrowed=SubtitleStream()
        _=narrowed.update(timed(full,4.61,9.37))
        _=narrowed.update(timed(",.., but my name is Luke.",6.11,9.37,final:true))
        check(narrowed.finish()?.text==full,"late suffix-only Apple final keeps the matching full hypothesis")
        var again=SubtitleStream()
        _=again.update(timed("Hello! Are you there?",0,2,final:true))
        _=again.finish()
        _=again.update(timed("Hello! Are you there? Yes I am.",0,4,final:true))
        check(again.finish()?.text=="Yes I am.","committed words never reappear on a later cumulative callback")
        var activity=SpeechActivity()
        func audio(_ energy: Double,_ frames:Int) {
            for _ in 0..<frames {activity.observe(rms:energy,duration:0.01)}
        }
        audio(0.1,30);audio(0,85);audio(0.07,20);audio(0,95)
        check(activity.quiet<1 && activity.quiet>0.94,"a hesitation and resumed speech reset the silence clock")
        audio(0.11,1);audio(0,25)
        check(activity.quiet>=1.2,"a brief impulse does not reset a genuine pause")
        activity.detect(speech:true,through:activity.elapsed)
        check(activity.quiet==0,"Apple voice activity can hold the turn for quiet speech")
        activity=SpeechActivity()
        audio(0.12,20); audio(0.011,280)
        check(activity.quiet>1.2,"steady low background noise does not prevent an end of speech")
        audio(0.09,5)
        check(activity.quiet==0,"speech resumes over background noise")
        checkTimeline(check)
        var shifting=SubtitleStream()
        _=shifting.update(timed("We can",0,0.7))
        _=shifting.update(timed("go late",0.7,1.4))
        let joined=shifting.update(timed("go later.",0.7,1.6,final:true))
        check(joined.map(\.text)==["We can go later."],"a revision of a later range preserves the earlier words")
        var paused=SubtitleStream()
        _=paused.update(timed("Good morning",0,1))
        check(paused.finish()?.text=="Good morning","natural silence seals a partial")
        let resumed=paused.update(timed("Good morning. Good morning!",0,2.5,final:true))
        check(resumed.map(\.text)==["Good morning!"],"replayed prefix skipped and intentional repetition preserved")
        var overlap=SubtitleStream()
        _=overlap.update(timed("One two three.",0,3,final:true))
        _=overlap.finish()
        let next=overlap.update(timed("two three four five.",1,5,final:true))
        check(next.map(\.text)==["four five."],"overlapping audio windows do not repeat committed words")
        var changing=SubtitleStream()
        _=changing.update(timed("我喜欢",0,0.7))
        _=changing.finish()
        let retokenized=changing.update(Phrase(text:"我喜欢喝茶。",final:true,audioEnd:1.5,
            words:[SpeechWord(text:"我喜",start:0,end:0.6),SpeechWord(text:"欢喝茶。",start:0.6,end:1.5)],rangeStart:0))
        check(retokenized.map(\.text)==["喝茶。"],"a Mandarin revision can cross a committed token boundary")
        var late=SubtitleStream()
        _=late.update(timed("重庆很美",0,1))
        _=late.finish()
        let dot=late.update(timed("。",1.02,1.09,final:true))
        let repeatedDot=late.update(timed("重庆很美。",0,1.2,final:true))
        check(dot.isEmpty && repeatedDot.isEmpty && late.current==nil,
              "a late Mandarin full stop after silence never opens a paragraph")
        _=late.update(timed("好。",1.4,1.7,final:true))
        check(late.finish()?.text=="好。","the next genuine one-character reply is kept")
        var punctuated=SubtitleStream()
        let short=punctuated.update(timed("Hello! Is this working? Yes, it is.",0,2,final:true))
        check(short.map(\.text)==["Hello! Is this working? Yes, it is."] && !short[0].final,"punctuation never commits a turn")
        var uninterrupted=SubtitleStream(),window=[SpeechWord](),finals=[String]()
        for i in 0..<1200 {
            window.append(SpeechWord(text:" word\(i)",start:Double(i)/4,end:Double(i+1)/4))
            if i%4==3 {
                let updates=uninterrupted.update(Phrase(text:"",final:i==1199,audioEnd:Double(i+1)/4,words:window))
                finals+=updates.filter(\.final).map(\.text)
                if i==31 {precondition(finals.isEmpty && uninterrupted.current != nil)}
            }
        }
        check(finals.isEmpty && uninterrupted.finish()?.text==(0..<1200).map{"word\($0)"}.joined(separator:" ") &&
              uninterrupted.current==nil,"one five-minute growing hypothesis retains 1,200 words without waiting for final")
        let body="{\"text\":\"你好\"}"
        let request="POST /report HTTP/1.1\r\nHost: 127.0.0.1:48734\r\nOrigin: http://127.0.0.1:48734\r\nX-Luke: token\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n"+body
        func parse(_ string:String)throws->HTTP?{try HTTP.parse(Data(string.utf8),port:48734,token:"token")}
        let good=try parse(request)
        check(good?.body==Data(body.utf8),"UTF-8 bridge")
        let partial=try parse(String(request.dropLast()))
        check(partial==nil,"wait for complete requests")
        for s in ["token","http://127.0.0.1:48734","Host: 127.0.0.1","/report"]{
            do{_=try parse(request.replacingOccurrences(of:s,with:"other"));fatalError("Accepted "+s)}catch{check(true,"reject wrong "+s)}
        }
        let chunk=try parse("GET /queue.js HTTP/1.1\r\nHost: 127.0.0.1:48734\r\n\r\n")
        check(chunk?.path=="/queue.js","static assets allowlist")
        let logo=try parse("GET /meowlingo.png HTTP/1.1\r\nHost: 127.0.0.1:48734\r\n\r\n")
        check(logo?.path=="/meowlingo.png","companion icon")
        let idle=Bridge()
        let initialToken=idle.token
        var failure:String?
        idle.onFailure={failure=$0}
        idle.open()
        idle.stop()
        idle.open()
        check(failure==nil && idle.token==initialToken && !idle.online,"idle startup and late listener callbacks cannot launch Chrome")
        if CommandLine.arguments.contains("http"){return}
        for channels in [1,2] {
            let format=AVAudioFormat(standardFormatWithSampleRate:48000,channels:AVAudioChannelCount(channels))!
            let source=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4800)!
            source.frameLength=4800
            for j in 0..<channels{for i in 0..<4800{source.floatChannelData![j][i]=Float(sin(Double(i)*0.05))*0.2}}
            var timing=CMSampleTimingInfo(duration:CMTime(value:1,timescale:48000),presentationTimeStamp:.zero,decodeTimeStamp:.invalid)
            var sample:CMSampleBuffer?
            let code=CMSampleBufferCreate(allocator:nil,dataBuffer:nil,dataReady:false,makeDataReadyCallback:nil,refcon:nil,formatDescription:format.formatDescription,sampleCount:4800,sampleTimingEntryCount:1,sampleTimingArray:&timing,sampleSizeEntryCount:0,sampleSizeArray:nil,sampleBufferOut:&sample)
            guard code==0,let sample else{fatalError("Synthetic PCM failed")}
            CMSampleBufferSetDataBufferFromAudioBufferList(sample,blockBufferAllocator:nil,blockBufferMemoryAllocator:nil,flags:0,bufferList:source.audioBufferList)
            CMSampleBufferSetDataReady(sample)
            check(SpeechLane.audioProbe(sample),"convert \(channels)-channel audio to speech input")
        }
        let chrome=try CallTarget("com.google.Chrome",roots:["/Applications/Google Chrome.app"])
        let chromium=chrome.description([33])
        check(chromium.isPrivate && !chromium.isExclusive && chromium.isMono && chromium.isMixdown && chromium.muteBehavior == .unmuted,"single-app tap is private, inclusive, mono and unmuted")
        check(chromium.isProcessRestoreEnabled && chromium.bundleIDs.contains("com.google.Chrome.helper"),"follow helper process relaunches")
        check(chrome.matches("com.google.Chrome.helper",nil,99999) && chrome.matches("", "/Applications/Google Chrome.app/Contents/Helpers/Audio",99999),"Chromium helper and nested audio service")
        check(!chrome.matches("com.google.Chrome.beta",nil,99999) && !chrome.matches("other","/Applications/Google Chrome.app.alt/Contents/Audio",99999),"reject unrelated apps and prefix collisions")
        check(!chrome.matches("com.google.Chrome",nil,getpid()),"exclude host PID")
        let meeting=try CallTarget("com.tencent.tencentmeeting",roots:[])
        check(meeting.matches("com.tencent.tencentmeeting.services.wmexternal",nil,99999) && !meeting.matches("com.tencent.xinWeChat",nil,99999),"Tencent Meeting is separate from WeChat")
        let global=try CallTarget("",roots:[])
        check(global.description([44]).isExclusive && global.matches("",nil,getpid()) && !global.matches("other",nil,99999),"explicit all-system selection excludes this process")
        check((try? CallTarget("off",roots:[]))==nil && (try? CallTarget(CaptureIdentity.hostID,roots:[]))==nil,"no implicit global capture for Off or MeowLingo")
        check(CaptureIdentity.changedSignature(true,"new","old") && !CaptureIdentity.changedSignature(true,"same","same") && !CaptureIdentity.changedSignature(false,"new","old") && !CaptureIdentity.changedSignature(true,"new",nil),"changed ad hoc hash is a warning only after a working baseline")
        check(!CaptureIdentity.inspect().validHost,"unbundled test process cannot capture caller audio")
        let mic=LevelMeter(),caller=LevelMeter()
        let mono=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false)!
        let pcm=AVAudioPCMBuffer(pcmFormat:mono,frameCapacity:320)!
        pcm.frameLength=320
        let signal=pcm.int16ChannelData![0]
        for i in 0..<320{signal[i]=0}
        check(!CallAudio.audible(pcm),"silent tap does not claim a working signal")
        mic.observe(pcm)
        check(mic.read()==0,"silence stays at zero")
        for i in 0..<320{signal[i]=1024}
        mic.observe(pcm)
        let quiet=mic.read()
        check(quiet>0 && caller.read()==0,"microphone and caller have independent levels")
        for i in 0..<320{signal[i]=16384}
        caller.observe(pcm)
        check(caller.read()>quiet && caller.read()<=1,"higher amplitude produces larger meter bars")
        check(signal[200]==16384,"audio samples unchanged after observing")
        mic.reset()
        check(mic.read()==0 && caller.read()>0,"reset only the selected meter")
        let float=AVAudioPCMBuffer(pcmFormat:AVAudioFormat(standardFormatWithSampleRate:48000,channels:1)!,frameCapacity:480)!
        float.frameLength=480
        for i in 0..<480{float.floatChannelData![0][i]=0.15}
        check(CallAudio.audible(float) && CallAudio.audible(pcm),"real signal detection for Float32 and Int16")
        mic.observe(float)
        check(mic.read()>0,"floating point levels")
        Thread.sleep(forTimeInterval:0.18)
        check(mic.read()==0 && caller.read()==0,"no decorative motion when audio expires")
        var source:CVPixelBuffer?
        CVPixelBufferCreate(nil,1280,720,kCVPixelFormatType_32BGRA,nil,&source)
        let p=source!
        CVPixelBufferLockBaseAddress(p,[])
        memset(CVPixelBufferGetBaseAddress(p),255,CVPixelBufferGetBytesPerRow(p)*720)
        CVPixelBufferUnlockBaseAddress(p,[])
        let c=Compositor(useSurface:false)
        func differences(_ sample:CMSampleBuffer)->(Int,Int) {
            let b=sample.imageBuffer!
            CVPixelBufferLockBaseAddress(b,.readOnly);defer{CVPixelBufferUnlockBaseAddress(b,.readOnly)}
            let row=CVPixelBufferGetBytesPerRow(b)
            var top=0,bottom=0
            for i in 0..<720{
                let pixels=(CVPixelBufferGetBaseAddress(b)!+i*row).assumingMemoryBound(to:UInt32.self)
                for x in 0..<1280 where pixels[x] != 0xffffffff {
                    if i<360{top+=1}else{bottom+=1}
                }
            }
            return (top,bottom)
        }
        check(differences(c.frame(p)!)==(0,0),"clean video")
        c.caption("Good morning","早上好，欢迎参加通话！",CaptionStyle())
        let changed=differences(c.frame(p)!)
        check(changed.0==0 && changed.1>100,"caption burned into lower pixels")
        c.caption("On the way","我们在路上",CaptionStyle(),animated:true)
        let transition=clockNow()
        for t in [0.0,0.04,0.08,0.14,0.25] {
            let pixels=differences(c.frame(p,at:transition+t)!)
            precondition(pixels.0==0 && pixels.1>100)
        }
        check(true,"the compositor never clears between two bottom captions")
        var topStyle=CaptionStyle()
        topStyle.position="Top"
        c.caption("Hello","你好",topStyle)
        let raised=differences(c.frame(p)!)
        check(raised.0>100 && raised.1==0,"top caption placement")
        topStyle.position="Center"
        c.caption("Hello","你好",topStyle)
        let middle=differences(c.frame(p)!)
        check(middle.0>100 && middle.1>100,"center caption placement")
        let previous=try JSONDecoder().decode(CaptionStyle.self,from:Data(##"{"family":"System","size":39,"ink":"#FFFFFF","background":"#10121B","opacity":0.78,"bilingual":true}"##.utf8))
        check(previous==CaptionStyle(),"existing caption preferences keep original placement")
        var style=CaptionStyle();style.opacity=0;style.ink="#FF8800";style.bilingual=false
        c.caption("Hello","你好",style)
        let glyphs=differences(c.frame(p)!)
        check(glyphs.1>100 && glyphs.1<changed.1,"transparent glyphs without background")
        c.caption("","",style)
        check(differences(c.frame(p)!)==(0,0),"clear caption pixels")
        print(passed,"native checks passed")
        let count=360
        var costs=[Double]()
        for i in 0..<count {
            autoreleasepool{
                let start=clockNow()
                if i%6==0 {c.caption("It is a beautiful morning. \(i)","今天早晨天气很好。\(i)",CaptionStyle(),animated:true)}
                guard let frame=c.frame(p),frame.imageBuffer != nil else{fatalError("Frame missing")}
                costs.append(1000*(clockNow()-start))
            }
        }
        let sorted=costs.sorted()
        let caption=costs.enumerated().filter{$0.offset%6==0}.map{$0.element}.sorted()
        print("720p BGRA compositor · 360 frames · 60 caption updates")
        print(String(format:"median %.3f ms, p95 %.3f ms, p99 %.3f ms, caption refresh p95 %.3f ms",sorted[180],sorted[342],sorted[356],caption[57]))
    }

    static func checkTimeline(_ check:(Bool,String)->Void) {
        func cue(_ id:Int,_ text:String,final:Bool=true)->OutgoingCue {
            OutgoingCue(id:id,original:text,translation:text,language:"en",final:final)
        }
        let languages=["en","es","pt","zh","ja","ko"]
        for language in languages {
            let short=ReadingPace.seconds("Hi",language:language,speed:0.5)
            let sentence="A moderately long sentence with some extra information."
            let times=(0...20).map{ReadingPace.seconds(sentence,language:language,speed:Double($0)/20)}
            check(times[10]>short && zip(times,times.dropFirst()).allSatisfy{$0 >= $1} &&
                  times.first!>times.last! && times.last!>=0.5 && times.first!<=9.2,
                  "continuous reading curve, length and bounds for "+language)
        }
        check(ReadingPace.seconds("我们明天去海边散步吧。",language:"zh",speed:0.5) >
              ReadingPace.seconds("我们明天去海边散步吧。",language:"en",speed:0.5),
              "Chinese characters have a distinct reading budget")
        var q=SubtitleTimeline()
        q.offer(cue(1,"I want",final:false),at:0)
        q.revise(id:1,source:"I went to the park")
        q.advance(to:1)
        check(q.visible==nil,"a corrected-away short partial never flashes")
        q.offer(cue(1,"I went to the",final:false),at:1)
        for i in 0..<25 {q.offer(cue(1,"I went to the park \(i)",final:false),at:1.01+Double(i)/100)}
        check(q.visible?.translation=="I went to the","rapid interim callbacks are coalesced")
        q.advance(to:1.4)
        check(q.visible?.translation=="I went to the park 24","only the newest interim expands the caption")
        var corrected=q
        corrected.offer(cue(1,"The park was my destination.",final:false),at:1.45)
        corrected.advance(to:1.9)
        check(corrected.visible?.translation==q.visible?.translation,"a full interim rewrite waits longer than an append")
        corrected.advance(to:2.2)
        check(corrected.visible?.translation=="The park was my destination.","the corrected interim appears before finalization")
        q.offer(cue(1,"I went to the park today."),at:1.5)
        q.offer(cue(1,"wrong replay"),at:1.55)
        q.offer(cue(2,"Good."),at:1.6)
        q.advance(to:2)
        check(q.visible?.translation=="I went to the park today." && q.waiting==1,
              "a revised final gets its full reading time despite another reply")
        q.speed=1
        q.advance(to:3.4)
        check(q.visible?.id==2,"a faster pace reschedules the active hold")
        q.idleLimit=0
        q.advance(to:100)
        check(q.visible?.id==2,"Keep visible preserves the last frame without polling")
        q.offer(cue(3,"Good."),at:101)
        check(q.visible?.id==3,"legitimate repeated speech retains independent identity")
        let long=String(repeating:"We went to the station and got on the train. ",count:20)
        let pages=cue(4,long).pages
        check(pages.count>5 && pages.map(\.translation).joined()==long &&
              pages.map(\.original).joined()==long,"long captions paginate without truncation")
        let coastal=OutgoingCue(id:5,original:"If the weather is nice tomorrow morning, we could take the early train to the beach and walk along the shore together.",
            translation:"如果明天早上天气好，我们可以乘早的火车去海滩，一起沿着岸边散步。",language:"zh")
        check(coastal.pages.count==1,"a longer English source keeps a short Mandarin translation intact")
        let breakfast=OutgoingCue(id:6,original:"我们明天早上一起去公园散步，然后去附近的咖啡店吃早餐吧。",
            translation:"Let's go for a walk in the park tomorrow morning, and then go to a nearby coffee shop for breakfast.",language:"en")
        check(breakfast.pages.count==2 && breakfast.pages[0].translation.hasSuffix("morning,") &&
              breakfast.pages[0].original.hasSuffix("散步，") && breakfast.pages.map(\.translation).joined()==breakfast.translation,
              "English and Mandarin pages split at the corresponding clause")
        var paging=SubtitleTimeline()
        paging.offer(breakfast,at:0)
        paging.offer(cue(7,"After breakfast."),at:0.01)
        let first=paging.visible
        paging.advance(to:paging.deadline!)
        let second=paging.visible
        paging.advance(to:paging.deadline!)
        check(first==breakfast.pages[0] && second==breakfast.pages[1] && paging.visible?.id==7,
              "every page of a long translation precedes the next phrase")
        var live=SubtitleTimeline()
        var large=cue(8,long,final:false)
        large.style.size=70
        live.offer(large,at:0)
        var received="", nowLive=0.0
        for _ in 0..<3 {
            precondition(live.visible!.translation.count<75)
            received+=live.visible!.translation
            nowLive=live.deadline!
            live.advance(to:nowLive)
        }
        large.final=true
        live.offer(large,at:nowLive+0.01)
        while let page=live.visible {
            received+=page.translation
            nowLive=live.deadline!
            live.advance(to:nowLive)
        }
        check(received==long,"large-font live pages progress into final pages without skips or replay")
        var congested=SubtitleTimeline(),seen=[String](),now=0.0
        func record() {
            if let current=congested.visible {seen+=current.translation.split(separator:" ").map(String.init)}
        }
        for i in 1...1200 {
            let previous=congested.visible
            congested.offer(cue(i,"line\(i)"),at:now)
            if previous != congested.visible {record()}
            congested.offer(cue(i,"duplicate"),at:now+0.001)
            now+=0.25
        }
        let pending=congested.waiting
        while let next=congested.deadline {
            precondition(next>=now-0.25)
            congested.advance(to:next)
            now=next
            record()
        }
        check(pending>0 && pending<=12 && now<=306 &&
              seen==(1...1200).map{"line\($0)"} && congested.waiting==0,
              "five-minute congested timeline preserves all 1200 finals exactly once in order")
        var steady=SubtitleTimeline()
        for id in 1...120 {
            steady.offer(cue(id,"Let’s meet tomorrow morning by the station."),at:Double(id)*2.5)
            precondition(steady.visible?.id==id)
        }
        check(steady.waiting==0,"a steady 2.5-second cadence avoids cumulative English subtitle delay")
    }
}
