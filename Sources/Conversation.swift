import SwiftUI
import AVFoundation

struct SoundTrace:View {
    let meter:LevelMeter
    let listening:Bool
    let tint:Color
    @Environment(\.accessibilityReduceMotion) var reduce
    @AppStorage("lessMotion") var less=false
    @AppStorage("hideMeters") var hide=false
    @ViewState private var samples=[Double](repeating:0,count:29)
    var body:some View {
        if !hide {
            Canvas{context,size in
                let count=max(1,min(samples.count,Int(size.width/3.5)))
                let width=size.width/CGFloat(count)
                for i in 0..<count {
                    let sample=listening ? samples[i+samples.count-count]:0
                    let height=2.4+sample*(size.height-2.4)
                    let bar=CGRect(x:CGFloat(i)*width,y:(size.height-height)/2,width:2.35,height:height)
                    context.fill(Path(roundedRect:bar,cornerRadius:1.18),with:.color(tint.opacity(listening ? 0.95:0.38)))
                }
            }.frame(minWidth:30,idealWidth:96,maxWidth:96).frame(height:26)
            .accessibilityHidden(true)
            .task(id:listening){
                samples=Array(repeating:0,count:29)
                guard listening else{return}
                while !Task.isCancelled {
                    let level=meter.read()
                    let slow=reduce || less
                    if slow {
                        samples=(0..<29).map{Double($0)<level*29 ? 0.4:0}
                    }else{
                        samples.removeFirst();samples.append(level)
                    }
                    do{try await Task.sleep(for:.milliseconds(slow ? 200:48))}catch{return}
                }
            }
        }
    }
}

struct SpeechBlock:View {
    @Environment(\.colorScheme) var scheme
    let label:String,content:String,hint:String
    let translated:Bool
    @AppStorage("largeType") var large=false
    var body:some View {
        VStack(alignment:.leading,spacing:4) {
            Text(label).font(.system(size:12,weight:.medium)).foregroundStyle(scheme == .dark ? Color(white:0.75):Color(white:0.37))
            Text(content.isEmpty ? hint:content)
                .font(.system(size:(translated ? 19:15)+(large ? 3:0),weight:translated ? .medium:.regular))
                .foregroundStyle(content.isEmpty ? (scheme == .dark ? Color(white:0.68):Color(white:0.41)):Color.primary.opacity(translated ? 1:0.82))
                .lineLimit(translated ? 3:2).truncationMode(.head).textSelection(.enabled)
                .contentTransition(Motion.reduced ? .identity:.opacity)
                .animation(Motion.reduced ? nil:.easeOut(duration:0.095),value:content)
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
}
struct Speaker:View{
    @ObservedObject var session:Session
    let me:Bool
    @AppStorage("largeType") var large=false
    @AppStorage("showTiming") var timing=true
    var body:some View{
        let line=session.lanes[me ? "out":"in"] ?? Line()
        let lang=Language.find(me ? session.prefs.from:session.prefs.to).name
        let output=Language.find(me ? session.prefs.to:session.prefs.from).name
        let tint=me ? Color.blue:Color.teal
        let on=me ? session.prefs.outgoing:session.prefs.call != "off"
        let state=session.running ? line.status:on ? "Standby":me ? "Text only":"Audio off"
        VStack(alignment:.leading,spacing:11){
            HStack(spacing:9){
                Image(systemName:me ? "person.fill":"headphones").font(.system(size:15,weight:.medium))
                    .foregroundStyle(tint).frame(width:30,height:30).background(tint.opacity(0.13),in:Circle()).accessibilityHidden(true)
                Text(me ? "You":"Caller").font(.system(size:17,weight:.semibold))
                Spacer(minLength:4)
                SoundTrace(meter:me ? session.micMeter:session.callerMeter,listening:line.status=="Listening",tint:tint)
                    .layoutPriority(-1)
                Text(state).lineLimit(1).fixedSize().font(.callout).foregroundStyle(.secondary)
            }
            Group {
                if !me && !on {
                    VStack(alignment:.leading,spacing:5){
                        Text(lang+" · Original").font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                        Menu {
                            DevicePicker(session:session,kind:.caller).pickerStyle(.inline)
                            Divider()
                            Button("Refresh devices"){session.reload()}
                        }label:{
                            HStack(spacing:5){
                                Text("Choose incoming audio")
                                Image(systemName:"chevron.down").font(.caption.bold())
                            }.font(.system(size:14,weight:.medium)).foregroundStyle(Color.accentColor)
                        }.menuIndicator(.hidden).menuStyle(.button).buttonStyle(Touch(radius:6))
                        .help("Choose your calling app to hear the caller")
                    }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                }else{
                    SpeechBlock(label:lang+" · Original",content:line.original,hint:me ? (on ? "Your speech":"Your typed text"):"Caller’s speech",translated:false)
                }
            }.frame(height:large ? 67:57)
            SpeechBlock(label:output+" · Translation",content:line.translated,hint:me ? "Your translation":"Caller’s translation",translated:true)
                .frame(minHeight:large ? 97:86)
        }.overlay(alignment:.bottomTrailing){
            if timing,let ms=line.elapsedMS,!line.translated.isEmpty {
                Text("\(ms) ms").monospacedDigit().font(.caption2).foregroundStyle(.secondary)
                    .help("Time from speech or text to caption").offset(y:10)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .accessibilityElement(children:.contain)
    }
}
struct Compose:View{
    @ObservedObject var session:Session
    @FocusState private var typing:Bool
    var body:some View{
        HStack(spacing:6){
            TextField("Type a caption",text:$session.entry).textFieldStyle(.plain)
                .focused($typing).onSubmit{session.post()}.accessibilityLabel("Outgoing caption")
            Button{session.post()}label:{
                Image(systemName:"arrow.up.circle.fill").font(.system(size:23))
                    .foregroundStyle(session.prepared && !session.entry.isEmpty ? Color.accentColor:Color.secondary)
                    .frame(width:28,height:28)
            }.buttonStyle(Touch(radius:14)).accessibilityLabel("Translate caption")
                .disabled(!session.prepared || session.entry.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }.padding(.leading,15).padding(.trailing,6).frame(height:39)
        .background(Color(nsColor:.textBackgroundColor).opacity(0.75),in:Capsule())
        .overlay(Capsule().strokeBorder(typing ? Color.accentColor:Color.primary.opacity(0.13),lineWidth:typing ? 2:1).allowsHitTesting(false))
        .help(session.prepared ? "Press Return to translate":"Start translation to send typed captions")
    }
}
struct StartControl:View{
    @ObservedObject var session:Session
    var body:some View {
        Button{session.runOrStop()}label:{
            HStack(spacing:9){
                Image(systemName:session.running ? "stop.fill":"waveform")
                    .contentTransition(Motion.reduced ? .identity:.symbolEffect(.replace))
                Text(session.running ? "Stop translation":"Start translation").font(.system(size:14,weight:.semibold))
            }.frame(maxWidth:.infinity).frame(height:28)
        }.buttonStyle(.borderedProminent).tint(session.running ? .red:.blue).controlSize(.large)
            .keyboardShortcut(.return,modifiers:.command).help("Start or stop translation (⌘Return)")
            .animation(Motion.spring,value:session.running)
    }
}
struct Conversation:View {
    @ObservedObject var session:Session
    let horizontal:Bool
    var body:some View {
        let layout=horizontal ? AnyLayout(HStackLayout(alignment:.top,spacing:20)):AnyLayout(VStackLayout(spacing:19))
        layout{
            Speaker(session:session,me:true)
            Divider()
            Speaker(session:session,me:false)
        }
    }
}

struct CameraStage:View {
    @ObservedObject var session:Session
    @Binding var expanded:Bool
    @ViewState private var over=false
    @ViewState private var showOptions=false
    @Environment(\.accessibilityVoiceOverEnabled) var voiceOver
    var body:some View {
        let active=session.cameraOn
        let controlsAtTop=active && session.placement.wrappedValue=="Bottom"
        ZStack{
            Color.black
            CameraView(display:session.video.preview).transaction{$0.animation=nil}
                .accessibilityLabel("Your captioned video")
            if !active {
                ZStack{
                    Color(red:0.081,green:0.087,blue:0.108)
                    RadialGradient(colors:[Color(red:0.13,green:0.19,blue:0.32).opacity(0.85),.clear],
                                   center:UnitPoint(x:0.5,y:0.39),startRadius:0,endRadius:320)
                    VStack(spacing:7){
                        Image(nsImage:NSImage(named:"MeowLingoMark") ?? NSApp.applicationIconImage)
                            .resizable().scaledToFit().frame(width:112,height:94).accessibilityHidden(true)
                        Text(!session.prefs.useCamera ? "Camera off":session.running ? session.cameraText:"Camera preview")
                            .font(.system(size:19,weight:.semibold)).lineLimit(2)
                        Text(!session.prefs.useCamera ? "Use the video button to turn it on.":session.running ? "Waiting for video":"Start translation to see your video.")
                            .foregroundStyle(.white.opacity(0.76)).font(.system(size:13))
                    }.padding(.horizontal,24).padding(.bottom,23).multilineTextAlignment(.center)
                }
            }
            VStack(spacing:0) {
                HStack(spacing:10) {
                    if active {
                        HStack(spacing:6){
                            Circle().fill(.green).frame(width:7,height:7)
                            Text(session.feeding ? "MeowCam":"Preview")
                            if session.fps>0{Text("· \(session.fps) fps").monospacedDigit().foregroundStyle(.white.opacity(0.78))}
                        }.font(.caption.weight(.medium)).padding(.horizontal,11).frame(height:27).background(.black.opacity(0.62),in:Capsule())
                    }
                    Spacer()
                    HStack(spacing:2){
                        if active {
                            Tool("Open clean video window","macwindow.on.rectangle"){session.shareWindow.show(session.video)}
                            Tool("Full-screen video","arrow.up.left.and.arrow.down.right"){session.shareWindow.fullScreen(session.video)}
                        }
                        Tool(expanded ? "Show conversation":"Expand preview",expanded ? "arrow.down.right.and.arrow.up.left":"arrow.up.backward.and.arrow.down.forward.square"){
                            withAnimation(Motion.spring){expanded.toggle()}
                        }
                    }.padding(2).crystal(Capsule())
                }
                if !controlsAtTop {Spacer(minLength:0)}
                HStack(spacing:4){
                    ForEach(DeviceKind.allCases,id:\.self){kind in
                        DeviceControl(session:session,kind:kind)
                        Divider().frame(height:17).opacity(0.7)
                    }
                    Tool("Video subtitles","captions.bubble",size:34){showOptions=true}
                        .popover(isPresented:$showOptions,arrowEdge:.bottom){
                            VStack(alignment:.leading,spacing:14){
                                Text("Video subtitles").font(.headline)
                                PositionPicker(session:session).pickerStyle(.segmented).labelsHidden()
                                Toggle("Show both languages",isOn:$session.prefs.style.bilingual).toggleStyle(.switch)
                                CaptionSize(session:session)
                            }.padding(19).frame(width:310)
                        }
                }.padding(.horizontal,9).padding(.vertical,6).crystal(Capsule())
                    .padding(.top,controlsAtTop ? 5:0)
                if controlsAtTop{Spacer(minLength:0)}
            }.padding(15)
            .opacity(active && !over && !showOptions && !voiceOver ? 0.30:1)
            .animation(Motion.fade,value:over)
        }.environment(\.colorScheme,.dark).foregroundStyle(.white)
        .clipShape(RoundedRectangle(cornerRadius:23,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:23).strokeBorder(.white.opacity(0.085),lineWidth:1).allowsHitTesting(false))
        .onHover{over=$0}
    }
}
