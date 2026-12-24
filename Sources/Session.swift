import SwiftUI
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
struct Line {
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
            if prefs.floating != oldValue.floating {render("in")}
            if prefs.virtual != oldValue.virtual {video.setVirtual(prefs.virtual)}
        }
    }
    @Published var running=false
    @Published var prepared=false
    @Published var entry=""
    let micMeter=LevelMeter(), callerMeter=LevelMeter()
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
    @Published var fps=0
    @Published var drops=0
    let shareWindow=ShareWindow()
    let video=Video(),relay=Bridge(),installer=Activation(),floating=Floating()
    private var generation="",lastSetup=0.0
    private var listeners=[String:SpeechLane](),tasks=[String:Task<Void,Never>](),retries=[String:Int]()
    private var timer:Timer?
    private var capturing=false
    private var lastSubmit=[String:String]()
    private var removing=false
    init(){
        prefs=(try? JSONDecoder().decode(Settings.self,from:UserDefaults.standard.data(forKey:"prefs") ?? Data())) ?? Settings()
        relay.onMessage={ [weak self] msg in self?.receive(msg)}
        relay.onFailure={ [weak self] msg in self?.notice=msg;self?.stop()}
        video.status={ [weak self] text,active,sending in
            self?.cameraText=text;self?.cameraOn=active;self?.feeding=sending
        }
        video.metrics={ [weak self] fps,drops,ms in
            if fps>0 {self?.fps=fps}
            if self?.drops != drops {self?.drops=drops}
            if let ms {self?.lanes["out"]?.frameMS=Int(ms)}
        }
        installer.update={ [weak self] msg,ok in
            guard let self else{return}
            cameraMessage=msg
            if ok {prefs.virtual = !removing}
        }
        reload()
        timer=Timer.scheduledTimer(withTimeInterval:0.4,repeats:true){ [weak self] _ in
            Task{@MainActor in self?.tick()}
        }
    }
    func reload(){
        let audio=AVCaptureDevice.DiscoverySession(deviceTypes:[.microphone,.external],mediaType:.audio,position:.unspecified)
        inputs=audio.devices.map{Choice(id:$0.uniqueID,name:$0.localizedName)}
        cameras=AVCaptureDevice.DiscoverySession(deviceTypes:[.builtInWideAngleCamera,.external,.continuityCamera],mediaType:.video,position:.unspecified).devices.filter{$0.localizedName != "MeowCam"}.map{Choice(id:$0.uniqueID,name:$0.localizedName)}
        var known=["com.google.Chrome":"Google Chrome / Meet","com.hnc.Discord":"Discord","com.tencent.xinWeChat":"WeChat","net.whatsapp.WhatsApp":"WhatsApp","us.zoom.xos":"Zoom","com.microsoft.teams2":"Microsoft Teams"]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let key=app.bundleIdentifier,key != Bundle.main.bundleIdentifier,let name=app.localizedName,known[key]==nil{known[key]=name}
        }
        apps=known.map{Choice(id:$0.key,name:$0.value)}.sorted{$0.name<$1.name}
    }
    func activate(remove:Bool=false){removing=remove;installer.submit(remove:remove)}
    func start(){
        guard !running else{return}
        running=true;notice="";proof="";retries.removeAll()
        lanes=["out":Line(),"in":Line()]
        chrome="Connecting to Chrome"
        generation=UUID().uuidString;lastSetup=clockNow()
        relay.run(["kind":"setup","from":prefs.from,"to":prefs.to,"session":generation,"out":true,"in":prefs.call != "off"])
    }
    func stop(){
        entry="";running=false;prepared=false;capturing=false;generation="";chrome="Standby"
        for job in tasks.values{job.cancel()}
        for listener in listeners.values{listener.stop()}
        tasks.removeAll();listeners.removeAll();lastSubmit.removeAll()
        micMeter.reset();callerMeter.reset()
        shareWindow.close();video.stop();relay.stop();floating.hide()
        lanes=["out":Line(),"in":Line()];fps=0;drops=0
    }
    func restart(){if running{stop();start()}}
    func swap(){let a=prefs.from;prefs.from=prefs.to;prefs.to=a;restart()}
    func reconnect(){
        if !running{start();return}
        prepared=false;lastSetup=clockNow();chrome="Reopening Chrome";relay.open()
    }
    private func tick(){
        guard running else{return}
        if !relay.online && clockNow()-lastSetup>14 {
            notice="Chrome stopped responding. Reopen the companion to resume."
            if capturing{stop()}
            return
        }
        for side in ["in","out"] {
            guard let line=lanes[side],!line.original.isEmpty,prefs.timeout>0,clockNow()-line.last>prefs.timeout else{continue}
            lanes[side]?.original="";lanes[side]?.translated="";lanes[side]?.seq+=1
            lastSubmit[side]=nil;render(side)
        }
    }
    private func listen(_ side:String){
        let incoming=side=="in"
        let input=incoming ? nil:prefs.mic
        let bundle=prefs.call
        let locale=Language.find(incoming ? prefs.to:prefs.from).locale
        lanes[side]?.status="Preparing speech"
        let unit=SpeechLane();listeners[side]=unit
        unit.meter=incoming ? callerMeter:micMeter
        unit.phrase={ [weak self] phrase in self?.accept(side,phrase) }
        unit.ready={ [weak self] in self?.lanes[side]?.status="Listening" }
        unit.failed={ [weak self] msg in self?.interruption(side,msg) }
        tasks[side]=Task{ [weak self] in
            do{try await unit.start(locale:locale,mic:input,bundle:bundle)}
            catch {
                if Task.isCancelled{return}
                unit.stop()
                self?.lanes[side]?.status="Unavailable"
                self?.notice=(incoming ? "Call audio: ":"Microphone: ")+error.localizedDescription
            }
        }
    }
    private func interruption(_ side:String,_ message:String){
        guard running else{return}
        tasks[side]?.cancel();listeners[side]?.stop();listeners[side]=nil
        let count=retries[side,default:0]+1;retries[side]=count
        if count>3 {lanes[side]?.status="Interrupted";notice=message+" Stop and start again.";return}
        lanes[side]?.status="Reconnecting"
        tasks[side]=Task{ [weak self] in
            try? await Task.sleep(for:.seconds(count))
            if !Task.isCancelled && self?.running==true {self?.listen(side)}
        }
    }
    func accept(_ side:String,_ phrase:Phrase){
        guard prepared,running,var line=lanes[side] else{return}
        let value=phrase.text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty else{return}
        let key=value.lowercased().filter{$0.isLetter || $0.isNumber}
        let other=lanes[side=="in" ? "out":"in"]!
        // Suppress a near-simultaneous identical recognition leaking through speakers.
        if key.count>=6 && clockNow()-other.last<1.3 && other.original.lowercased().filter({$0.isLetter || $0.isNumber})==key{return}
        if lastSubmit[side]==value && !phrase.final && !line.final{return}
        lastSubmit[side]=value;retries[side]=0
        if line.final && line.original != value {line.translated=""}
        line.final=phrase.final;line.original=value;line.last=clockNow();line.entered=line.last;line.end=phrase.audioEnd;line.seq+=1
        lanes[side]=line
        relay.send(["kind":"speech","session":generation,"text":String(value.suffix(1800)),"side":side,"n":line.seq,"final":phrase.final])
    }
    private func receive(_ message:Packet){
        guard running,message["session"] as? String==generation else{return}
        if message["kind"] as? String=="status" {
            chrome=message["message"] as? String ?? "Waiting"
            if message["state"] as? String=="error" {
                let reason=chrome
                if capturing{stop()}
                notice=reason+" Check the Chrome tab."
            }
            if message["state"] as? String=="ready" {
                notice="";proof=message["proof"] as? String ?? "";prepared=true
                if !capturing{
                    capturing=true
                    if prefs.useCamera {cameraText="Opening camera";video.start(id:prefs.camera,virtual:prefs.virtual)}
                    if prefs.outgoing{listen("out")}else{lanes["out"]?.status="Text only"}
                    if prefs.call != "off"{listen("in")}else{lanes["in"]?.status="Audio off"}
                }
            }
            return
        }
        guard let side=message["side"] as? String,var line=lanes[side],
              message["n"] as? Int == line.seq,let text=message["text"] as? String else{return}
        if message["kind"] as? String=="detected"{lanes[side]?.detected=text;return}
        guard message["kind"] as? String=="caption" else{return}
        line.translated=text;line.modelMS=message["ms"] as? Int
        line.elapsedMS=Int(max(0,clockNow()-(line.end ?? line.entered))*1000);line.last=clockNow()
        lanes[side]=line
        render(side,stamp:line.end ?? line.entered)
    }
    func render(_ side:String,stamp:Double?=nil){
        let l=lanes[side]!
        if side=="out" {video.caption(l.original,l.translated,prefs.style,since:stamp)}
        else if prefs.floating && !l.translated.isEmpty {floating.present(l.original,l.translated,prefs.style)}
        else{floating.hide()}
    }
    func sample(){
        guard !running else{return}
        floating.present("Welcome to the call.","欢迎加入通话。",prefs.style)
        DispatchQueue.main.asyncAfter(deadline:.now()+5){[weak self] in self?.render("in")}
    }
}
