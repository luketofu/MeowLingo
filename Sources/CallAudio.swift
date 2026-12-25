import AppKit
import CoreAudio
import CoreGraphics
import Security
import AVFoundation

// The screen preflight is explicitly diagnostic. A process tap has a separate
// system-audio prompt, and can legitimately work with screen access turned off.
struct CaptureIdentity {
    let bundle:String, digest:String, adHoc:Bool, validHost:Bool
    let screen:Bool, changed:Bool
    static let hostID="com.luke.LiveTranslator"
    static let lastWorking="lastWorkingAudioCDHash"
    var label:String { (adHoc ? "Ad hoc" : "Signed") + " · " + digest.prefix(10) }
    static func changedSignature(_ adHoc:Bool,_ current:String,_ previous:String?) -> Bool {
        guard adHoc,!current.isEmpty,let previous,!previous.isEmpty else{return false}
        return current != previous
    }
    static func inspect()->Self {
        let app=Bundle.main
        let id=app.bundleIdentifier ?? ""
        var code:SecCode?, file:SecStaticCode?, details:CFDictionary?
        if SecCodeCopySelf([], &code)==errSecSuccess,let code,
           SecCodeCopyStaticCode(code,[],&file)==errSecSuccess,let file {
            SecCodeCopySigningInformation(file,SecCSFlags(rawValue:kSecCSSigningInformation),&details)
        }
        let info=details as NSDictionary?
        let digest=(info?[kSecCodeInfoUnique] as? Data)?.map{String(format:"%02x",$0)}.joined() ?? ""
        let adhoc=((info?[kSecCodeInfoFlags] as? NSNumber)?.intValue ?? 0) & 0x2 != 0
        let current=NSRunningApplication.current
        let valid=id==hostID && app.bundleURL.pathExtension=="app" &&
            current.processIdentifier==getpid() && current.bundleIdentifier==id &&
            current.executableURL?.resolvingSymlinksInPath()==app.executableURL?.resolvingSymlinksInPath() &&
            info?[kSecCodeInfoIdentifier] as? String == id
        let previous=UserDefaults.standard.string(forKey:lastWorking)
        return Self(bundle:id,digest:digest,adHoc:adhoc,validHost:valid,
                    screen:valid && CGPreflightScreenCaptureAccess(),
                    changed:changedSignature(adhoc,digest,previous))
    }
    var hint:String {
        if !validHost {return "Open the signed MeowLingo.app directly from Finder."}
        if changed {return "This build’s signature changed since audio last worked. An older permission may still be listed. Allow this copy and reopen it."}
        return adHoc ? "If access looks enabled but audio fails, quit older copies, remove the old MeowLingo entry and allow this build again." :
            "Allow MeowLingo to record system audio, then reopen it."
    }
}

struct CallTarget {
    static let known=[
        "com.google.Chrome":"Google Chrome / Meet", "com.hnc.Discord":"Discord",
        "com.tencent.xinWeChat":"WeChat", "net.whatsapp.WhatsApp":"WhatsApp",
        "us.zoom.xos":"Zoom", "com.microsoft.teams2":"Microsoft Teams",
        "com.tencent.tencentmeeting":"Tencent Meeting / VooV"]
    static let helpers:[String:[String]]=[
        "com.google.Chrome":["com.google.Chrome.helper","com.google.Chrome.helper.renderer"],
        "com.hnc.Discord":["com.hnc.Discord.helper","com.hnc.Discord.helper.renderer"],
        "com.tencent.xinWeChat":["com.tencent.xinWeChat.WeChatHelper","com.tencent.xinWeChat.xplayer","com.tencent.flue.WeChatAppEx"],
        "us.zoom.xos":["us.zoom.CptHost","us.zoom.xos.CptHost"],
        "com.tencent.tencentmeeting":["com.tencent.tencentmeeting.services.wmexternal"]
    ]
    let id:String, roots:[String]
    var all:Bool {id.isEmpty}
    var identifiers:[String] {
        if all {return [CaptureIdentity.hostID]}
        return [id]+(Self.helpers[id] ?? [])
    }
    init(_ id:String,roots:[String]) throws {
        guard id != "off",id != CaptureIdentity.hostID else {throw AppError("Select a calling app first.")}
        self.id=id;self.roots=roots
    }
    @MainActor static func selected(_ id:String) throws->Self {
        let running=id.isEmpty ? [NSRunningApplication.current] : NSRunningApplication.runningApplications(withBundleIdentifier:id)
        let urls=running.compactMap{$0.bundleURL?.resolvingSymlinksInPath().path}
        guard id.isEmpty || !running.isEmpty else {
            throw AppError("Open \(known[id] ?? "the selected app") and retry incoming audio.")
        }
        return try Self(id,roots:urls)
    }
    func matches(_ bundle:String, _ path:String?, _ pid:pid_t)->Bool {
        if pid==getpid() || bundle==CaptureIdentity.hostID {return all}
        if all {return false}
        if identifiers.contains(bundle) {return true}
        guard let path else{return false}
        return roots.contains{path.hasPrefix($0+"/Contents/")}
    }
    func processes() throws->[AudioObjectID] {
        let system=AudioObjectID(kAudioObjectSystemObject)
        var a=address(kAudioHardwarePropertyProcessObjectList), bytes:UInt32=0
        try checkHAL(AudioObjectGetPropertyDataSize(system,&a,0,nil,&bytes),"List audio processes")
        guard bytes>0 else{return []}
        var objects=[AudioObjectID](repeating:0,count:Int(bytes)/MemoryLayout<AudioObjectID>.size)
        let status=objects.withUnsafeMutableBytes{AudioObjectGetPropertyData(system,&a,0,nil,&bytes,$0.baseAddress!)}
        try checkHAL(status,"Read audio processes")
        var result=[AudioObjectID]()
        for obj in objects.prefix(Int(bytes)/MemoryLayout<AudioObjectID>.size) {
            var pid:pid_t=0
            var key=address(kAudioProcessPropertyPID)
            var size=UInt32(MemoryLayout<pid_t>.size)
            guard AudioObjectGetPropertyData(obj,&key,0,nil,&size,&pid)==noErr,pid>0 else{continue}
            key=address(kAudioProcessPropertyBundleID)
            var value:Unmanaged<CFString>?
            size=UInt32(MemoryLayout<CFString>.size)
            let ok=AudioObjectGetPropertyData(obj,&key,0,nil,&size,&value)==noErr
            let bid=ok ? (value?.takeRetainedValue() as String? ?? ""):""
            if matches(bid,all ? nil:MLProcessPath(pid),pid){result.append(obj)}
        }
        return result.sorted()
    }
    func description(_ processes:[AudioObjectID])->CATapDescription {
        let d=all ? CATapDescription(monoGlobalTapButExcludeProcesses:processes) :
                    CATapDescription(monoMixdownOfProcesses:processes)
        d.name="MeowLingo Caller"
        d.isPrivate=true; d.muteBehavior = .unmuted
        d.isProcessRestoreEnabled=true
        d.bundleIDs=identifiers
        return d
    }
}

private func address(_ selector:AudioObjectPropertySelector,
                     _ scope:AudioObjectPropertyScope=kAudioObjectPropertyScopeGlobal)->AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector:selector,mScope:scope,mElement:kAudioObjectPropertyElementMain)
}
private func checkHAL(_ code:OSStatus,_ stage:String) throws {
    guard code != noErr else{return}
    let denied=code==kAudioDevicePermissionsError || code == -54 || code == -1743 || code==1852797029
    let detail=denied ? "Check MeowLingo’s system audio permission in Privacy & Security." :
        "Check the selected app, audio output and system audio permission."
    throw AppError("\(stage) failed (\(code)). \(detail)")
}

// All resource mutations and PCM delivery are serialized on the speech lane's
// audio queue. The main thread never waits for the HAL or its permission prompt.
final class CallAudio: @unchecked Sendable {
    private let queue:DispatchQueue
    private var tap:AudioObjectID=0,device:AudioObjectID=0
    private var reader:MLCallInput?
    private var monitor:DispatchSourceTimer?
    private var lastFrame=0.0, lastSignal=0.0,started=0.0
    private var reported="",failed=false
    private var objects=[AudioObjectID]()
    private var format=AudioStreamBasicDescription()
    private let receive:(AVAudioPCMBuffer)->Void
    private let state:(String)->Void, failure:(String)->Void
    init(queue:DispatchQueue,receive:@escaping(AVAudioPCMBuffer)->Void,
         state:@escaping(String)->Void,failure:@escaping(String)->Void) {
        self.queue=queue;self.receive=receive;self.state=state;self.failure=failure
    }
    func start(_ target:CallTarget,identity:CaptureIdentity) async throws {
        guard identity.validHost else{throw AppError(identity.hint)}
        try await withCheckedThrowingContinuation { (completion:CheckedContinuation<Void,Error>) in
            queue.async { [self] in
                do {
                    try open(target)
                    completion.resume()
                } catch {
                    close()
                    completion.resume(throwing:error)
                }
            }
        }
    }
    private func open(_ target:CallTarget) throws {
        objects=try target.processes()
        let d=target.description(objects)
        try checkHAL(AudioHardwareCreateProcessTap(d,&tap),"Create audio tap")
        var key=address(kAudioTapPropertyUID), uid:Unmanaged<CFString>?
        var size=UInt32(MemoryLayout<CFString>.size)
        try checkHAL(AudioObjectGetPropertyData(tap,&key,0,nil,&size,&uid),"Read tap identifier")
        guard let uid else{throw AppError("The audio tap has no identifier.")}
        let sub:[String:Any]=[kAudioSubTapUIDKey:uid.takeRetainedValue() as String,
                              kAudioSubTapDriftCompensationKey:true]
        let config:[String:Any]=[
            kAudioAggregateDeviceNameKey:"MeowLingo Call Audio",
            kAudioAggregateDeviceUIDKey:UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey:true,
            kAudioAggregateDeviceIsStackedKey:false,
            kAudioAggregateDeviceTapAutoStartKey:true,
            kAudioAggregateDeviceTapListKey:[sub]]
        try checkHAL(AudioHardwareCreateAggregateDevice(config as CFDictionary,&device),"Connect audio tap")
        format=try streamFormat()
        guard format.mFormatID==kAudioFormatLinearPCM,format.mSampleRate>0,format.mChannelsPerFrame==1,
              format.mBytesPerFrame>0,let pcm=AVAudioFormat(streamDescription:&format) else {
            throw AppError("Unexpected audio tap format. Select another audio output and retry.")
        }
        let input=MLCallInput(device:device,format:pcm,queue:queue){[weak self] buffer in
            self?.consume(buffer)
        }
        reader=input
        try checkHAL(input.start(),"Start system audio")
        started=clockNow();lastFrame=started
        report("Waiting for audio")
        let timer=DispatchSource.makeTimerSource(queue:queue)
        timer.schedule(deadline:.now()+1,repeating:1,leeway:.milliseconds(150))
        timer.setEventHandler{[weak self] in self?.check(target)}
        monitor=timer;timer.resume()
    }
    private func streamFormat() throws -> AudioStreamBasicDescription {
        var key=address(kAudioDevicePropertyStreamFormat,kAudioDevicePropertyScopeInput)
        var asbd=AudioStreamBasicDescription()
        var size=UInt32(MemoryLayout.size(ofValue:asbd))
        try checkHAL(AudioObjectGetPropertyData(device,&key,0,nil,&size,&asbd),"Read caller format")
        return asbd
    }
    private func check(_ target:CallTarget) {
        guard !failed,device != 0 else{return}
        do {
            let current=try streamFormat()
            guard current.mSampleRate==format.mSampleRate,current.mFormatFlags==format.mFormatFlags,
                  current.mBytesPerFrame==format.mBytesPerFrame,current.mChannelsPerFrame==1 else {
                return interrupt("Audio output format changed.")
            }
            // A call may move into a new helper after the user joins. Bundle IDs cover
            // new instances, object IDs cover embedded helpers with different IDs.
            if !target.all {
                let next=try target.processes()
                if next != objects {
                    var property=address(kAudioTapPropertyDescription)
                    let replacement=target.description(next)
                    var old:Unmanaged<CATapDescription>?
                    var size=UInt32(MemoryLayout<CATapDescription>.size)
                    try checkHAL(AudioObjectGetPropertyData(tap,&property,0,nil,&size,&old),"Read call route")
                    guard let old else{throw AppError("Call route disappeared.")}
                    replacement.uuid=old.takeRetainedValue().uuid
                    var value=Unmanaged.passUnretained(replacement)
                    try withExtendedLifetime(replacement){
                        try checkHAL(AudioObjectSetPropertyData(tap,&property,0,nil,size,&value),"Update call route")
                    }
                    objects=next
                }
            }
            if clockNow()-lastFrame>8 {
                interrupt("No audio buffers arrived. Check system audio permission and your output device.")
            } else if clockNow()-max(lastSignal,started)>8 {report("No signal")}
        } catch {interrupt(error.localizedDescription)}
    }
    private func interrupt(_ message:String) {
        guard !failed else{return}
        failed=true;failure(message)
    }
    private func report(_ text:String) {
        guard reported != text else{return}
        reported=text;state(text)
    }
    static func audible(_ pcm:AVAudioPCMBuffer)->Bool {
        let n=Int(pcm.frameLength)
        if let a=pcm.floatChannelData?[0] {
            for i in 0..<n where abs(a[i])>0.00003 {return true}
        } else if let a=pcm.int16ChannelData?[0] {
            for i in 0..<n where a[i] != 0 {return true}
        } else if let a=pcm.int32ChannelData?[0] {
            for i in 0..<n where a[i] != 0 {return true}
        }
        return false
    }
    private func consume(_ pcm:AVAudioPCMBuffer?) {
        guard !failed else{return}
        guard let pcm else{return interrupt("Caller audio buffer overflow or format change.")}
        lastFrame=clockNow()
        if Self.audible(pcm) {lastSignal=lastFrame;report("Listening")}
        receive(pcm)
    }
    func stop(){queue.async{[self] in close()}}
    private func close(){
        monitor?.cancel(); monitor=nil
        reader?.stop();reader=nil
        if device != 0 {_=AudioHardwareDestroyAggregateDevice(device);device=0}
        if tap != 0 {_=AudioHardwareDestroyProcessTap(tap);tap=0}
    }
}
