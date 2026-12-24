import SwiftUI

enum PreferencePage:String,CaseIterable,Identifiable {
    case general="General",appearance="Appearance",languages="Languages",audio="Audio",camera="Camera",subtitles="Subtitles",accessibility="Accessibility",advanced="Advanced",about="About"
    var id:String{rawValue}
    var icon:String {
        switch self{
        case .general:"gearshape.fill"
        case .appearance:"circle.lefthalf.filled"
        case .languages:"globe"
        case .audio:"waveform"
        case .camera:"video.fill"
        case .subtitles:"captions.bubble.fill"
        case .accessibility:"accessibility"
        case .advanced:"slider.horizontal.3"
        case .about:"info.circle.fill"
        }
    }
    var color:Color {
        switch self{
        case .general,.advanced:.gray
        case .appearance:.indigo
        case .audio:.pink
        case .camera:.green
        case .subtitles:.teal
        default:.blue
        }
    }
}
struct CaptionSize:View {
    @ObservedObject var session:Session
    var body:some View {
        Slider(value:$session.prefs.style.size,in:22...70,step:1){
            Text("Size · \(Int(session.prefs.style.size)) pt").monospacedDigit()
        }.help("Subtitle font size")
    }
}
private struct CaptionSample:View {
    let style:CaptionStyle
    let line:Line
    func font(_ size:CGFloat)->Font{style.family=="System" ? .system(size:size):.custom(style.family,size:size)}
    var body:some View {
        let alignment:Alignment=style.position=="Top" ? .top:style.position=="Center" ? .center:.bottom
        let original=line.translated.isEmpty ? "Nice to meet you.":line.original
        let translated=line.translated.isEmpty ? "很高兴认识你。":line.translated
        ZStack(alignment:alignment){
            Color(red:0.17,green:0.22,blue:0.32)
            Image(systemName:"person.crop.circle.fill").font(.system(size:99)).foregroundStyle(.white.opacity(0.18)).frame(maxWidth:.infinity,maxHeight:.infinity)
            VStack(spacing:3){
                if style.bilingual && original != translated {Text(original).font(font(style.size*0.28)).lineLimit(1)}
                Text(translated).font(font(style.size*0.41)).fontWeight(.semibold).lineLimit(2)
            }.foregroundStyle(Color(nsColor:NSColor(hex:style.ink))).multilineTextAlignment(.center).shadow(radius:1)
                .padding(.horizontal,12).padding(.vertical,6)
                .background(Color(nsColor:NSColor(hex:style.background)).opacity(style.opacity),in:RoundedRectangle(cornerRadius:9)).padding(12)
        }.frame(height:164).clipShape(RoundedRectangle(cornerRadius:12))
        .animation(Motion.spring,value:style.position).accessibilityLabel("Subtitle style preview. "+translated)
    }
}
struct PreferencesView:View{
    @ObservedObject var session:Session
    @AppStorage("lessMotion") var less=false
    @AppStorage("largeType") var large=false
    @AppStorage("hideMeters") var hide=false
    @AppStorage("showTiming") var timing=true
    @AppStorage("languageChoices") var languageData=Data()
    @Environment(\.openWindow) private var open
    @ViewState private var confirm=false
    private static let fonts=NSFontManager.shared.availableFontFamilies.sorted()
    private func color(_ field:WritableKeyPath<CaptionStyle,String>)->Binding<Color>{
        Binding(get:{Color(nsColor:NSColor(hex:session.prefs.style[keyPath:field]))},set:{session.prefs.style[keyPath:field]=NSColor($0).hex})
    }
    var body:some View {
        NavigationSplitView{
            List(PreferencePage.allCases,selection:Binding<PreferencePage?>(get:{session.section},set:{if let page=$0{session.section=page}})){page in
                HStack(spacing:9){
                    Image(systemName:page.icon).font(.system(size:13,weight:.medium)).foregroundStyle(.white)
                        .frame(width:23,height:23).background(page.color,in:RoundedRectangle(cornerRadius:6))
                    Text(page.rawValue).foregroundStyle(.primary)
                }.padding(.vertical,3).tag(page)
            }.listStyle(.sidebar).navigationSplitViewColumnWidth(min:175,ideal:185,max:220)
        }detail:{
            Form{preferences}.formStyle(.grouped)
                .id(session.section).navigationTitle(session.section.rawValue)
                .animation(Motion.fade,value:session.section)
        }.frame(minWidth:694,idealWidth:740,minHeight:515,idealHeight:572)
    }
    @ViewBuilder var preferences:some View{
        switch session.section {
        case .general:
            Section("Conversation"){
                Toggle("Floating subtitles",isOn:$session.prefs.floating)
                Toggle("Show translation time",isOn:$timing)
                Button("Show setup guide"){open(id:"studio");NSApp.activate();session.welcome=true}
            }
            Section("Keyboard shortcuts"){
                LabeledContent("Start or stop translation",value:"⌘ Return")
                LabeledContent("Swap languages",value:"⇧ ⌘ S")
                LabeledContent("Floating subtitles",value:"⇧ ⌘ F")
                LabeledContent("Settings",value:"⌘ ,")
            }
        case .appearance:
            Section("Appearance"){
                Picker("Appearance",selection:$session.prefs.theme){
                    ForEach(["System","Light","Dark"],id:\.self){name in
                        Label(name,systemImage:name=="System" ? "circle.lefthalf.filled":name=="Light" ? "sun.max":"moon").tag(name)
                    }
                }.pickerStyle(.segmented).labelsHidden()
                Text("System follows the appearance of your Mac.").foregroundStyle(.secondary)
            }
            Section("Conversation"){Toggle("Larger conversation text",isOn:$large);Toggle("Show audio waveforms",isOn:showMeters)}
        case .languages:
            Section("Conversation"){
                LanguageBar(session:session).padding(.vertical,8)
                Text("Choose the languages you and your caller speak. Switching languages restarts a live session.").foregroundStyle(.secondary)
            }
            Section("Language suggestions"){
                Button("Clear recent and frequent languages"){languageData=Data()}.disabled(languageData.isEmpty)
                Text("Only your choices and their counts are kept on this Mac.").foregroundStyle(.secondary)
            }
        case .audio:
            Section("You"){
                Toggle("Microphone",isOn:session.microphone)
                DevicePicker(session:session,kind:.mic)
            }
            Section("Caller"){
                DevicePicker(session:session,kind:.caller)
                Text("Choose the app carrying your call. All system audio also includes notifications and media. Use headphones to keep the two voices separate.").foregroundStyle(.secondary)
            }
            Button("Refresh devices"){session.reload()}
            Text("Changing audio sources restarts a live session.").foregroundStyle(.secondary)
        case .camera:
            Section("Video"){
                Toggle("Use camera",isOn:session.cameraEnabled)
                DevicePicker(session:session,kind:.camera)
                Button("Refresh devices"){session.reload()}
                LabeledContent("Status",value:session.cameraText)
                Button("Open clean video window"){session.shareWindow.show(session.video)}.disabled(!session.cameraOn)
                PositionPicker(session:session)
            }
            Section("MeowCam"){
                if session.hasCameraSigning {
                    Button(session.prefs.virtual ? "Disable camera output":"Enable MeowCam"){
                        if session.prefs.virtual{session.prefs.virtual=false}else{session.activate()}
                    }
                    Button("Remove camera",role:.destructive){confirm=true}.disabled(session.running)
                        .confirmationDialog("Remove MeowCam?",isPresented:$confirm){
                            Button("Remove camera",role:.destructive){session.activate(remove:true)}
                        }
                }else{
                    Text("Virtual camera registration requires an Apple-authorized build. You can still share the clean video window in calls.").foregroundStyle(.secondary)
                }
                if !session.cameraMessage.isEmpty{Text(session.cameraMessage).textSelection(.enabled)}
            }
        case .subtitles:
            Section("Video"){
                CaptionSample(style:session.prefs.style,line:session.lanes["out"] ?? Line())
                PositionPicker(session:session)
                Picker("Font",selection:$session.prefs.style.family){
                    Text("System").tag("System")
                    ForEach(Self.fonts,id:\.self){Text($0).tag($0)}
                }
                CaptionSize(session:session)
                ColorPicker("Text",selection:color(\.ink),supportsOpacity:false)
                ColorPicker("Background",selection:color(\.background),supportsOpacity:false)
                Slider(value:$session.prefs.style.opacity,in:0...1){Text("Background opacity")}
                Toggle("Show both languages",isOn:$session.prefs.style.bilingual)
                Slider(value:$session.prefs.timeout,in:0...20,step:1){Text(session.prefs.timeout==0 ? "Keep visible":"Hide after \(Int(session.prefs.timeout)) s")}
            }
            Section("Floating subtitles"){
                Toggle("Show caller subtitles",isOn:$session.prefs.floating)
                IncomingControls(style:session.prefs.style)
                Button("Preview for five seconds"){session.sample()}.disabled(session.running)
            }
        case .accessibility:
            Section("Reading"){
                Toggle("Larger conversation text",isOn:$large)
                Toggle("Show audio waveforms",isOn:showMeters)
                Toggle("Reduce motion in MeowLingo",isOn:$less)
                Text("MeowLingo also follows Reduce Motion, Reduce Transparency and Increase Contrast in macOS.").foregroundStyle(.secondary)
            }
        case .advanced:
            Section("Google Chrome"){
                LabeledContent("Translator",value:session.chrome)
                if !session.proof.isEmpty{Text(session.proof).textSelection(.enabled)}
                Button("Reconnect Chrome"){session.reconnect()}.disabled(!session.running)
            }
            Section("Live diagnostics"){
                ForEach(["out","in"],id:\.self){side in
                    if let line=session.lanes[side] {
                        LabeledContent(side=="out" ? "Microphone":"Caller audio",value:line.status)
                        if !line.detected.isEmpty{LabeledContent("Detected",value:line.detected)}
                        if let ms=line.modelMS{LabeledContent("Model",value:"\(ms) ms")}
                        if let ms=line.elapsedMS{LabeledContent("Caption",value:"\(ms) ms")}
                    }
                }
                LabeledContent("Video",value:"\(session.fps) fps · \(session.drops) skipped")
                if let ms=session.lanes["out"]?.frameMS{LabeledContent("Time to video frame",value:"\(ms) ms")}
            }
        case .about:
            VStack(spacing:8){
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:92,height:92)
                Text("MeowLingo").font(.title.bold())
                Text("Version "+(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "2.2.2")).foregroundStyle(.secondary)
                Text("Speak freely. Understand everyone.")
                Text("Made by Luke.").fontWeight(.medium)
            }.frame(maxWidth:.infinity).padding(.vertical,16)
            Section{
                Text("Speech recognition runs on your Mac. Google Chrome receives text only. Conversations are not saved.")
            }
        }
    }
    var showMeters:Binding<Bool>{Binding(get:{!hide},set:{hide = !$0})}
}
