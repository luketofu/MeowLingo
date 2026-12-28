@preconcurrency import AVFoundation
import CoreAudio
import Combine

struct MicrophoneRoute: Equatable {
    let id:AudioDeviceID
    let uid:String
    let name:String
    let alive:Bool
    let rate:Double
    let channels:UInt32
    let hog:pid_t?
    let nonMixable:Bool

    var ownership:String {
        if let hog,hog != -1 { return hog == getpid() ? "Exclusive to this app":"Exclusive to PID \(hog)" }
        if nonMixable {return "Non-mixable format"}
        return hog == -1 ? "No exclusive owner":"Not reported by device"
    }
    var obstacle:String? {
        if !alive {return "Microphone disconnected. Reconnect it or choose another input."}
        if let hog,hog != -1 {
            return "\(ownership). Choose another input or release exclusive access in the device’s audio software."
        }
        if nonMixable {return "This input reports a non-mixable format. Choose a shared input in Audio settings."}
        if !rate.isFinite || rate<=0 || channels==0 {return "Waiting for a usable input format. Check the device connection."}
        return nil
    }
}

// Read-only HAL queries. Device IDs are ephemeral. Resolve the stored UID
// afresh after hotplug, and only follow the system default for an empty UID.
enum MicrophoneHAL {
    static let system=AudioObjectID(kAudioObjectSystemObject)
    static func address(_ selector:UInt32,_ scope:UInt32=kAudioObjectPropertyScopeGlobal)->AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector:selector,mScope:scope,mElement:kAudioObjectPropertyElementMain)
    }
    private static func read<T>(_ id:AudioObjectID,_ key:UInt32,_ initial:T,
                                scope:UInt32=kAudioObjectPropertyScopeGlobal)->T? {
        var a=address(key,scope),value=initial
        var size=UInt32(MemoryLayout<T>.size)
        guard id != kAudioObjectUnknown,AudioObjectHasProperty(id,&a) else{return nil}
        let status=withUnsafeMutableBytes(of:&value){AudioObjectGetPropertyData(id,&a,0,nil,&size,$0.baseAddress!)}
        return status==noErr && size==MemoryLayout<T>.size ? value:nil
    }
    private static func text(_ id:AudioObjectID,_ key:UInt32)->String? {
        let value:Unmanaged<CFString>?=read(id,key,Optional<Unmanaged<CFString>>.none) ?? nil
        return value?.takeRetainedValue() as String?
    }
    private static func channels(_ id:AudioDeviceID)->UInt32 {
        var a=address(kAudioDevicePropertyStreamConfiguration,kAudioDevicePropertyScopeInput)
        var size:UInt32=0
        guard AudioObjectGetPropertyDataSize(id,&a,0,nil,&size)==noErr,
              size>=MemoryLayout<AudioBufferList>.size else{return 0}
        let memory=UnsafeMutableRawPointer.allocate(byteCount:Int(size),alignment:MemoryLayout<AudioBufferList>.alignment)
        defer {memory.deallocate()}
        guard AudioObjectGetPropertyData(id,&a,0,nil,&size,memory)==noErr else{return 0}
        let buffers=UnsafeMutableAudioBufferListPointer(memory.assumingMemoryBound(to:AudioBufferList.self))
        return buffers.reduce(UInt32(0)){$0+$1.mNumberChannels}
    }
    static func inputs()->[(uid:String,name:String)] {
        var a=address(kAudioHardwarePropertyDevices),size:UInt32=0
        guard AudioObjectGetPropertyDataSize(system,&a,0,nil,&size)==noErr,size>=4 else{return []}
        var devices=[AudioObjectID](repeating:0,count:Int(size)/4)
        let status=devices.withUnsafeMutableBytes{AudioObjectGetPropertyData(system,&a,0,nil,&size,$0.baseAddress!)}
        guard status==noErr else{return []}
        return devices.prefix(Int(size)/4).compactMap { id in
            guard channels(id)>0,read(id,kAudioDevicePropertyIsHidden,UInt32(0)) != 1,
                  let uid=text(id,kAudioDevicePropertyDeviceUID) else{return nil}
            return (uid,text(id,kAudioObjectPropertyName) ?? "Microphone")
        }
    }
    static func resolve(_ uid:String)->MicrophoneRoute? {
        var id=AudioObjectID(kAudioObjectUnknown)
        if uid.isEmpty {
            id=read(system,kAudioHardwarePropertyDefaultInputDevice,id) ?? 0
        } else {
            var a=address(kAudioHardwarePropertyTranslateUIDToDevice),size=UInt32(MemoryLayout.size(ofValue:id))
            let value=uid as CFString
            let status=withUnsafePointer(to:value) {pointer in
                AudioObjectGetPropertyData(system,&a,UInt32(MemoryLayout<CFString>.size),pointer,&size,&id)
            }
            guard status==noErr else{return nil}
        }
        guard id != kAudioObjectUnknown, let actual=text(id,kAudioDevicePropertyDeviceUID),
              uid.isEmpty || actual==uid else{return nil}
        let format=read(id,kAudioDevicePropertyStreamFormat,AudioStreamBasicDescription(),scope:kAudioDevicePropertyScopeInput)
        return MicrophoneRoute(id:id,uid:actual,name:text(id,kAudioObjectPropertyName) ?? "Microphone",
            alive:read(id,kAudioDevicePropertyDeviceIsAlive,UInt32(0))==1,
            rate:read(id,kAudioDevicePropertyNominalSampleRate,0.0) ?? format?.mSampleRate ?? 0,
            channels:channels(id),hog:read(id,kAudioDevicePropertyHogMode,pid_t(-1)),
            nonMixable:((format?.mFormatFlags ?? 0) & kAudioFormatFlagIsNonMixable) != 0)
    }
}

struct MicrophoneStatus: Equatable {
    var device:MicrophoneRoute?
    var permission:AVAuthorizationStatus = .notDetermined
    var state="Off"
    var problem:String?
    var permissionName:String {
        switch permission {
        case .authorized:return "Allowed"
        case .restricted:return "Restricted"
        case .notDetermined:return "Not requested"
        default:return "Denied"
        }
    }
}

protocol MicrophoneSource:AnyObject {
    var stage:String {get}
    var sampleRate:Double {get}
    var channels:UInt32 {get}
    func start()->OSStatus
    func stop()
}
extension MLMicrophoneInput:MicrophoneSource {}

// The single owner of the hardware reader. Device changes, starts, callbacks,
// retries and stops all run on this queue, never on a real-time or UI thread.
final class MicrophoneWorker: @unchecked Sendable {
    typealias Sink=(AVAudioPCMBuffer)->Bool
    typealias Delivery=(AVAudioPCMBuffer?,OSStatus)->Void
    typealias Factory=(AudioDeviceID,DispatchQueue,@escaping Delivery)->MicrophoneSource
    let queue=DispatchQueue(label:"MeowLingo.microphone",qos:.userInitiated)
    private let factory:Factory
    private let resolve:(String)->MicrophoneRoute?
    private let authorization:()->AVAuthorizationStatus
    private let now:()->Double
    private var selection=""
    private var reader:MicrophoneSource?
    private var route:MicrophoneRoute?
    private var sink:Sink?
    private var changed:((MicrophoneStatus)->Void)?
    private var lastStatus:MicrophoneStatus?
    private var monitor:DispatchSourceTimer?
    private var observers=[(AudioObjectID,AudioObjectPropertyAddress,AudioObjectPropertyListenerBlock)]()
    private var observedID:AudioObjectID?
    private var retryAt=0.0,lastFrame=0.0,started=0.0
    private var attempts=0,epoch=0
    private var received=false
    private var failure:String?
    private let automatic:Bool

    init(automatic:Bool=true,resolve:@escaping (String)->MicrophoneRoute?=MicrophoneHAL.resolve,
         authorization:@escaping ()->AVAuthorizationStatus={AVCaptureDevice.authorizationStatus(for:.audio)},
         now:@escaping ()->Double=clockNow,
         factory:@escaping Factory={MLMicrophoneInput(device:$0,queue:$1,receive:$2)}) {
        self.automatic=automatic;self.resolve=resolve;self.authorization=authorization
        self.now=now;self.factory=factory
    }

    func begin(_ uid:String,consume:@escaping Sink,report:@escaping (MicrophoneStatus)->Void) {
        dispatchPrecondition(condition:.onQueue(queue))
        sink=consume;changed=report;lastStatus=nil
        if automatic && monitor==nil {
            let timer=DispatchSource.makeTimerSource(queue:queue)
            timer.schedule(deadline:.now()+1,repeating:1,leeway:.milliseconds(150))
            timer.setEventHandler{[weak self] in self?.check()}
            monitor=timer;timer.resume()
        }
        select(uid)
    }
    func select(_ uid:String,force:Bool=false) {
        dispatchPrecondition(condition:.onQueue(queue))
        if uid != selection || force {close();resetRetry();selection=uid}
        check()
    }
    private func resetRetry() {attempts=0;retryAt=0;failure=nil}
    func end() {
        dispatchPrecondition(condition:.onQueue(queue))
        monitor?.cancel();monitor=nil;removeObservers()
        close();resetRetry();route=nil;sink=nil;changed=nil;lastStatus=nil
    }
    private func close() {
        epoch+=1;received=false
        reader?.stop();reader=nil
    }
    private func publish(_ state:String,_ problem:String?=nil) {
        let status=MicrophoneStatus(device:route,permission:authorization(),state:state,problem:problem)
        if status != lastStatus {lastStatus=status;changed?(status)}
    }
    private func removeObservers() {
        for (id,key,block) in observers {
            var a=key
            AudioObjectRemovePropertyListenerBlock(id,&a,queue,block)
        }
        observers.removeAll();observedID=nil
    }
    private func observe(_ id:AudioObjectID) {
        guard automatic,observedID != id else{return}
        removeObservers();observedID=id
        func add(_ object:AudioObjectID,_ selector:UInt32,_ scope:UInt32=kAudioObjectPropertyScopeGlobal) {
            var a=MicrophoneHAL.address(selector,scope)
            let block:AudioObjectPropertyListenerBlock={ [weak self] _,_ in self?.check() }
            if AudioObjectAddPropertyListenerBlock(object,&a,queue,block)==noErr {
                observers.append((object,a,block))
            }
        }
        add(MicrophoneHAL.system,kAudioHardwarePropertyDevices)
        add(MicrophoneHAL.system,kAudioHardwarePropertyDefaultInputDevice)
        if id != kAudioObjectUnknown {
            add(id,kAudioDevicePropertyDeviceIsAlive)
            add(id,kAudioDevicePropertyNominalSampleRate)
            add(id,kAudioDevicePropertyStreamConfiguration,kAudioDevicePropertyScopeInput)
            add(id,kAudioDevicePropertyHogMode)
        }
    }
    func check() {
        dispatchPrecondition(condition:.onQueue(queue))
        guard sink != nil else{return}
        let current=resolve(selection)
        observe(current?.id ?? kAudioObjectUnknown)
        if current != route {
            // A device can finish negotiating its format during AudioUnitInitialize.
            // Compare the actual client format, not just the pre-open snapshot.
            // A name or ownership-reporting change alone must not interrupt PCM.
            let previous=route
            route=current
            if let current, let reader, let previous,
               current.id==previous.id, current.uid==previous.uid,
               current.obstacle==nil, current.rate==reader.sampleRate, current.channels==reader.channels {
                publish(received ? "Listening":"Opening")
            } else {
                close()
                // Format notifications can arrive repeatedly while a Bluetooth
                // profile settles. Keep the backoff if an open just failed.
                if previous?.uid != current?.uid || previous?.id != current?.id ||
                    previous?.obstacle != current?.obstacle || now()>=retryAt {resetRetry()}
            }
        }
        guard authorization() == .authorized else {
            if reader != nil {close()}
            publish("Permission needed","Allow MeowLingo in Privacy & Security → Microphone, then retry.")
            return
        }
        guard let current else {
            publish("Disconnected","Reconnect the selected microphone or choose another input in Settings → Audio.")
            return
        }
        if let error=current.obstacle {
            publish(current.alive ? "Unavailable":"Disconnected",error)
            return
        }
        if reader != nil {
            // Silence is valid PCM. Only a missing callback indicates a stall.
            if now()-lastFrame>3 {failed("No microphone buffers arrived for 3 seconds. Check the selected input.")}
            else if received && now()-started>5 {resetRetry()}
            return
        }
        guard now()>=retryAt else{return}
        let token=epoch
        let input=factory(current.id,queue){[weak self] pcm,status in
            guard let self,self.epoch==token,self.reader != nil else{return}
            guard let pcm,status==noErr else {
                self.failed("Microphone audio interrupted (\(status)). Check the input connection.");return
            }
            self.lastFrame=self.now()
            guard self.sink?(pcm)==true else {
                self.failed("Speech processing fell behind the microphone. Retrying input.");return
            }
            if !self.received {self.received=true;self.publish("Listening")}
        }
        reader=input
        publish(attempts==0 ? "Opening":"Reconnecting",failure)
        let status=input.start()
        guard status==noErr else {
            failed("\(input.stage) failed (\(status)). Check microphone access and the selected device.")
            return
        }
        started=now();lastFrame=started
    }
    private func failed(_ reason:String) {
        close();attempts+=1
        failure=reason
        retryAt=now()+min(30,pow(2,Double(min(attempts-1,5))))
        publish("Reconnecting",reason)
    }
}

// The diagnostics test and translation use the same reader, never parallel
// audio sessions. Only state transitions reach SwiftUI, never PCM buffers.
@MainActor final class SharedMicrophone:ObservableObject {
    @Published private(set) var status=MicrophoneStatus()
    @Published private(set) var testing=false
    let level=LevelMeter()
    private let worker:MicrophoneWorker
    private var token=UUID()
    private var timeout:Task<Void,Never>?
    private var active=false
    private var lastTestProblem:String?
    private var uid=""
    var onStatus:((MicrophoneStatus)->Void)?

    init(worker:MicrophoneWorker=MicrophoneWorker()){self.worker=worker}
    deinit {
        timeout?.cancel()
        let worker=worker
        worker.queue.async{worker.end()}
    }
    func inspect(_ selected:String) {
        guard !active else{return}
        if uid != selected {lastTestProblem=nil}
        uid=selected
        let request=token
        worker.queue.async { [weak self] in
            let info=MicrophoneStatus(device:MicrophoneHAL.resolve(selected),
                                      permission:AVCaptureDevice.authorizationStatus(for:.audio))
            DispatchQueue.main.async { [weak self] in
                guard let self,!self.active,self.token==request,self.uid==selected else{return}
                var updated=info
                if self.status.permission != info.permission || self.status.device != info.device {
                    self.lastTestProblem=nil
                }
                updated.problem=self.lastTestProblem
                if self.status != updated {self.status=updated}
            }
        }
    }
    func select(_ selected:String) {
        guard active else {inspect(selected);return}
        guard selected != uid else{return}
        uid=selected
        level.reset()
        worker.queue.async{[worker] in worker.select(selected)}
    }
    func retry() {
        guard active else{return}
        worker.queue.async{[worker,uid] in worker.select(uid,force:true)}
    }
    func test(_ selected:String) {
        guard !active else{return}
        testing=true
        start(selected) { _ in true }
    }
    func stopTest() {
        if testing {stop()}
    }
    func start(_ selected:String,consume:@escaping MicrophoneWorker.Sink) {
        if active {stop()}
        lastTestProblem=nil
        uid=selected;active=true
        let request=UUID()
        token=request
        let access=AVCaptureDevice.authorizationStatus(for:.audio)
        status=MicrophoneStatus(device:status.device,permission:access,
                                state:access == .notDetermined ? "Waiting for permission":"Opening")
        let begin: @MainActor ()->Void = { [weak self] in
            guard let self,self.active,self.token==request else{return}
            let meter=self.level
            self.worker.queue.async { [weak self,worker=self.worker,uid=self.uid] in
                worker.begin(uid,consume:{pcm in
                    meter.observe(pcm)
                    return consume(pcm)
                },report:{[weak self] info in
                    DispatchQueue.main.async { [weak self] in
                        guard let self,self.active,self.token==request else{return}
                        self.status=info
                        if !self.testing {self.onStatus?(info)}
                    }
                })
            }
            if self.testing {
                self.timeout=Task{[weak self] in
                    do {try await Task.sleep(for:.seconds(15))}catch{return}
                    if self?.token==request {self?.stopTest()}
                }
            }
        }
        if access == .notDetermined {
            AVCaptureDevice.requestAccess(for:.audio){_ in Task { @MainActor in begin() }}
        } else {begin()}
    }
    func stop(){
        guard active else{return}
        lastTestProblem=testing ? status.problem:nil
        active=false;testing=false;token=UUID()
        timeout?.cancel();timeout=nil
        worker.queue.async{[worker,level] in worker.end();level.reset()}
        status=MicrophoneStatus(device:status.device,permission:status.permission,problem:lastTestProblem)
    }
}
