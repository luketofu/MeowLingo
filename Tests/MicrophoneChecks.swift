import AVFoundation
import CoreAudio

private final class ProbeReader:MicrophoneSource {
    let stage="Probe start"
    var sampleRate=48000.0
    var channels:UInt32=1
    let receive:MicrophoneWorker.Delivery
    let result:OSStatus
    var stopped=false
    init(_ result:OSStatus,_ receive:@escaping MicrophoneWorker.Delivery) {
        self.result=result;self.receive=receive
    }
    func start()->OSStatus {result}
    func stop(){precondition(!stopped,"double dispose");stopped=true}
}

enum MicChecks {
    static func run(_ check:(Bool,String)->Void) {
        func route(_ id:UInt32=1,_ rate:Double=48000,_ channels:UInt32=1,
                   hog:pid_t? = -1,mix:Bool=true,alive:Bool=true)->MicrophoneRoute {
            MicrophoneRoute(id:id,uid:"\(id)",name:"Input",alive:alive,rate:rate,
                            channels:channels,hog:hog,nonMixable:!mix)
        }
        var now=0.0,readers=[ProbeReader](),events=[MicrophoneStatus](),samples=0
        var permission=AVAuthorizationStatus.authorized,device:MicrophoneRoute?=route()
        var error:OSStatus=0
        let worker=MicrophoneWorker(automatic:false,resolve:{uid in
            uid.isEmpty || device?.uid==uid ? device:nil
        },authorization:{permission},now:{now},factory:{id,_,receive in
            precondition(readers.allSatisfy(\.stopped),"old input not released first")
            precondition(id==device?.id)
            let reader=ProbeReader(error,receive)
            reader.sampleRate=device!.rate;reader.channels=device!.channels
            readers.append(reader);return reader
        })
        let format=AVAudioFormat(standardFormatWithSampleRate:48000,channels:1)!
        let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:480)!
        pcm.frameLength=480
        memset(pcm.floatChannelData![0],0,480*4)
        worker.queue.sync {
            func demand(){worker.begin("",consume:{samples+=Int($0.frameLength);return true},report:{events.append($0)})}
            permission = .denied;demand()
            check(readers.isEmpty && events.last?.problem != nil,"denied permission prevents microphone open")
            permission = .authorized;device=route(hog:125)
            worker.check()
            check(readers.isEmpty && events.last?.problem?.contains("125")==true,"another process owns the device, no attempts to take it")
            device=route(mix:false);worker.check()
            check(readers.isEmpty,"decline non-mixable input without changing hardware")
            device=route(hog:nil);worker.check()
            check(readers.count==1 && events.last?.device?.ownership=="Not reported by device","unknown exclusivity stays unknown")
            device=route();worker.check()
            check(readers.count==1,"gaining ownership metadata does not interrupt capture")
            let first=readers.last!,prior=readers.count
            first.receive(pcm,noErr)
            demand();first.receive(pcm,noErr)
            for i in 1...180000 {
                now=Double(i)/100
                first.receive(pcm,noErr)
                if i%100==0 {worker.check()}
            }
            check(readers.count==prior && samples==180002*480 && events.last?.state=="Listening",
                  "30 simulated minutes of 10 ms buffers, silent input stays open, single reader")
            device=route(2,44100,2);worker.check()
            let delivered=samples
            first.receive(pcm,noErr)
            check(first.stopped && samples==delivered && readers.count==prior+1,"default route changes once, stale callbacks ignored")
            worker.select("2")
            let usb=readers.last!
            device=route(1);worker.check()
            check(usb.stopped && events.last?.state=="Disconnected","unplug never falls back to unintended input")
            device=route(2,44100,2);worker.check()
            check(!readers.last!.stopped,"reconnect selected USB route")
            let beforeRate=readers.count
            device=route(2,16000,1);worker.check();worker.check()
            check(readers.count==beforeRate+1,"Bluetooth-style rate and channel transition only reopens once")
            let last=readers.last!
            last.sampleRate=24000
            device=route(2,24000,1);worker.check()
            check(!last.stopped,"settled Bluetooth profile matching client format stays open")
            now+=3.1;worker.check()
            let stalled=readers.count
            worker.check()
            check(last.stopped && events.last?.state=="Reconnecting" && readers.count==stalled,"missing buffers trigger delayed recovery")
            now+=1.1;worker.check();readers.last?.receive(pcm,noErr)
            check(events.last?.state=="Listening" && events.last?.problem==nil,"recovered input clears stale warnings")
            readers.last?.receive(nil,-112)
            check(readers.last!.stopped && events.last?.problem?.contains("-112")==true,"render failure reported and stopped")
            error = -54;worker.select("2",force:true)
            check(readers.last!.stopped && events.last?.problem?.contains("-54")==true,"failed open cleans up reader and exposes OSStatus")
            error=0;worker.select("2",force:true)
            permission = .denied;worker.check()
            check(readers.last!.stopped && events.last?.permission == .denied,"permission revoked releases active input")
            permission = .authorized;worker.check()
            let restored=readers.last!
            device=route(2,24000,1,hog:321)
            worker.check()
            check(restored.stopped && events.last?.device?.hog==321,"relinquish input when another client takes exclusive ownership")
            device=route(2,24000,1);worker.check()
            check(!readers.last!.stopped,"automatically reopen after exclusive ownership ends")
            worker.begin("2",consume:{_ in false},report:{events.append($0)})
            readers.last!.receive(pcm,noErr)
            check(readers.last!.stopped && events.last?.problem?.contains("fell behind")==true,"consumer overload is visible and releases the reader")
            let beforeRetry=readers.count
            error = -50
            for delay in [1,2,4,8,16,30,30] {
                now+=Double(delay)-0.125
                let before=readers.count
                worker.check()
                precondition(readers.count==before)
                now+=0.125
                worker.check()
                precondition(readers.count==before+1)
            }
            check(readers.count==beforeRetry+7,"rapid failures use bounded backoff with no retries between deadlines")
            error=0
            worker.end();worker.end()
            let count=readers.count
            now+=100;worker.check()
            check(readers.count==count && readers.allSatisfy(\.stopped),"idempotent stop, no post-stop retries")
            for _ in 0..<100 {demand();worker.end()}
            check(readers.count==count+100 && readers.allSatisfy(\.stopped),"100 start/stop cycles serialize input lifetime")
        }
    }
}
