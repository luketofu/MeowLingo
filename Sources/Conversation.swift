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
            .task(id:[listening,reduce || less]){
                samples=Array(repeating:0,count:29)
                guard listening else{return}
                while !Task.isCancelled {
                    let level=meter.read()
                    let slow=reduce || less
                    if slow {
                        let next:[Double]=(0..<29).map{Double($0)<level*29 ? 0.4:0}
                        if samples != next {samples=next}
                    }else if level>0 || samples.contains(where:{$0>0}){
                        var next=samples
                        next.removeFirst()
                        next.append(level)
                        samples=next
                    }
                    do{try await Task.sleep(for:.milliseconds(slow ? 200:48))}catch{return}
                }
            }
        }
    }
}

private struct TranslationCard: View {
    @ObservedObject var card:SubtitleRecord
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @AppStorage("largeType") private var large=false

    var body:some View {
        let shape=RoundedRectangle(cornerRadius:16,style:.continuous)
        let dark=scheme == .dark
        let active = !card.final
        let stroke=active ? Color.blue.opacity(contrast == .increased ? 1:0.62)
                          : Color.primary.opacity(contrast == .increased ? 0.35:0.045)
        HStack(alignment:.top,spacing:10) {
            Image(systemName:"waveform")
                .font(.system(size:14,weight:.medium)).foregroundStyle(.blue)
                .frame(width:18,height:18).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                HStack(alignment:.firstTextBaseline,spacing:8) {
                    Text(verbatim:card.original)
                        .font(.system(size:large ? 16:13))
                        .foregroundStyle(Color.primary.opacity(contrast == .increased ? 1:0.76))
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .accessibilityLabel("Original, "+card.original)
                    Text(card.date,format:.dateTime.hour().minute())
                        .font(.system(size:11)).monospacedDigit()
                        .foregroundStyle(Color.primary.opacity(contrast == .increased ? 0.9:0.65)).fixedSize()
                }
                let pending=card.interrupted ? "Translation interrupted":"…"
                Text(verbatim:card.translation.isEmpty ? pending:card.translation)
                    .font(.system(size:large ? 19:15,weight:.medium))
                    .foregroundStyle(card.translation.isEmpty ? Color.secondary:Color.primary)
                    .contentTransition(Motion.reduced ? .identity:.opacity)
                    .accessibilityLabel(card.translation.isEmpty ? (card.interrupted ? pending:"Awaiting translation"):"Translation, "+card.translation)
            }.fixedSize(horizontal:false,vertical:true)
             .textSelection(.enabled)
        }
        .padding(.horizontal,13).padding(.vertical,10)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(shape.fill(Color.blue.opacity(active ? (dark ? 0.17:0.085):0)))
        .background {
            if opaque {
                shape.fill(Color(white:dark ? 0.20:0.94))
            } else {
                shape.fill(.thinMaterial)
                    .overlay(shape.fill(Color.primary.opacity(dark ? 0.065:0.024)))
            }
        }
        .overlay(shape.strokeBorder(stroke,lineWidth:active ? 1.25:0.65).allowsHitTesting(false))
        .shadow(color:.black.opacity(dark ? 0.12:0.035),radius:2,y:1)
        .animation(Motion.fade,value:active)
        .accessibilityElement(children:.contain)
        .accessibilityLabel(active ? "Live phrase":"Phrase")
    }
}

enum CallerContent: String, CaseIterable {
    case translation = "Translation", original = "Original", both = "Both"
}

struct CallerFormat {
    let mode:CallerContent
    let size:CGFloat
    let cards:Bool
}

// Observe each record in place. The live paragraph can grow to any height
// without republishing or reformatting the rest of the conversation.
private struct CallerParagraph:View {
    @ObservedObject var card:SubtitleRecord
    let format:CallerFormat
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body:some View {
        let live = !card.final
        let pending = card.translation.isEmpty
        let shape = RoundedRectangle(cornerRadius:15,style:.continuous)
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:6) {
                if live || format.cards {
                    Image(systemName:"waveform").foregroundStyle(live ? Color.accentColor:Color.secondary)
                        .accessibilityHidden(true)
                }
                Text(card.date,format:.dateTime.hour().minute()).monospacedDigit().foregroundStyle(.secondary)
                if live {Text("Live").foregroundStyle(Color.accentColor)}
                else if card.interrupted {Text("Translation interrupted").foregroundStyle(.secondary)}
            }.font(.caption.weight(.medium))
            if format.mode != .translation || card.interrupted {
                Text(verbatim:card.original)
                    .font(.system(size:format.mode == .both ? max(13,format.size-2):format.size))
                    .foregroundStyle(format.mode == .both && contrast != .increased ? Color.secondary:Color.primary)
                    .accessibilityLabel("Original, "+card.original)
            }
            if format.mode != .original && (!pending || !card.interrupted) {
                Text(verbatim:pending ? "Translating…":card.translation)
                    .font(.system(size:format.size,weight:pending ? .regular:.medium))
                    .foregroundStyle(pending ? Color.secondary:Color.primary)
                    .accessibilityLabel(pending ? "Awaiting translation":"Translation, "+card.translation)
            }
        }
        .lineLimit(nil).lineSpacing(3).textSelection(.enabled)
        .frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
        .padding(.horizontal,format.cards ? 13:1).padding(.vertical,format.cards ? 10:5)
        .background {
            if format.cards {
                if !opaque {shape.fill(.thinMaterial)}
                shape.fill(live ? Color.blue.opacity(0.09):Color.primary.opacity(opaque ? 0.075:0.032))
                shape.strokeBorder(live ? Color.blue.opacity(0.62):Color.primary.opacity(0.07),lineWidth:live ? 1.2:0.65)
            }
        }
        .overlay(alignment:.bottom) {
            if !format.cards && !live {Divider().offset(y:5)}
        }
        .animation(Motion.fade,value:live)
        .accessibilityElement(children:.contain)
    }
}

// The embedded transcript and expanded reader use the same preferences.
// Neither writes to Session.prefs, which owns the capture configuration.
struct CallerTranscript:View {
    @ObservedObject var feed:TranslationFeed
    let appearance:TranslationAppearance
    @AppStorage("callerTranscriptMode") private var mode:CallerContent = .translation
    @AppStorage("callerTranscriptSize") private var size=16.0
    @AppStorage("largeType") private var large=false
    @ViewState private var readingOffset:CGFloat?
    var body:some View {
        CardStack(feed:feed,readingOffset:$readingOffset,
                  caller:CallerFormat(mode:mode,size:CGFloat(size)+(large ? 3:0),cards:appearance == .floatingCards))
            .onChange(of:feed.cards.first?.id) {_,_ in readingOffset=nil}
    }
}

struct ReadingControls:View {
    @AppStorage("callerTranscriptMode") private var mode:CallerContent = .translation
    @AppStorage("callerTranscriptSize") private var size=16.0
    @AppStorage("largeType") private var large=false
    @ViewState private var showing=false
    var body:some View {
        Button {showing.toggle()} label:{
            Image(systemName:"textformat.size").frame(width:28,height:28)
        }.buttonStyle(Touch(radius:7))
        .help("Choose text and font size").accessibilityLabel("Caller reading options")
        .popover(isPresented:$showing,arrowEdge:.bottom) {
            VStack(alignment:.leading,spacing:13) {
                Text("Caller transcript").font(.headline)
                Picker("Show",selection:$mode) {
                    ForEach(CallerContent.allCases,id:\.self) { choice in
                        Text(choice.rawValue).tag(choice)
                    }
                }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Show caller text")
                Divider()
                HStack {
                    Text("Text size")
                    Spacer()
                    Text("\(Int(size)+(large ? 3:0)) pt").monospacedDigit().foregroundStyle(.secondary)
                }
                HStack {
                    Image(systemName:"textformat").font(.caption2).accessibilityHidden(true)
                    Slider(value:$size,in:13...26,step:1).accessibilityLabel("Caller text size")
                    Image(systemName:"textformat").font(.title3).accessibilityHidden(true)
                }
            }.padding(16).frame(width:284)
        }
    }
}

struct CallerReader:View {
    @ObservedObject var feed:TranslationFeed
    @ObservedObject var display:TranslationAppearanceStore
    @Environment(\.dismiss) private var dismiss

    var body:some View {
        VStack(spacing:14) {
            HStack(spacing:10) {
                Image(systemName:"headphones").foregroundStyle(.teal)
                Text("Caller transcript").font(.title3.weight(.semibold))
                Spacer()
                ReadingControls()
                Button("Done"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            Divider()
            if feed.cards.isEmpty {
                Text("Caller speech and translations appear here.").foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                CallerTranscript(feed:feed,appearance:display.selection)
            }
        }
        .padding(22)
        .frame(minWidth:480,idealWidth:720,maxWidth:.infinity,minHeight:330,idealHeight:540,maxHeight:.infinity)
    }
}

// Each speaker owns a separate scroll position. Only a user gesture can pause
// following. New text and pending translations can also change a row's height.
struct CardStack: View {
    @ObservedObject var feed:TranslationFeed
    @Binding var readingOffset:CGFloat?
    var caller:CallerFormat? = nil
    private var following:Bool {readingOffset == nil}
    @ViewState private var fits=false
    @ViewState private var tracking=false
    @ViewState private var position=ScrollPosition(edge:.bottom)

    var body:some View {
        ScrollView {
            LazyVStack(spacing:10) {
                ForEach(feed.cards) { card in
                    Group {
                        if let caller {CallerParagraph(card:card,format:caller)}
                        else {TranslationCard(card:card)}
                    }
                        .transition(Motion.reduced ? .identity:.opacity.combined(with:.offset(y:9)))
                }
            }
            .padding(.leading,2).padding(.trailing,9).padding(.vertical,3)
            .animation(following ? Motion.spring:nil,value:feed.cards.last?.id)
        }
        .defaultScrollAnchor(following ? .bottom:.top,for:.initialOffset)
        .defaultScrollAnchor(.top,for:.alignment)
        .defaultScrollAnchor(following && !tracking ? .bottom:nil,for:.sizeChanges)
        .scrollBounceBehavior(.basedOnSize)
        .scrollPosition($position)
        .onAppear {
            if let readingOffset {position.scrollTo(y:readingOffset)}
        }
        .onScrollPhaseChange { _,phase,context in
            switch phase {
            case .tracking,.interacting,.decelerating:
                tracking=true
            case .idle where tracking:
                tracking=false
                let geometry=context.geometry
                readingOffset=geometry.visibleRect.maxY >= geometry.contentSize.height-12
                    ? nil:max(0,geometry.visibleRect.minY)
            default:break
            }
        }
        .onScrollGeometryChange(for:Bool.self) { geometry in
            geometry.contentSize.height>0 && geometry.contentSize.height<=geometry.containerSize.height+1
        } action: { _,nowFits in
            // A transiently tall viewport during layout isn't a scroll to Latest.
            fits=nowFits
            if !nowFits && !tracking,let readingOffset {
                position.scrollTo(y:readingOffset)
            }
        }
        .onChange(of:feed.cards.last?.id) { _,_ in
            if !tracking && (following || fits) {
                if !following {readingOffset=nil}
                withAnimation(Motion.spring){position.scrollTo(edge:.bottom)}
            }
        }
        .overlay(alignment:.bottom) {
            if !following && !fits {
                Button {
                    readingOffset=nil
                    withAnimation(Motion.spring){position.scrollTo(edge:.bottom)}
                } label:{
                    Label(caller == nil ? "Latest":"Jump to Latest",systemImage:"arrow.down").font(.callout.weight(.medium))
                        .padding(.horizontal,12).padding(.vertical,6)
                        .background(.regularMaterial,in:Capsule())
                        .shadow(color:.black.opacity(0.12),radius:3,y:1)
                }
                .buttonStyle(Touch(radius:15)).padding(.bottom,7)
                .help("Return to the latest translation")
                .accessibilityLabel(caller == nil ? "Return to the latest translation":"Jump to Latest")
                .transition(.opacity)
            }
        }
        .animation(Motion.fade,value:following)
    }
}

// Keep both current languages together even in the compact You panel.
private struct SpeechBlock:View {
    let label:String,content:String,hint:String
    let translated:Bool
    @AppStorage("largeType") var large=false
    var body:some View {
        HStack(alignment:.firstTextBaseline,spacing:7) {
            Text(label).font(.caption).foregroundStyle(.secondary)
                .frame(minWidth:42,alignment:.leading)
            Text(verbatim:content.isEmpty ? hint:content)
                .font(.system(size:(translated ? 16:14)+(large ? 3:0),weight:translated ? .medium:.regular))
                .foregroundStyle(content.isEmpty ? Color.secondary:Color.primary.opacity(translated ? 1:0.82))
                .contentTransition(Motion.reduced ? .identity:.opacity)
                .frame(maxWidth:.infinity,alignment:.leading)
        }
        .fixedSize(horizontal:false,vertical:true)
        .textSelection(.enabled).accessibilityElement(children:.combine)
        .accessibilityLabel((translated ? "Translation, ":"Original, ")+label+", "+(content.isEmpty ? hint:content))
    }
}

private struct SpeakerStatus:View {
    let meter:LevelMeter
    let tint:Color
    let line:Line
    let state:String
    @AppStorage("showTiming") private var timing=true
    var body:some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:7) {
                SoundTrace(meter:meter,listening:line.status=="Listening",tint:tint)
                if timing,let ms=line.elapsedMS,!line.translated.isEmpty {
                    Text("\(ms) ms").monospacedDigit().font(.caption2).foregroundStyle(.secondary)
                        .help("Time from speech or text to caption")
                }
                status
            }
            status
            Circle().fill(state=="Listening" ? tint:Color.secondary).frame(width:6,height:6)
                .accessibilityLabel(state).help(state)
        }
    }
    private var status:some View {
        Text(state).font(.callout).foregroundStyle(state=="Listening" ? tint:Color.secondary).fixedSize()
    }
}

private struct YouPanel:View {
    @ObservedObject var session:Session
    let appearance:TranslationAppearance
    @Binding var collapsed:Bool
    let horizontal:Bool
    @ViewState private var readingOffset:CGFloat?

    var body:some View {
        let line=session.lanes["out"] ?? Line()
        let on=session.prefs.outgoing
        let state=session.running ? line.status:on ? "Standby":"Text only"
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:6) {
                Button {collapsed.toggle()} label:{
                    HStack(spacing:7) {
                        Image(systemName:"person.fill").font(.system(size:13))
                            .foregroundStyle(.blue).frame(width:26,height:26).background(Color.blue.opacity(0.13),in:Circle())
                        if !horizontal || !collapsed {Text("You").font(.system(size:16,weight:.semibold)).fixedSize()}
                        Image(systemName:"chevron.right").font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary).rotationEffect(.degrees(collapsed ? 0:90))
                    }.padding(.vertical,1)
                }.buttonStyle(Touch(radius:6))
                .accessibilityLabel(collapsed ? "Expand You":"Collapse You")
                .help(collapsed ? "Expand You":"Collapse You")
                if !horizontal || !collapsed {
                    Spacer(minLength:0)
                    SpeakerStatus(meter:session.micMeter,tint:.blue,line:line,state:state).layoutPriority(-1)
                }
            }
            if !collapsed {
                if appearance == .classic {
                    ScrollView {
                        VStack(alignment:.leading,spacing:6) {
                            if !line.previous.isEmpty {
                                Text(verbatim:line.previous).foregroundStyle(.secondary).font(.callout)
                                    .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                            }
                            SpeechBlock(label:Language.find(session.prefs.from).name,content:line.original,
                                        hint:on ? "Your speech":"Your typed text",translated:false)
                            SpeechBlock(label:Language.find(session.prefs.to).name,content:line.translated,
                                        hint:"Your translation",translated:true)
                        }.padding(.trailing,8)
                    }
                    .defaultScrollAnchor(.bottom,for:.initialOffset)
                    .defaultScrollAnchor(.bottom,for:.sizeChanges).scrollBounceBehavior(.basedOnSize)
                } else if !session.outgoingFeed.cards.isEmpty {
                    CardStack(feed:session.outgoingFeed,readingOffset:$readingOffset)
                } else {
                    Text(on ? "Your speech and translations appear here.":"Your typed captions appear here.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .onChange(of:session.outgoingFeed.cards.first?.id) {_,_ in readingOffset=nil}
    }
}

private struct CallerPanel:View {
    @ObservedObject var session:Session
    let appearance:TranslationAppearance
    @ViewState private var expanded=false

    private var sources:some View {
        Group {
            DevicePicker(session:session,kind:.caller).pickerStyle(.inline)
            Divider()
            Button("Refresh devices"){session.reload()}
        }
    }

    var body:some View {
        let line=session.lanes["in"] ?? Line()
        let on=session.prefs.call != "off"
        let state=session.running ? line.status:on ? "Standby":"Audio off"
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:5) {
                Menu {sources} label:{
                    HStack(spacing:6) {
                        Image(systemName:"headphones").font(.system(size:15,weight:.medium))
                            .foregroundStyle(.teal).frame(width:30,height:30).background(Color.teal.opacity(0.13),in:Circle())
                        Text("Caller").font(.system(size:17,weight:.semibold))
                        Image(systemName:"chevron.down").font(.caption)
                    }.fixedSize()
                }.menuIndicator(.hidden).menuStyle(.button).buttonStyle(Touch(radius:5))
                .help(session.callName).accessibilityLabel("Incoming audio, "+session.callName)
                Spacer(minLength:0)
                SpeakerStatus(meter:session.callerMeter,tint:.teal,line:line,state:state)
                    .layoutPriority(-1)
                ReadingControls()
                Button {expanded=true} label:{
                    Image(systemName:"arrow.up.left.and.arrow.down.right").frame(width:26,height:28)
                }.buttonStyle(Touch(radius:7))
                .help("Open reading view").accessibilityLabel("Open Caller reading view")
            }
            if !session.incomingFeed.cards.isEmpty {
                CallerTranscript(feed:session.incomingFeed,appearance:appearance)
            } else if !on {
                Menu {sources} label:{
                    Label("Choose incoming audio",systemImage:"speaker.wave.2")
                        .font(.system(size:14,weight:.medium)).foregroundStyle(Color.accentColor)
                }.menuStyle(.button).buttonStyle(Touch(radius:6)).help("Choose your calling app to hear the caller")
            } else {
                Text("Caller speech and translations appear here.").foregroundStyle(.secondary).font(.callout)
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .sheet(isPresented:$expanded) {
            CallerReader(feed:session.incomingFeed,display:session.translationAppearance)
                .presentationSizing(.fitted)
        }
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
    @ObservedObject private var display: TranslationAppearanceStore
    let horizontal:Bool

    init(session: Session, horizontal: Bool) {
        self.session = session
        self.horizontal = horizontal
        self.display = session.translationAppearance
    }

    @AppStorage("youCollapsed") private var collapsed=false
    var body:some View {
        let appearance=display.selection
        GeometryReader { geometry in
            let layout=horizontal ? AnyLayout(HStackLayout(alignment:.top,spacing:12)):AnyLayout(VStackLayout(spacing:12))
            let width=collapsed ? 47:max(150,(geometry.size.width-25)*0.25)
            let height=collapsed ? 29:max(99,(geometry.size.height-25)*0.25)
            layout {
                YouPanel(session:session,appearance:appearance,collapsed:$collapsed,horizontal:horizontal)
                    .frame(width:horizontal ? width:nil,height:horizontal ? nil:height)
                Divider()
                CallerPanel(session:session,appearance:appearance)
            }
            .animation(Motion.spring,value:collapsed)
            .animation(Motion.fade,value:appearance)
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

struct ConversationHistory:View {
    @ObservedObject var session:Session
    @ViewState private var following=true
    @ViewState private var position=ScrollPosition(edge:.bottom)

    var body:some View {
        VStack(spacing:12) {
            HStack {
                Text("Conversation history").font(.headline)
                Spacer()
                if !following {
                    Button("Jump to Live") {
                        following=true
                        position.scrollTo(edge:.bottom)
                    }
                }
            }.frame(height:26)
            Divider()
            ScrollView {
                LazyVStack(alignment:.leading,spacing:14) {
                    ForEach(session.history) { row in
                        HistoryRow(row:row)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            .overlay {
                if session.history.isEmpty {Text("No completed phrases yet").foregroundStyle(.secondary)}
            }
            .scrollPosition($position)
            .onScrollPhaseChange { _,phase,context in
                if phase == .interacting || phase == .tracking {following=false}
                if phase == .idle {
                    let geometry=context.geometry
                    following=geometry.visibleRect.maxY >= geometry.contentSize.height-8
                }
            }
            .onScrollGeometryChange(for:CGFloat.self) {$0.contentSize.height} action: { _,_ in
                if following {position.scrollTo(edge:.bottom)}
            }
        }.padding(18).frame(width:430,height:440)
    }
}

private struct HistoryRow:View {
    @ObservedObject var row:SubtitleRecord
    var body:some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(row.side=="in" ? "Caller":"You")
                    .foregroundStyle(row.side=="in" ? Color.teal:Color.blue)
                Text(row.date,format:.dateTime.hour().minute().second())
                    .foregroundStyle(.secondary)
            }.font(.caption.weight(.medium))
            Text(verbatim:row.original).foregroundStyle(.secondary)
            if row.translation.isEmpty {
                Text(row.interrupted ? "Translation interrupted":"…").foregroundStyle(.secondary)
            } else {
                Text(verbatim:row.translation).font(.body.weight(.medium))
            }
        }
        .fixedSize(horizontal:false,vertical:true)
        .textSelection(.enabled)
    }
}
