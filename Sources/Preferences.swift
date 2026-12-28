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
enum TranslationAppearance: String, CaseIterable {
    case floatingCards, classic
    static let key = "translationAppearance"

    var title: String {
        self == .floatingCards ? "Floating Cards" : "Classic View"
    }
    var detail: String {
        self == .floatingCards ? "Scroll back through each phrase." : "Follow You in place and read Caller as plain paragraphs."
    }
}

// Both windows observe this object directly. A presentation change never
// publishes a Session update or triggers a capture preference observer.
@MainActor final class TranslationAppearanceStore: ObservableObject {
    private let defaults: UserDefaults
    @Published private(set) var selection: TranslationAppearance

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selection = defaults.string(forKey: TranslationAppearance.key)
            .flatMap(TranslationAppearance.init(rawValue:)) ?? .floatingCards
    }

    func select(_ mode: TranslationAppearance) {
        guard selection != mode else { return }
        selection = mode
        defaults.set(mode.rawValue, forKey: TranslationAppearance.key)
    }
}

// Fixed examples keep private conversations out of the Settings window.
private struct TranslationThumbnail: View {
    let mode: TranslationAppearance

    var body: some View {
        Group {
            switch mode {
            case .floatingCards:
                VStack(spacing: 6) {
                    phrase("好久不见。", "It’s been a while.", active: false)
                    phrase("你好吗？", "How are you?", active: true)
                }
                .padding(10)
            case .classic:
                VStack(alignment: .leading, spacing: 3) {
                    Text("Mandarin · Original").font(.caption).foregroundStyle(.secondary)
                    Text("你好吗？").font(.system(size: 13))
                    Spacer(minLength: 6)
                    Text("English · Translation").font(.caption).foregroundStyle(.secondary)
                    Text("It’s been a while.").font(.caption).foregroundStyle(.secondary)
                    Text("How are you?").font(.system(size: 14, weight: .medium))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 122)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.72))
        .accessibilityHidden(true)
    }

    private func phrase(_ original: String, _ translated: String, active: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return HStack(alignment: .top, spacing: 7) {
            Image(systemName: "waveform").foregroundStyle(.blue).font(.caption)
            VStack(alignment: .leading, spacing: 2) {
                Text(original).font(.caption).foregroundStyle(.secondary)
                Text(translated).font(.system(size: 12, weight: .medium))
            }
            Spacer(minLength: 0)
            Text("4:21").font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9).frame(height: 47)
        .background(active ? Color.blue.opacity(0.10) : Color.primary.opacity(0.05), in: shape)
        .overlay(shape.strokeBorder(.blue.opacity(active ? 0.52 : 0), lineWidth: 1))
    }
}

struct TranslationAppearancePicker: View {
    @ObservedObject var store: TranslationAppearanceStore

    var body: some View {
        // Read selection in the parent body so both labels update in one pass.
        let selection = store.selection
        HStack(alignment: .top, spacing: 16) {
            option(.floatingCards, selected: selection == .floatingCards)
            option(.classic, selected: selection == .classic)
        }
        .padding(.vertical, 4)
        .animation(Motion.fade, value: selection)
    }

    private func option(_ mode: TranslationAppearance, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button {
            store.select(mode)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                TranslationThumbnail(mode: mode)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(selected ? Color.blue : Color.primary.opacity(0.16),
                                                lineWidth: selected ? 2.5 : 1))
                    .allowsHitTesting(false)
                    .padding(.bottom, 3)
                HStack(spacing: 6) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.blue : Color.secondary)
                        .font(.system(size: 15, weight: .medium))
                    Text(mode.title).font(.body.weight(.medium))
                }
                Text(mode.detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(Touch(radius: 13))
        .accessibilityLabel(mode.title)
        .accessibilityHint(mode.detail)
        .accessibilityIdentifier("translationAppearance." + mode.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
private struct CaptionSample: View {
    let style: CaptionStyle
    let cue: OutgoingCue
    @ViewState private var frame: PreviewFrame?
    private struct PreviewFrame {
        let id: Int
        let page: Int
        let bitmap: CGImage
    }
    private struct ImageKey: Equatable {
        let style: CaptionStyle
        let cue: OutgoingCue
    }

    var body: some View {
        let alignment: Alignment = style.position == "Top" ? .top : style.position == "Center" ? .center : .bottom
        ZStack {
            Color(red: 0.17, green: 0.22, blue: 0.32)
            Image(systemName: "person.crop.circle.fill").font(.system(size: 99)).foregroundStyle(.white.opacity(0.18))
            GeometryReader { geometry in
                if let frame {
                    let bitmap = frame.bitmap
                    let scale = min(geometry.size.width / 1280, (geometry.size.height - 24) / 335)
                    Image(decorative: bitmap, scale: 1).resizable()
                        .frame(width: CGFloat(bitmap.width) * scale, height: CGFloat(bitmap.height) * scale)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                        .id([frame.id, frame.page])
                        .transition(.opacity)
                }
            }.padding(.vertical, 12)
        }
        .frame(height: 164).clipShape(RoundedRectangle(cornerRadius: 12))
        .animation(Motion.spring, value: style.position)
        .onChange(of: ImageKey(style: style, cue: cue), initial: true) { old, new in
            let renderer = Compositor(useSurface: false)
            renderer.caption(new.cue.original, new.cue.translation, new.style)
            let replace = old.cue.id != new.cue.id || old.cue.page != new.cue.page
            withAnimation(replace && !Motion.reduced ? .easeInOut(duration: Compositor.transitionDuration) : nil) {
                frame = renderer.overlay.map { PreviewFrame(id: new.cue.id, page: new.cue.page, bitmap: $0) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("Subtitle preview. " + cue.translation)
    }
}

private struct SpeechTimingSetting: View {
    @ObservedObject var presenter: SubtitlePresenter
    let style: CaptionStyle
    let source: String
    let target: String
    @StateObject private var sample = SubtitlePresenter()
    @ViewState private var cycle = 0

    // The demo exercises the same queue and rasterizer without making model
    // calls or sending example captions to the camera or conversation history.
    private func examples(_ language: String) -> [String] {
        switch language {
        case "zh": return ["我们明天去海边", "我们明天去海边散步吧。", "我们可以坐早班火车。"]
        case "zh-Hant": return ["我們明天去海邊", "我們明天去海邊散步吧。", "我們可以坐早班火車。"]
        case "ja": return ["明日は海辺を", "明日は海辺を散歩しましょう。", "朝の電車に乗れます。"]
        case "ko": return ["내일 바닷가를", "내일 바닷가를 걸어요.", "아침 기차를 탈 수 있어요."]
        case "es": return ["Mañana podemos caminar", "Mañana podemos caminar junto al mar.", "Podemos tomar el primer tren."]
        case "pt": return ["Amanhã podemos caminhar", "Amanhã podemos caminhar à beira-mar.", "Podemos pegar o primeiro trem."]
        default: return ["Tomorrow we can walk", "Tomorrow we can walk by the sea.", "We can take the early train."]
        }
    }

    private func example(_ index: Int) -> OutgoingCue {
        OutgoingCue(id: cycle * 2 + (index == 2 ? 1 : 0), original: examples(source)[index],
                    translation: examples(target)[index], language: target, final: index != 0, style: style)
    }

    var body: some View {
        let pause = presenter.pauseDuration
        let speed = presenter.speed
        let label = ReadingPace.label(speed)
        let cue = presenter.visible ?? sample.visible ?? example(0)
        let duration = ReadingPace.seconds(cue.translation, language: cue.language, speed: speed)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Speech Pause Detection", systemImage: "waveform").font(.headline)
                Spacer()
                Text("\(pause, specifier: "%.1f") s").font(.callout.weight(.medium))
                    .monospacedDigit().foregroundStyle(.blue)
            }
            Text("Set how long to wait after speech stops. You and Caller are timed independently.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 2) {
                Slider(value: Binding(get: { presenter.pauseDuration }, set: { presenter.setPause($0) }),
                       in: SpeechPause.range, step: 0.1)
                    .labelsHidden().frame(maxWidth: .infinity)
                    .accessibilityLabel("Speech Pause Detection")
                    .accessibilityValue(String(format: "%.1f seconds", pause))
                    .accessibilityIdentifier("subtitles.pauseDuration")
                HStack {
                    Text("Quick response")
                    Spacer()
                    Text("Longer context")
                }.font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Label("Subtitle Reading Speed", systemImage: "captions.bubble").font(.headline)
                Spacer()
                Text(label).font(.callout.weight(.medium)).foregroundStyle(.blue)
                    .contentTransition(.opacity).animation(Motion.fade, value: label)
            }
            Text("Pace video and floating Caller captions. The transcript always keeps the full text.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 2) {
                Slider(value: Binding(get: { presenter.speed }, set: { presenter.setSpeed($0) }), in: 0...1)
                    .labelsHidden().frame(maxWidth: .infinity)
                    .accessibilityLabel("Subtitle Reading Speed")
                    .accessibilityValue(label + ", " + String(format: "%.1f seconds", duration))
                    .accessibilityIdentifier("subtitles.readingSpeed")
                    .help(ReadingPace.names.joined(separator: " · "))
                HStack {
                    Text("Slower")
                    Spacer()
                    Text("About \(duration, specifier: "%.1f") s for this caption").monospacedDigit()
                    Spacer()
                    Text("Faster")
                }.font(.caption).foregroundStyle(.secondary)
            }
            CaptionSample(style: style, cue: cue)
            HStack {
                Text(presenter.visible == nil ? "Sample subtitles" : "Live video subtitles")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Restore Defaults") { presenter.restoreDefaults() }
                    .controlSize(.small).disabled(speed == ReadingPace.balanced && pause == SpeechPause.standard)
            }
        }
        .padding(.vertical, 5)
        .onChange(of: speed, initial: true) { _, value in sample.setSpeed(value) }
        .onChange(of: sample.visible) { old, new in
            if old != nil && new == nil && presenter.visible == nil { cycle += 1 }
        }
        .task(id: presenter.visible == nil ? source + ":" + target + ":" + String(cycle) : "live") {
            sample.clear()
            guard presenter.visible == nil else { return }
            sample.setSpeed(presenter.speed)
            sample.offer(example(0))
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            var full = example(1)
            full.final = false
            sample.offer(full)
            let silence = clockNow()
            while clockNow() - silence < presenter.pauseDuration {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            sample.offer(example(1))
            sample.offer(example(2))
        }
        .onDisappear { sample.clear() }
    }
}

private struct MicrophoneDiagnostics:View {
    @ObservedObject var session:Session
    @ObservedObject var input:SharedMicrophone

    var body:some View {
        let info=input.status
        let device=info.device
        let listening=info.state=="Listening"
        Section("Microphone diagnostics") {
            LabeledContent("Input",value:device?.name ?? (session.prefs.mic.isEmpty ? "System default":"Selected microphone"))
            LabeledContent("Connection",value:device?.alive==true ? "Connected":"Unavailable")
            LabeledContent("Input level") {
                TimelineView(.periodic(from:.now,by:0.08)) { _ in
                    let value=listening ? input.level.read():0
                    ProgressView(value:value,total:1).progressViewStyle(.linear)
                        .frame(maxWidth:180).accessibilityLabel("Microphone input level")
                        .accessibilityValue("\(Int(value*100)) percent")
                }
            }
            LabeledContent("Hardware format") {
                if let device,device.rate.isFinite,device.rate>0 {
                    Text("\(Int(device.rate)) Hz · \(device.channels) \(device.channels == 1 ? "channel":"channels")")
                        .monospacedDigit()
                } else {Text("Unavailable")}
            }
            LabeledContent("Microphone permission",value:info.permissionName)
            LabeledContent("Exclusive access",value:device?.ownership ?? "Unknown")
            LabeledContent("Capture") {
                HStack(spacing:6) {
                    Circle().fill(listening ? .green:Color.secondary).frame(width:7,height:7)
                    Text(input.testing && listening ? "Checking level":info.state)
                }
            }
            if let problem=info.problem ?? device?.obstacle {
                Label(problem,systemImage:"exclamationmark.triangle").foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }
            if info.permission == .denied || info.permission == .restricted {
                Button("Open Microphone Privacy Settings") {
                    if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            if !session.running {
                HStack {
                    Button(input.testing ? "Stop check":"Check microphone") {
                        if input.testing {input.stopTest()} else {input.test(session.prefs.mic)}
                    }
                    Text("Checks levels for 15 seconds without recording or transcribing.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            } else if session.prefs.outgoing && (info.problem != nil || session.hasMicrophoneNotice) {
                Button("Retry microphone"){session.retryMicrophone()}
            }
        }
        .task(id:session.prefs.mic) {
            while !Task.isCancelled {
                input.inspect(session.prefs.mic)
                do {try await Task.sleep(for:.seconds(2))} catch {return}
            }
        }
        .onDisappear{input.stopTest()}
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
    @ViewState private var showCaptureDiagnostics=false
    private static let fonts=NSFontManager.shared.availableFontFamilies.sorted()
    private func color(_ field:WritableKeyPath<CaptionStyle,String>)->Binding<Color>{
        Binding(get:{Color(nsColor:NSColor(hex:session.prefs.style[keyPath:field]))},set:{session.prefs.style[keyPath:field]=NSColor($0).hex})
    }
    private var sidebarSelection: Binding<PreferencePage?> {
        Binding(
            get: { session.section },
            set: { page in
                guard let page else { return }
                // List can write its selection while SwiftUI is updating the sidebar.
                Task { @MainActor in
                    guard session.section != page else { return }
                    session.section = page
                }
            }
        )
    }

    var body:some View {
        NavigationSplitView{
            List(PreferencePage.allCases, selection: sidebarSelection) { page in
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
            Section("Translation Appearance") { TranslationAppearancePicker(store: session.translationAppearance) }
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
            MicrophoneDiagnostics(session:session,input:session.micCapture)
            Section("Caller"){
                DevicePicker(session:session,kind:.caller)
                Text("Only the selected app’s output is captured. All system audio also includes notifications and media.").foregroundStyle(.secondary)
                HStack {
                    if session.running {
                        Button("Retry caller audio"){session.retryCaller()}.disabled(!session.prepared || session.prefs.call=="off")
                        Spacer()
                        Text(session.lanes["in"]?.status ?? "").foregroundStyle(.secondary)
                    } else {
                        Button(session.checkingAudio ? "Stop check":"Check audio"){
                            if session.checkingAudio{session.cancelCheck()}else{session.testAudio()}
                        }.disabled(session.prefs.call=="off")
                        if session.checkingAudio {ProgressView().controlSize(.small)}
                        Text("Checks for sound without transcribing.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !session.audioCheckMessage.isEmpty {Text(session.audioCheckMessage).textSelection(.enabled)}
            }.onAppear{session.refreshCaptureID()}.onDisappear{if session.checkingAudio{session.cancelCheck()}}
            Section("System audio access"){
                Button("Open Privacy & Security"){
                    if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"){
                        NSWorkspace.shared.open(url)
                    }
                }
                Text("Allow MeowLingo under Screen & System Audio Recording. Audio-only access is sufficient.").foregroundStyle(.secondary)
                if let id=session.captureID {
                    DisclosureGroup(isExpanded:$showCaptureDiagnostics){
                        LabeledContent("App",value:id.bundle).textSelection(.enabled)
                        LabeledContent("Signing",value:id.label)
                        LabeledContent("Capture process",value:id.validHost ? "MeowLingo · PID "+String(getpid()):"Wrong host")
                        LabeledContent("Screen preflight",value:id.screen ? "Allowed":"Not granted · optional")
                        Text(id.hint).foregroundStyle(.secondary)
                        Text(Bundle.main.bundleURL.path).font(.caption).textSelection(.enabled)
                        Button("Recheck permissions"){session.refreshCaptureID()}
                    } label: {
                        Text("Capture diagnostics")
                            .contentShape(Rectangle())
                            .onTapGesture {withAnimation(Motion.fade){showCaptureDiagnostics.toggle()}}
                    }
                }
            }
            Button("Refresh devices"){session.reload()}
            Text("Changing the incoming app restarts the session. You can switch microphones while translating.").foregroundStyle(.secondary)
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
            Section("Speech & Subtitle Timing") {
                SpeechTimingSetting(presenter:session.outgoingSubtitles,style:session.prefs.style,
                                    source:session.prefs.from,target:session.prefs.to)
            }
            Section("Video"){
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
                Slider(value:$session.prefs.timeout,in:0...20,step:1){Text(session.prefs.timeout==0 ? "Keep visible":"Idle limit · \(Int(session.prefs.timeout)) s")}
                    .help("Caller subtitles hide after this delay. Video captions finish their reading time first. Set to zero to keep the last caption visible.")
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
                Text("Version "+(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "2.3.0")).foregroundStyle(.secondary)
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
