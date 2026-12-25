import AVFoundation
import Foundation
@main struct NativeTests {
    static func main() throws {
        setbuf(stdout,nil);var passed=0
        func check(_ v:Bool,_ name:String){
            guard v else {fatalError(name)}
            print("PASS",name);passed+=1
        }
        for seconds in [30,60,300,600,1800] {
            for sample in [" Yesterday I went to the shopping mall and wanted to buy something for my mother",
                           "昨天我去了购物中心想给妈妈买一件礼物但是所有东西都太贵了所以我决定回家"] {
                let words=sample.first==" " ? sample.split(separator:" ").map{" "+$0}:sample.map(String.init)
                for step in [0.12,0.32,0.78] {
                    for pauses in [false,true] {
                        var stream=SubtitleStream(),spoken="",completed="",time=0.0,i=0
                        var window=[SpeechWord]()
                        while time<Double(seconds) {
                            let word=words[i%words.count]
                            spoken+=word
                            window.append(SpeechWord(text:word,start:time,end:time+step))
                            time+=step
                            let final=i%31==30
                            let updates=stream.update(Phrase(text:"",final:final,audioEnd:time,words:window))
                            for result in updates where result.final {
                                completed+=result.text
                                precondition(result.text.count<240)
                            }
                            if final {window.removeAll()}
                            if pauses && i%9==8 {time+=0.65}
                            i+=1
                        }
                        completed+=stream.finish()?.text ?? ""
                        precondition(completed.filter{!$0.isWhitespace}==spoken.filter{!$0.isWhitespace})
                    }
                }
            }
            check(true,"English and Mandarin timed recognition replay, fast/normal/slow, continuous/paused, \(seconds)s")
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
        let replay=retimed.update(timed("Good morning.",0,1.8,final:true))
        check(replay.isEmpty,"a repeated final with a stretched timestamp produces no duplicate card")
        let extended=retimed.update(timed("Good morning. How are you?",0,2.1,final:true))
        check(extended.map(\.text)==["How are you?"],"a cumulative final after a timing change keeps all new words")
        let repeated=retimed.update(timed("Good morning.",2.2,3.4,final:true))
        check(repeated.map(\.text)==["Good morning."],"the same words spoken later remain a new phrase")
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
        let next=overlap.update(timed("two three four five.",1,5,final:true))
        check(next.map(\.text)==["four five."],"overlapping audio windows do not repeat committed words")
        var changing=SubtitleStream()
        _=changing.update(timed("我喜欢",0,0.7))
        _=changing.finish()
        let retokenized=changing.update(Phrase(text:"我喜欢喝茶。",final:true,audioEnd:1.5,
            words:[SpeechWord(text:"我喜",start:0,end:0.6),SpeechWord(text:"欢喝茶。",start:0.6,end:1.5)],rangeStart:0))
        check(retokenized.map(\.text)==["喝茶。"],"a Mandarin revision can cross a committed token boundary")
        var punctuated=SubtitleStream()
        let short=punctuated.update(timed("Hello! Is this working? Yes, it is.",0,2,final:true))
        check(short.map(\.text)==["Hello!","Is this working?","Yes, it is."],"short sentences in one recognition result")
        var uninterrupted=SubtitleStream(),window=[SpeechWord](),finals=[String]()
        for i in 0..<1200 {
            window.append(SpeechWord(text:" word\(i)",start:Double(i)/4,end:Double(i+1)/4))
            if i%4==3 {
                let updates=uninterrupted.update(Phrase(text:"",final:i==1199,audioEnd:Double(i+1)/4,words:window))
                finals+=updates.filter(\.final).map(\.text)
                if i==31 {precondition(!finals.isEmpty && uninterrupted.current != nil)}
            }
        }
        check(finals.joined(separator:" ")==(0..<1200).map{"word\($0)"}.joined(separator:" ") &&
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
                if i%6==0 {c.caption("It is a beautiful morning. \(i)","今天早晨天气很好。\(i)",CaptionStyle())}
                guard let frame=c.frame(p),frame.imageBuffer != nil else{fatalError("Frame missing")}
                costs.append(1000*(clockNow()-start))
            }
        }
        let sorted=costs.sorted()
        let caption=costs.enumerated().filter{$0.offset%6==0}.map{$0.element}.sorted()
        print("720p BGRA compositor · 360 frames · 60 caption updates")
        print(String(format:"median %.3f ms, p95 %.3f ms, p99 %.3f ms, caption refresh p95 %.3f ms",sorted[180],sorted[342],sorted[356],caption[57]))
    }
}
