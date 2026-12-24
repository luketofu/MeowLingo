import AVFoundation
import Foundation
@main struct NativeTests {
    static func main() throws {
        setbuf(stdout,nil);var passed=0
        func check(_ v:Bool,_ name:String){
            guard v else {fatalError(name)}
            print("PASS",name);passed+=1
        }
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
        let mic=LevelMeter(),caller=LevelMeter()
        let mono=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false)!
        let pcm=AVAudioPCMBuffer(pcmFormat:mono,frameCapacity:320)!
        pcm.frameLength=320
        let signal=pcm.int16ChannelData![0]
        for i in 0..<320{signal[i]=0}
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
