import SwiftUI
import Combine
import AVFoundation

struct Language:Identifiable {
    let id:String,locale:String,name:String
    init(_ id:String,_ locale:String,_ name:String){self.id=id;self.locale=locale;self.name=name}
    static let all:[Language]=[
        .init("en","en-US","English"),.init("zh","zh-CN","Mandarin"),.init("es","es-ES","Spanish"),
        .init("ja","ja-JP","Japanese"),.init("pt","pt-BR","Portuguese"),.init("ko","ko-KR","Korean"),
        .init("ar","ar-SA","Arabic"),.init("bn","bn-IN","Bengali"),.init("bg","bg-BG","Bulgarian"),
        .init("zh-Hant","zh-TW","Chinese (Traditional)"),.init("hr","hr-HR","Croatian"),.init("cs","cs-CZ","Czech"),
        .init("da","da-DK","Danish"),.init("nl","nl-NL","Dutch"),.init("fi","fi-FI","Finnish"),
        .init("fr","fr-FR","French"),.init("de","de-DE","German"),.init("el","el-GR","Greek"),
        .init("he","he-IL","Hebrew"),.init("hi","hi-IN","Hindi"),.init("hu","hu-HU","Hungarian"),
        .init("id","id-ID","Indonesian"),.init("it","it-IT","Italian"),.init("kn","kn-IN","Kannada"),
        .init("lt","lt-LT","Lithuanian"),.init("mr","mr-IN","Marathi"),.init("no","nb-NO","Norwegian"),
        .init("pl","pl-PL","Polish"),.init("ro","ro-RO","Romanian"),.init("ru","ru-RU","Russian"),
        .init("sk","sk-SK","Slovak"),.init("sl","sl-SI","Slovenian"),.init("sv","sv-SE","Swedish"),
        .init("ta","ta-IN","Tamil"),.init("te","te-IN","Telugu"),.init("th","th-TH","Thai"),
        .init("tr","tr-TR","Turkish"),.init("uk","uk-UA","Ukrainian"),.init("vi","vi-VN","Vietnamese")]
    static func find(_ id:String)->Language {all.first{$0.id==id} ?? all[0]}
}

struct Settings:Codable,Equatable {
    var from="en",to="zh",mic="",camera="",call="off",theme="System"
    var outgoing=true,useCamera=true,floating=true,virtual=false
    var style=CaptionStyle()
    var timeout=6.0
}
// The feed, history and outstanding request all refer to the same record.
// Its identity and timestamp never change when the recognizer revises a phrase.
@MainActor final class SubtitleRecord: ObservableObject, Identifiable {
    let id:Int, side:String, date:Date
    @Published private(set) var original:String
    @Published private(set) var translation=""
    @Published private(set) var final=false
    @Published var interrupted=false
    private(set) var translatedSource=""
    var complete:Bool { !translation.isEmpty && translatedSource==original }

    init(id:Int,side:String,original:String,date:Date) {
        self.id=id; self.side=side; self.original=original; self.date=date
    }
    func revise(_ source:String, final:Bool) {
        guard !self.final else{return}
        if original != source {
            original=source
            if !source.hasPrefix(translatedSource) {
                translatedSource=""
                translation=""
            }
        }
        if final {self.final=true}
    }
    // When speech grows faster than translation, a matching prefix is still
    // readable. Never attach a corrected-away hypothesis to the current text.
    func apply(_ result:String, source:String) -> Bool {
        guard !result.isEmpty, original.hasPrefix(source),
              source.count>=translatedSource.count else{return false}
        if interrupted {interrupted=false}
        translatedSource=source
        translation=result
        return true
    }
}

@MainActor final class TranslationFeed: ObservableObject {
    @Published private(set) var cards=[SubtitleRecord]()
    func append(_ card:SubtitleRecord) {cards.append(card)}
    func clear() {cards.removeAll()}
}

private struct TranslationRequest {
    let revision:Int,card:SubtitleRecord,text:String,final:Bool
    var sent:Double
}

private struct TranslationLane {
    var stream=SubtitleStream()
    var request:TranslationRequest?
    var pause:Task<Void,Never>?
    var refresh:Task<Void,Never>?
    var nextPartial=0.0
    var cursor=0
    var previous:SubtitleRecord?
    var latest:SubtitleRecord?
    var dirty=false
}

struct Line {
    var phrase=0,previous="",translatedSource=""
    var original="",translated="",status="Standby",detected=""
    var seq=0,modelMS:Int?,elapsedMS:Int?,frameMS:Int?
    var last:Double=0,end:Double?,entered:Double=0,final=false
}
struct Choice:Identifiable {let id:String,name:String}

@MainActor final class Session:ObservableObject {
    @Published var prefs:Settings {
        didSet {
            if let data=try? JSONEncoder().encode(prefs){UserDefaults.standard.set(data,forKey:"prefs")}
            if prefs.style != oldValue.style {render("out");render("in")}
            if prefs.timeout != oldValue.timeout {
                outgoingSubtitles.setIdleLimit(prefs.timeout)
                callerSubtitles.setIdleLimit(prefs.timeout)
            }
            if prefs.floating != oldValue.floating {render("in")}
            if prefs.virtual != oldValue.virtual {video.setVirtual(prefs.virtual)}
        }
    }
    @Published var running=false
    @Published var prepared=false
    @Published var entry=""
    let micMeter=LevelMeter(), callerMeter=LevelMeter()
    let micCapture=SharedMicrophone()
    @Published var section=PreferencePage.general
    @Published var welcome=false
    @Published var cameraOn=false
    @Published var feeding=false
    @Published var cameraText="Camera off"
    @Published var notice=""
    @Published var chrome="Standby"
    @Published var proof=""
    @Published var cameraMessage=""
    @Published var lanes=["out":Line(),"in":Line()]
    @Published var inputs=[Choice]()
    @Published var cameras=[Choice]()
    @Published var apps=[Choice]()
    @Published var captureID:CaptureIdentity?
    @Published var checkingAudio=false
    @Published var audioCheckMessage=""
    private var audioCheck:CallAudio?
    private var audioCheckTask:Task<Void,Never>?
    private var checkID=UUID()
    private var audioNotice=""
    private var lastAudioSignal=false
    @Published var fps=0
    @Published var drops=0
    let shareWindow=ShareWindow()
    let video=Video(),relay=Bridge(),installer=Activation(),floating=Floating()
    private var generation="",lastSetup=0.0
    private var listeners=[String:SpeechLane](),tasks=[String:Task<Void,Never>](),retries=[String:Int]()
    private var timer:Timer?
    private var capturing=false
    let outgoingFeed=TranslationFeed(), incomingFeed=TranslationFeed()
    private func feed(_ side:String)->TranslationFeed {side=="in" ? incomingFeed:outgoingFeed}
    @Published private(set) var history=[SubtitleRecord]()
    private var streams=["in":TranslationLane(),"out":TranslationLane()]
    private var nextPhrase=0
    private var draining=false
    private var resumeOnStart=false
    private var languagePair=[String]()
    private var removing=false
    let translationAppearance: TranslationAppearanceStore
    let outgoingSubtitles: SubtitlePresenter
    let callerSubtitles: SubtitlePresenter
    private var speedSubscription: AnyCancellable?
    private var micDevicesSubscription: AnyCancellable?
    private func presenter(_ side:String)->SubtitlePresenter {
        side=="in" ? callerSubtitles:outgoingSubtitles
    }
    init(appearanceDefaults: UserDefaults = .standard){
        translationAppearance = TranslationAppearanceStore(defaults: appearanceDefaults)
        let settings=(try? JSONDecoder().decode(Settings.self,from:UserDefaults.standard.data(forKey:"prefs") ?? Data())) ?? Settings()
        outgoingSubtitles=SubtitlePresenter(defaults:appearanceDefaults,idleLimit:settings.timeout)
        callerSubtitles=SubtitlePresenter(idleLimit:settings.timeout,holdUntilIdle:true)
        prefs=settings
        speedSubscription=outgoingSubtitles.$speed.sink { [weak callerSubtitles] value in
            callerSubtitles?.setSpeed(value)
        }
        callerSubtitles.onChange={ [weak self] _,_ in self?.render("in") }
        outgoingSubtitles.onChange={ [weak self] cue,transition in
            self?.render("out",stamp:cue?.stamp,transition:transition)
        }
        micCapture.onStatus={ [weak self] state in
            guard let self,self.running,self.prefs.outgoing,self.listeners["out"] != nil else{return}
            self.lanes["out"]?.status=state.state
            if let problem=state.problem {
                if self.notice.isEmpty || self.hasMicrophoneNotice {self.notice="Microphone: "+problem}
            } else if self.hasMicrophoneNotice {self.notice=""}
        }
        relay.onMessage={ [weak self] msg in self?.receive(msg)}
        relay.onFailure={ [weak self] msg in self?.translationInterrupted(msg)}
        video.status={ [weak self] text,active,sending in
            self?.cameraText=text;self?.cameraOn=active;self?.feeding=sending
        }
        video.metrics={ [weak self] fps,drops,ms in
            if fps>0,self?.fps != fps {self?.fps=fps}
            if self?.drops != drops {self?.drops=drops}
            if let ms,self?.lanes["out"]?.frameMS != Int(ms) {self?.lanes["out"]?.frameMS=Int(ms)}
        }
        installer.update={ [weak self] msg,ok in
            guard let self else{return}
            cameraMessage=msg
            if ok {prefs.virtual = !removing}
        }
        micDevicesSubscription=NotificationCenter.default.publisher(for:AVCaptureDevice.wasConnectedNotification)
            .merge(with:NotificationCenter.default.publisher(for:AVCaptureDevice.wasDisconnectedNotification))
            .receive(on:DispatchQueue.main)
            .sink { [weak self] _ in self?.reloadInputs() }
        reload()
    }
    deinit {timer?.invalidate()}
    private func reloadInputs(){
        let audio=AVCaptureDevice.DiscoverySession(deviceTypes:[.microphone,.external],mediaType:.audio,position:.unspecified)
        inputs=audio.devices.map{Choice(id:$0.uniqueID,name:$0.localizedName)}
    }
    func reload(){
        reloadInputs()
        cameras=AVCaptureDevice.DiscoverySession(deviceTypes:[.builtInWideAngleCamera,.external,.continuityCamera],mediaType:.video,position:.unspecified).devices.filter{$0.localizedName != "MeowCam"}.map{Choice(id:$0.uniqueID,name:$0.localizedName)}
        var known=CallTarget.known
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let key=app.bundleIdentifier,key != Bundle.main.bundleIdentifier,let name=app.localizedName,known[key]==nil{known[key]=name}
        }
        apps=known.map{Choice(id:$0.key,name:$0.value)}.sorted{$0.name<$1.name}
    }
    var callName:String {
        if prefs.call.isEmpty {return "All system audio"}
        if prefs.call=="off" {return "Off"}
        return apps.first{$0.id==prefs.call}?.name ?? "Selected app"
    }
    func refreshCaptureID(){captureID=CaptureIdentity.inspect()}
    private func markWorking() {
        guard let id=captureID,!id.digest.isEmpty else{return}
        UserDefaults.standard.set(id.digest,forKey:CaptureIdentity.lastWorking)
        if id.changed {refreshCaptureID()}
    }
    func cancelCheck(clear:Bool=true) {
        checkID=UUID()
        audioCheckTask?.cancel();audioCheckTask=nil
        audioCheck?.stop();audioCheck=nil
        checkingAudio=false
        if clear {audioCheckMessage=""}
    }
    func testAudio(){
        guard !running,prefs.call != "off" else{return}
        cancelCheck()
        let id=checkID,identity=CaptureIdentity.inspect()
        captureID=identity
        do {
            let target=try CallTarget.selected(prefs.call)
            checkingAudio=true
            audioCheckMessage="Play a sound in "+callName+". Checking for up to 15 seconds."
            let test=CallAudio(queue:DispatchQueue(label:"MeowLingo.audio.check"),receive:{_ in},state:{[weak self] text in
                guard text=="Listening" else{return}
                DispatchQueue.main.async{[weak self] in
                    guard let self,self.checkID==id else{return}
                    self.markWorking()
                    self.audioCheckMessage="Audio received from "+self.callName+". Check complete."
                    self.cancelCheck(clear:false)
                }
            },failure:{[weak self] message in
                DispatchQueue.main.async{[weak self] in
                    guard let self,self.checkID==id else{return}
                    self.audioCheckMessage=message
                    self.cancelCheck(clear:false)
                }
            })
            audioCheck=test
            audioCheckTask=Task{[weak self] in
                do{
                    try await test.start(target,identity:identity)
                    try Task.checkCancellation()
                    try await Task.sleep(for:.seconds(15))
                    guard let self,self.checkID==id else{return}
                    self.audioCheckMessage="No signal detected. Play sound in the selected app and check System Audio Recording access."
                    self.cancelCheck(clear:false)
                }catch{
                    guard let self,self.checkID==id,!Task.isCancelled else{return}
                    self.audioCheckMessage=error.localizedDescription
                    self.cancelCheck(clear:false)
                }
            }
        } catch {audioCheckMessage=error.localizedDescription}
    }
    func activate(remove:Bool=false){removing=remove;installer.submit(remove:remove)}
    // A device restart or lost connection can interrupt an in-flight card.
    // Retry its exact source only when the same language pair is still active.
    func prepareFeeds(keepingConversation:Bool) {
        outgoingSubtitles.clear();callerSubtitles.clear()
        let pair=[prefs.from,prefs.to]
        let keep=keepingConversation || resumeOnStart
        for side in ["in","out"] {
            let queue=feed(side)
            var lane=TranslationLane()
            if keep {
                let retry=languagePair==pair && (side=="out" || prefs.call != "off")
                lane.cursor=retry ? (streams[side]?.cursor ?? 0):queue.cards.count
                for card in queue.cards.dropFirst(lane.cursor) where card.interrupted {
                    card.interrupted=false
                }
            } else {queue.clear()}
            streams[side]=lane
        }
        if !keep {history.removeAll()}
        resumeOnStart=false
        languagePair=pair
    }
    func start(keepingConversation:Bool=false){
        guard !running else{return}
        micCapture.stopTest()
        cancelCheck();audioNotice=""
        if draining {endDrain()}
        prepareFeeds(keepingConversation:keepingConversation)
        running=true;notice="";proof="";retries.removeAll()
        timer=Timer.scheduledTimer(withTimeInterval:0.4,repeats:true){ [weak self] _ in
            Task{@MainActor in self?.tick()}
        }
        lanes=["out":Line(),"in":Line()]
        chrome="Connecting to Chrome"
        generation=UUID().uuidString;lastSetup=clockNow()
        relay.run(["kind":"setup","from":prefs.from,"to":prefs.to,"session":generation,"out":true,"in":prefs.call != "off"])
    }
    func stop(){
        micCapture.stop();clearMicrophoneNotice()
        cancelCheck();clearCallerNotice()
        // Window close and Quit may both call stop while final replies drain.
        guard running else{floating.hide();return}
        for side in ["in","out"] {
            seal(side)
            streams[side]?.pause?.cancel()
            streams[side]?.refresh?.cancel()
        }
        draining=prepared && relay.online
        entry="";running=false;prepared=false;capturing=false;chrome="Standby"
        for job in tasks.values{job.cancel()}
        for listener in listeners.values{listener.stop()}
        tasks.removeAll();listeners.removeAll()
        micMeter.reset();callerMeter.reset()
        outgoingSubtitles.clear();callerSubtitles.clear()
        shareWindow.close();video.stop();floating.hide()
        if draining {pump("in");pump("out");checkDrain()} else {endDrain()}
        lanes=lanes.mapValues{Line(seq:$0.seq)};fps=0;drops=0
    }
    private func translationInterrupted(_ message:String){
        notice=message
        resumeOnStart = resumeOnStart || !history.isEmpty ||
            !incomingFeed.cards.isEmpty || !outgoingFeed.cards.isEmpty
        // A failed companion cannot drain the pending queue.
        prepared=false
        stop()
    }
    private func endDrain(){
        timer?.invalidate()
        timer=nil
        for (side,lane) in streams {
            for card in feed(side).cards.dropFirst(lane.cursor) where !card.complete {
                card.interrupted=true
            }
        }
        draining=false
        generation=""
        relay.stop()
    }
    private func checkDrain(){
        if draining && streams.allSatisfy({$0.value.request==nil && $0.value.cursor>=feed($0.key).cards.count}) {endDrain()}
    }
    func restart(){
        if running {
            stop()
            start(keepingConversation:true)
        }
    }
    func swap(){let a=prefs.from;prefs.from=prefs.to;prefs.to=a;restart()}
    func reconnect(){
        if !running{start();return}
        prepared=false;lastSetup=clockNow();chrome="Reopening Chrome";relay.open()
    }
    private func tick(){
        if draining && !relay.online {endDrain()}
        guard running || draining else{return}
        for side in ["in","out"] {
            if var request=streams[side]?.request,clockNow()-request.sent>8,prepared || draining {
                request.sent=clockNow()
                streams[side]?.request=request
                send(side,request)
            }
        }
        guard running else{return}
        if !relay.online && clockNow()-lastSetup>14 {
            if capturing {
                translationInterrupted("Chrome stopped responding. Start translation again to resume these cards.")
            } else {
                notice="Chrome stopped responding. Reopen the companion to resume."
            }
            return
        }
    }
    private func clearCallerNotice(){
        if !audioNotice.isEmpty && notice==audioNotice {notice=""}
        audioNotice=""
    }
    var hasCallerNotice:Bool {!audioNotice.isEmpty && notice==audioNotice}
    private func showCallerNotice(_ text:String) {
        audioNotice="Call audio: "+text
        if notice.isEmpty || notice.hasPrefix("Call audio: "){notice=audioNotice}
    }
    func retryCaller(){
        guard prepared,running,prefs.call != "off" else{return}
        clearCallerNotice();tasks["in"]?.cancel();listeners["in"]?.stop()
        retries["in"]=0;callerMeter.reset()
        listen("in")
    }
    var hasMicrophoneNotice:Bool {notice.hasPrefix("Microphone: ")}
    private func clearMicrophoneNotice(){if hasMicrophoneNotice {notice=""}}
    func setMicrophoneEnabled(_ enabled:Bool) {
        guard prefs.outgoing != enabled else{return}
        prefs.outgoing=enabled
        if !enabled {micCapture.stopTest()}
        clearMicrophoneNotice()
        guard running,capturing else{return}
        retries["out"]=0
        if enabled {listen("out");return}
        micCapture.stop()
        tasks.removeValue(forKey:"out")?.cancel()
        listeners.removeValue(forKey:"out")?.stop()
        seal("out")
        micMeter.reset()
        lanes["out"]?.status="Text only"
    }
    func selectMicrophone(_ uid:String) {
        guard prefs.mic != uid else{return}
        prefs.mic=uid
        // Keep the audio sample clock, analyzer, draft, and both model queues.
        micCapture.select(uid)
    }
    func retryMicrophone() {
        guard running,capturing,prefs.outgoing else{return}
        clearMicrophoneNotice()
        if listeners["out"] == nil || lanes["out"]?.status=="Unavailable" && micCapture.status.state=="Off" {
            tasks.removeValue(forKey:"out")?.cancel()
            listeners.removeValue(forKey:"out")?.stop()
            retries["out"]=0
            listen("out")
        } else {micCapture.retry()}
    }
    private func listen(_ side:String){
        let incoming=side=="in"
        streams[side]?.pause?.cancel()
        streams[side]?.pause=nil
        streams[side]?.stream.changeClock()
        let meter=incoming ? callerMeter:micMeter
        meter.reset()
        watchPause(side)
        if incoming {refreshCaptureID();lastAudioSignal=false}
        let identity=incoming ? captureID:nil
        let bundle=prefs.call
        let locale=Language.find(incoming ? prefs.to:prefs.from).locale
        lanes[side]?.status="Preparing speech"
        let unit=SpeechLane();listeners[side]=unit
        unit.meter=meter
        unit.phrase={ [weak self,weak unit] phrase in
            guard let self,let unit,self.listeners[side]===unit else{return}
            self.accept(side,phrase)
        }
        unit.callState={ [weak self,weak unit] text in
            guard let self,let unit,self.listeners["in"]===unit else{return}
            self.lanes["in"]?.status=text
            if text=="Listening" {
                if !self.lastAudioSignal {self.markWorking();self.lastAudioSignal=true}
                self.clearCallerNotice()
            } else if text=="No signal",!self.lastAudioSignal {
                self.showCallerNotice("No signal from "+self.callName+". Play audio there. If it’s already playing, check System Audio Recording access.")
            }
        }
        unit.failed={ [weak self,weak unit] msg in
            guard let self,let unit,self.listeners[side] === unit else{return}
            self.interruption(side,msg)
        }
        tasks[side]=Task{ [weak self,unit] in
            do {
                try await unit.start(locale:locale,incoming:incoming,bundle:bundle,identity:identity)
                guard !incoming,!Task.isCancelled,let self,self.listeners[side] === unit,
                      self.running,self.prefs.outgoing else{return}
                self.micCapture.start(self.prefs.mic) { [weak unit] pcm in
                    unit?.acceptMicrophone(pcm) ?? true
                }
            } catch {
                if Task.isCancelled{return}
                unit.stop()
                self?.lanes[side]?.status="Unavailable"
                if incoming {self?.showCallerNotice(error.localizedDescription)}
                else{self?.notice="Microphone: "+error.localizedDescription}
            }
        }
    }
    private func interruption(_ side:String,_ message:String){
        guard running else{return}
        if side=="out" {micCapture.stop()}
        streams[side]?.pause?.cancel()
        streams[side]?.pause=nil
        tasks[side]?.cancel();listeners[side]?.stop();listeners[side]=nil
        let count=retries[side,default:0]+1;retries[side]=count
        if count>3 {
            lanes[side]?.status="Interrupted"
            if side=="in"{showCallerNotice(message)}else{notice=message+" Stop and start again."}
            return
        }
        lanes[side]?.status="Reconnecting"
        tasks[side]=Task{ [weak self] in
            try? await Task.sleep(for:.seconds(count))
            if !Task.isCancelled && self?.running==true {self?.listen(side)}
        }
    }
    #if SPEECH_REPLAY
    func attachReplay(_ lane:SpeechLane,side:String) {listeners[side]=lane}
    #endif
    func finishUtterance(_ side:String="out") {
        guard running else{return}
        seal(side)
    }
    private func seal(_ side:String){
        streams[side]?.pause?.cancel()
        streams[side]?.pause=nil
        if let phrase=streams[side]?.stream.finish(){publish(side,phrase)}
    }

    func post() {
        guard running,prepared,!entry.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
        finishUtterance()
        publish("out",Phrase(text:entry,final:true,audioEnd:nil))
        entry=""
    }

    func accept(_ side:String,_ phrase:Phrase){
        guard running,streams[side] != nil else{return}
        if !phrase.words.isEmpty,let other=lanes[side=="in" ? "out":"in"],
           clockNow()-other.last<1.3 {
            // Keep speaker leakage suppression for near-simultaneous recognition.
            let key=phrase.text.lowercased().filter{$0.isLetter || $0.isNumber}
            if key.count>=6 && key==other.original.lowercased().filter({$0.isLetter || $0.isNumber}) {return}
        }
        let updates=streams[side]?.stream.update(phrase) ?? []
        guard !updates.isEmpty else{return}
        retries[side]=0
        for update in updates {publish(side,update)}
        watchPause(side)
    }

    // Each speaker has a separate sample clock, listener and pending task.
    // The pause slider is shared. Recognition callbacks are not silence.
    private func watchPause(_ side:String) {
        let meter=side=="in" ? callerMeter:micMeter
        guard streams[side]?.pause == nil,streams[side]?.stream.current != nil else{return}
        streams[side]?.pause=Task { [weak self] in
            while !Task.isCancelled {
                do {try await Task.sleep(for:.milliseconds(50))} catch {return}
                guard let self,self.running else{return}
                if self.listeners[side]?.reconnecting==true {continue}
                if meter.quiet+0.000001 >= self.outgoingSubtitles.pauseDuration {
                    if let unit=self.listeners[side],self.streams[side]?.stream.lastRangeFinal==false {
                        // A short pause can arrive before Apple's last word. Give
                        // pending recognition a chance to settle naturally first.
                        for _ in 0..<6 {
                            if self.streams[side]?.stream.lastRangeFinal==true || meter.quiet < self.outgoingSubtitles.pauseDuration {break}
                            do { try await Task.sleep(for:.milliseconds(40)) } catch {return}
                        }
                        if meter.quiet+0.000001 < self.outgoingSubtitles.pauseDuration {continue}
                        if self.streams[side]?.stream.lastRangeFinal==false,
                           let end=self.lanes[side]?.original.last, !".!?。！？".contains(end) {
                            await unit.settle()
                        }
                        do { try await Task.sleep(for:.milliseconds(80)) } catch {return}
                        guard !Task.isCancelled, self.running, self.listeners[side] === unit,
                              !unit.reconnecting else {continue}
                        if meter.quiet+0.000001 < self.outgoingSubtitles.pauseDuration {continue}
                    }
                    self.finishUtterance(side)
                    return
                }
            }
        }
    }

    private func publish(_ side:String,_ phrase:Phrase){
        guard var line=lanes[side] else{return}
        let value=phrase.text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty else{return}
        if !phrase.final && !line.final && line.original==value {return}
        let queue=feed(side)
        let card:SubtitleRecord
        if let active=queue.cards.last,!active.final {
            card=active
        } else {
            // Briefly coalesce the first isolated caller token. A completed
            // short answer always bypasses the partial throttle.
            let single=side=="in" && !phrase.final && value.count<8 && !value.contains(where: \.isWhitespace)
            streams[side]?.nextPartial=single ? clockNow()+0.24:0
            nextPhrase+=1
            let now=clockNow()
            card=SubtitleRecord(id:nextPhrase,side:side,original:value,
                date:Date(timeIntervalSinceNow:(phrase.audioEnd ?? now)-now))
            queue.append(card)
            line.phrase=card.id
            line.previous=streams[side]?.latest?.translation ?? ""
            line.elapsedMS=nil;line.modelMS=nil
        }
        card.revise(value,final:phrase.final)
        presenter(side).revise(id:card.id,source:value)
        // Promote a matching interim without issuing the same model call twice.
        if phrase.final && card.complete {present(card,stamp:phrase.audioEnd)}
        line.original=value
        line.translated=card.translation
        line.translatedSource=card.translatedSource
        line.final=phrase.final
        line.last=clockNow();line.entered=line.last;line.end=phrase.audioEnd
        if phrase.final {
            let previous=streams[side]?.latest
            streams[side]?.previous=previous
            streams[side]?.latest=card
            // Speakers may finish in the opposite order from when they started.
            let index=history.lastIndex(where:{$0.id<card.id}).map{$0+1} ?? 0
            history.insert(card,at:index)
        }
        streams[side]?.dirty = !phrase.final
        lanes[side]=line
        pump(side)
    }

    // One in-flight translation per speaker. A growing partial is replaceable,
    // but every sealed card is retained until its exact source has a result.
    private func pump(_ side:String){
        guard prepared || draining,var lane=streams[side],lane.request==nil,
              var line=lanes[side] else{return}
        let cards=feed(side).cards
        while lane.cursor<cards.count && cards[lane.cursor].final && cards[lane.cursor].complete {
            lane.cursor+=1
        }
        guard lane.cursor<cards.count else{streams[side]=lane;return}
        let card=cards[lane.cursor]
        let now=clockNow()
        if !card.final {
            guard lane.dirty && running && !card.complete else{streams[side]=lane;return}
            if now<lane.nextPartial {
                let delay=lane.nextPartial-now
                if lane.refresh==nil {
                    lane.refresh=Task{[weak self] in
                        do {try await Task.sleep(for:.seconds(delay))} catch {return}
                        self?.streams[side]?.refresh=nil
                        self?.pump(side)
                    }
                }
                streams[side]=lane
                return
            }
            lane.dirty=false
            lane.nextPartial=now+0.25
        }
        line.seq+=1
        let request=TranslationRequest(revision:line.seq,card:card,text:card.original,final:card.final,sent:now)
        lane.request=request
        streams[side]=lane
        lanes[side]=line
        send(side,request)
    }

    private func send(_ side:String,_ request:TranslationRequest){
        relay.send(["kind":"speech","session":generation,"text":request.text,"side":side,
                    "n":request.revision,"final":request.final])
    }

    private func receive(_ message:Packet){
        guard running || draining,message["session"] as? String==generation else{return}
        if message["kind"] as? String=="status" {
            guard running else{return}
            chrome=message["message"] as? String ?? "Waiting"
            if message["state"] as? String=="error" {
                let reason=chrome
                if capturing {translationInterrupted(reason+" Check the Chrome tab and start again.")}
                else {notice=reason+" Check the Chrome tab."}
            }
            if message["state"] as? String=="ready" {
                notice="";proof=message["proof"] as? String ?? "";prepared=true
                for side in ["in","out"] {
                    if let request=streams[side]?.request {send(side,request)}
                    else {pump(side)}
                }
                if !capturing{
                    capturing=true
                    if prefs.useCamera {cameraText="Opening camera";video.start(id:prefs.camera,virtual:prefs.virtual)}
                    if prefs.outgoing{listen("out")}else{lanes["out"]?.status="Text only"}
                    if prefs.call=="off" {lanes["in"]?.status="Audio off"}
                    else if listeners["in"]==nil {listen("in")}
                }
            }
            return
        }
        guard let side=message["side"] as? String,var line=lanes[side],
              let n=message["n"] as? Int,let text=message["text"] as? String else{return}
        if message["kind"] as? String=="detected" {
            if n==line.seq {lanes[side]?.detected=text}
            return
        }
        guard message["kind"] as? String=="caption",let job=streams[side]?.request,
              job.revision==n else{return}
        streams[side]?.request=nil
        if text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && job.final {
            // An empty final must not keep the entire queue retrying forever.
            job.card.interrupted=true
            if running {presenter(side).interrupt(id:job.card.id)}
            streams[side]?.cursor+=1
        }
        let accepted=job.card.apply(text.trimmingCharacters(in:.whitespacesAndNewlines),source:job.text)
        if running && accepted {
            let previous=line.final ? streams[side]?.previous:streams[side]?.latest
            if let previous {line.previous=previous.translation}
            let matches=line.phrase==job.card.id && !line.original.isEmpty
            if matches {
                line.translated=text;line.translatedSource=job.text
                line.modelMS=message["ms"] as? Int
                line.elapsedMS=Int(max(0,clockNow()-(line.end ?? line.entered))*1000)
                line.last=clockNow()
            }
            lanes[side]=line
            // Queue delayed finals even when the transcript has advanced.
            if !job.card.final || job.card.complete {
                present(job.card,stamp:matches ? line.end ?? line.entered:nil)
            }
        }
        pump(side)
        if draining {pump(side=="in" ? "out":"in");checkDrain()}
    }
    private func present(_ card:SubtitleRecord,stamp:Double?){
        let target=card.side=="in" ? prefs.from:prefs.to
        presenter(card.side).offer(OutgoingCue(id:card.id,original:card.translatedSource,
            translation:card.translation,language:target,final:card.final,stamp:stamp,style:prefs.style))
    }
    func render(_ side:String,stamp:Double?=nil,transition:Bool=false){
        if side=="out" {
            let cue=outgoingSubtitles.visible
            video.caption(cue?.original ?? "",cue?.translation ?? "",prefs.style,
                          since:stamp,animated:transition && !Motion.reduced)
            return
        }
        if prefs.floating, let cue=callerSubtitles.visible {
            floating.present(cue.original,cue.translation,prefs.style)
        } else {floating.hide()}
    }
    func sample(){
        guard !running else{return}
        floating.present("Welcome to the call.","欢迎加入通话。",prefs.style)
        DispatchQueue.main.asyncAfter(deadline:.now()+5){[weak self] in self?.render("in")}
    }
}
