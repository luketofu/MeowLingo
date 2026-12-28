
import SwiftUI

struct Connection:View {
    @ObservedObject var session:Session
    var body:some View{
        HStack(spacing:6){
            if session.running && !session.prepared {ProgressView().controlSize(.small)}
            else{Circle().fill(session.prepared ? Color.green:Color.secondary.opacity(0.65)).frame(width:7,height:7)}
            Text(session.prepared ? "Live":session.running ? session.chrome:"Standby")
                .font(.callout.weight(.medium)).lineLimit(1).foregroundStyle(.secondary)
        }.frame(maxWidth:154,alignment:.trailing).help(session.chrome)
    }
}
struct Workspace:View {
    @ObservedObject var session:Session
    @Binding var expanded:Bool
    @AppStorage("largeType") var large=false
    var body:some View{
        GeometryReader { geo in
            let narrow=geo.size.width<806
            let minH:CGFloat=narrow ? (large ? 706:670):(large ? 620:578)
            let height=max(minH,geo.size.height)
            let previewWidth=narrow ? geo.size.width-40:max(388,geo.size.width-max(324,geo.size.width*0.347)-90)
            let stageHeight=narrow ? max(274,height-(large ? 425:386)):height-132
            let content=panel(total:geo.size,narrow:narrow,height:height,previewWidth:previewWidth,stageHeight:stageHeight)
            ScrollView(.vertical){content}.scrollBounceBehavior(.basedOnSize)
        }
    }
    @ViewBuilder func panel(total:CGSize,narrow:Bool,height:CGFloat,previewWidth:CGFloat,stageHeight:CGFloat)->some View {
                let layout=narrow ? AnyLayout(VStackLayout(spacing:18)):AnyLayout(HStackLayout(spacing:24))
                layout {
                    VStack(spacing:20){
                        CameraStage(session:session,expanded:$expanded)
                            .frame(maxWidth:.infinity)
                            .frame(height:expanded ? max(275,total.height-28):stageHeight)
                        if !expanded {
                            LanguageBar(session:session).frame(maxWidth:555).padding(.horizontal,8)
                        }
                    }.frame(width:expanded ? total.width-28:previewWidth)
                    if !expanded {
                        if !narrow{Divider()}
                        VStack(spacing:narrow ? 16:18){
                            Conversation(session:session,horizontal:narrow)
                            let actions=narrow ? AnyLayout(HStackLayout(spacing:14)):AnyLayout(VStackLayout(spacing:11))
                            actions {
                                Compose(session:session)
                                StartControl(session:session).frame(maxWidth:narrow ? 223:.infinity)
                            }
                        }.padding(.vertical,narrow ? 0:6).frame(maxWidth:.infinity)
                    }
                }.padding(.horizontal,expanded ? 14:20)
                .padding(.top,expanded ? 14:16).padding(.bottom,expanded ? 14:23)
                .frame(width:total.width,height:expanded ? total.height:height)

    }
}
struct Studio:View {
    @ObservedObject var session:Session
    @AppStorage("introduced") private var introduced=false
    @ViewState private var expanded=false
    @ViewState private var showHistory=false
    @Environment(\.openSettings) var settings
    @Environment(\.colorScheme) var scheme
    var body:some View{
        VStack(spacing:0){
            if !session.notice.isEmpty {
                HStack(spacing:9){
                    Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange)
                    Text(session.notice).textSelection(.enabled)
                    Spacer()
                    if session.running && !session.prepared{Button("Reopen Chrome"){session.reconnect()}}
                    if session.hasMicrophoneNotice {
                        Button("Audio settings"){session.section = .audio;settings()}
                        Button("Retry"){session.retryMicrophone()}.disabled(!session.prepared || !session.prefs.outgoing)
                    } else if session.hasCallerNotice {
                        Button("Audio settings"){session.section = .audio;settings()}
                        Button("Retry"){session.retryCaller()}.disabled(!session.prepared)
                    }
                    Tool("Dismiss","xmark"){session.notice=""}
                }.padding(.horizontal,12).padding(.vertical,5).background(.orange.opacity(0.10),in:RoundedRectangle(cornerRadius:12)).padding(.horizontal,18)
            }
            Workspace(session:session,expanded:$expanded)
        }
        .background(scheme == .light ? Color(red:0.975,green:0.976,blue:0.982):Color(red:0.122,green:0.125,blue:0.137))
        .frame(minWidth:575,minHeight:495)
        .toolbar{
            ToolbarItem(placement:.automatic){
                Connection(session:session)
            }.sharedBackgroundVisibility(.hidden)
            ToolbarItemGroup(placement:.primaryAction){
                Button {showHistory.toggle()} label: {
                    Label("Conversation history",systemImage:"clock.arrow.circlepath")
                }
                .help("Conversation history")
                .popover(isPresented:$showHistory) {ConversationHistory(session:session)}
                Button{session.prefs.floating.toggle()}label:{
                    Label("Floating subtitles",systemImage:session.prefs.floating ? "captions.bubble.fill":"captions.bubble")
                        .foregroundStyle(session.prefs.floating ? Color.accentColor:Color.primary)
                        .contentTransition(Motion.reduced ? .identity:.symbolEffect(.replace))
                }.help(session.prefs.floating ? "Hide floating subtitles":"Show floating subtitles")
                    .accessibilityValue(session.prefs.floating ? "On":"Off")
                Button{settings()} label:{Label("Settings",systemImage:"gearshape")}.help("Settings (⌘,)")
            }
            if expanded {
                ToolbarItem(placement:.primaryAction){
                    Button{session.runOrStop()}label:{
                        Label(session.running ? "Stop translation":"Start translation",systemImage:session.running ? "stop.fill":"waveform")
                    }.tint(session.running ? .red:.blue).keyboardShortcut(.return,modifiers:.command)
                }
            }
        }
        .onAppear{if !introduced{session.welcome=true}}
        .sheet(isPresented:$session.welcome){Welcome(introduced:$introduced)}
        .onExitCommand{if expanded{withAnimation(Motion.spring){expanded=false}}}
    }
}
struct Welcome:View{
    @Binding var introduced:Bool
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        VStack(spacing:18){
            Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:82,height:82)
            VStack(spacing:4){
                Text("MeowLingo").font(.system(size:26,weight:.bold))
                Text("Speak freely. Understand everyone.").foregroundStyle(.secondary)
            }
            VStack(alignment:.leading,spacing:19){
                entry("globe","Choose your languages","Select what you speak and what your caller speaks. Use the headphones menu to choose the calling app.")
                entry("waveform","Start translation","Chrome runs the translation engine in a companion tab. Leave it open and approve language packs if prompted. Allow only the devices you choose.")
                entry("macwindow.on.rectangle","Share your video","Open the clean video window and share only that window in your call. Caller subtitles stay on your Mac.")
            }.padding(.vertical,6).fixedSize(horizontal:false,vertical:true)
            Button("Continue"){introduced=true;dismiss()}.keyboardShortcut(.defaultAction).controlSize(.large).buttonStyle(.borderedProminent).tint(.blue)
            Text("Made by Luke.").foregroundStyle(.secondary)
        }.padding(30).frame(width:465)
    }
    func entry(_ icon:String,_ title:String,_ text:String)->some View{
        HStack(alignment:.top,spacing:14){
            Image(systemName:icon).foregroundStyle(.blue).font(.title2).frame(width:28)
            VStack(alignment:.leading,spacing:4){
                Text(title).fontWeight(.semibold)
                Text(text).foregroundStyle(.secondary)
            }
        }
    }
}
#if !UI_CHECK
@main struct MeowLingo:App {
    @StateObject private var session=Session()
    var body:some Scene {
        Window("MeowLingo",id:"studio"){
            Studio(session:session)
                .onDisappear{session.stop()}
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)){_ in session.stop()}
        }.defaultSize(width:1070,height:598)
        .onChange(of:session.prefs.theme,initial:true){old,new in Motion.apply(new,animate:old != new)}
        .commands{
            CommandMenu("Conversation"){
                Button("Finish utterance"){session.finishUtterance()}
                    .keyboardShortcut(.return,modifiers:[.command,.shift])
                    .disabled(!session.running || session.outgoingFeed.cards.last?.final != false)
                Button("Swap languages"){session.swap()}.keyboardShortcut("s",modifiers:[.command,.shift])
                Toggle("Floating subtitles",isOn:$session.prefs.floating).keyboardShortcut("f",modifiers:[.command,.shift])
                Divider()
                Button("Open clean video window"){session.shareWindow.show(session.video)}.disabled(!session.cameraOn)
                Button("Full-screen video"){session.shareWindow.fullScreen(session.video)}.disabled(!session.cameraOn)
            }
        }
        SwiftUI.Settings {PreferencesView(session:session)}
        MenuBarExtra("MeowLingo",systemImage:session.running ? "waveform.circle.fill":"waveform.circle"){
            Tray(session:session)
        }
    }
}
#endif
struct Tray:View {
    @ObservedObject var session:Session
    @Environment(\.openWindow) var openWindow
    @Environment(\.openSettings) var settings
    var body:some View {
        Button("Open MeowLingo"){openWindow(id:"studio");NSApp.activate()}
        Button(session.running ? "Stop translation":"Start translation"){openWindow(id:"studio");session.runOrStop()}
        Divider()
        Button("Swap languages"){session.swap()}
        Toggle("Microphone",isOn:session.microphone)
        Toggle("Incoming audio",isOn:session.incoming)
        Menu("Audio source"){DevicePicker(session:session,kind:.caller).pickerStyle(.inline)}
        Toggle("Floating subtitles",isOn:$session.prefs.floating)
        Divider()
        Button("Settings…"){NSApp.activate();settings()}
        Button("Quit MeowLingo"){session.stop();NSApp.terminate(nil)}
    }
}
