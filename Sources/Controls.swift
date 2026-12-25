import SwiftUI

enum Motion {
    static var reduced:Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || UserDefaults.standard.bool(forKey:"lessMotion")
    }
    static var spring:Animation? { reduced ? nil:.spring(duration:0.26,bounce:0.12) }
    static var fade:Animation? { reduced ? nil:.easeInOut(duration:0.16) }
    @MainActor static func apply(_ name:String,animate:Bool){
        let preferred:NSAppearance? = name=="System" ? nil:NSAppearance(named:name=="Dark" ? .darkAqua:.aqua)
        guard NSApp.appearance?.name != preferred?.name else{return}
        if animate && !reduced {
            for window in NSApp.windows where window.isVisible && window.level == .normal {
                guard let layer=window.contentView?.layer else{continue}
                let change=CATransition()
                change.type = .fade; change.duration=0.18
                layer.add(change,forKey:"theme")
            }
        }
        NSApp.appearance=preferred
    }
}
struct Touch:ButtonStyle {
    @Environment(\.isEnabled) var enabled
    var radius:CGFloat=12
    func makeBody(configuration:Configuration)->some View {
        configuration.label.modifier(PressFeedback(enabled:enabled,pressed:configuration.isPressed,radius:radius))
    }
}
private struct PressFeedback:ViewModifier {
    let enabled:Bool,pressed:Bool,radius:CGFloat
    @ViewState private var hovering=false
    func body(content:Content)->some View {
        content
            .contentShape(RoundedRectangle(cornerRadius:radius))
            .background(.primary.opacity(enabled ? (pressed ? 0.15:hovering ? 0.075:0):0),in:RoundedRectangle(cornerRadius:radius))
            .scaleEffect(pressed && !Motion.reduced ? 0.955:1)
            .opacity(enabled ? 1:0.42)
            .onHover{hovering=$0}
            .animation(Motion.spring,value:pressed)
            .animation(Motion.fade,value:hovering)
    }
}
struct Crystal<S:InsettableShape>:ViewModifier {
    let shape:S
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceTransparency) var opaque
    @Environment(\.colorSchemeContrast) var contrast
    @ViewBuilder func body(content:Content)->some View{
        if opaque || contrast == .increased {
            content.background(scheme == .dark ? Color(white:0.19):Color.white,in:shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.42),lineWidth:1).allowsHitTesting(false))
        } else if #available(macOS 26.0,*) {
            content.background(scheme == .dark ? Color.black.opacity(0.32):Color.white.opacity(0.38),in:shape)
                .glassEffect(.regular,in:shape)
                .overlay(shape.strokeBorder(scheme == .dark ? Color.white.opacity(0.18):Color.black.opacity(0.09),lineWidth:0.7).allowsHitTesting(false))
        } else {content.background(.regularMaterial,in:shape)}
    }
}
extension View {
    func crystal<S:InsettableShape>(_ shape:S)->some View{modifier(Crystal(shape:shape))}
}
struct Tool:View {
    @Environment(\.colorScheme) private var scheme
    let name:String,icon:String
    var active=false
    var size:CGFloat=32
    let perform:()->Void
    init(_ name:String,_ icon:String,active:Bool=false,size:CGFloat=32,perform:@escaping ()->Void) {
        self.name=name;self.icon=icon;self.active=active;self.size=size;self.perform=perform
    }
    var body:some View {
        Button(action:perform){
            Image(systemName:icon).font(.system(size:15,weight:.medium))
                .contentTransition(Motion.reduced ? .identity:.symbolEffect(.replace))
                .foregroundStyle(active ? Color.accentColor:scheme == .dark ? Color.white:Color(white:0.12))
                .frame(width:size,height:size)
        }.buttonStyle(Touch(radius:size/2)).help(name).accessibilityLabel(name)
    }
}
extension Session {
    func runOrStop(){running ? stop():start()}
    func post(){
        guard prepared,!entry.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
        accept("out",Phrase(text:entry,final:true,audioEnd:nil));entry=""
    }
    func setSource(_ id:String) {
        guard prefs.call != id else{return}
        if id != "off" {UserDefaults.standard.set(id,forKey:"lastIncoming")}
        else if prefs.call != "off" {UserDefaults.standard.set(prefs.call,forKey:"lastIncoming")}
        cancelCheck();prefs.call=id;restart()
    }
    var incoming:Binding<Bool> {
        Binding(get:{self.prefs.call != "off"},set:{on in
            self.setSource(on ? (UserDefaults.standard.string(forKey:"lastIncoming") ?? "com.google.Chrome"):"off")
        })
    }
    var microphone:Binding<Bool> {
        Binding(get:{self.prefs.outgoing},set:{value in
            guard value != self.prefs.outgoing else{return}
            self.prefs.outgoing=value;self.restart()
        })
    }
    var cameraEnabled:Binding<Bool>{
        Binding(get:{self.prefs.useCamera},set:{on in
            guard on != self.prefs.useCamera else{return}
            self.prefs.useCamera=on;self.refreshCamera()
        })
    }
    private func refreshCamera(){
        guard running,prepared else{return}
        video.stop()
        if prefs.useCamera {
            video.start(id:prefs.camera,virtual:prefs.virtual)
            render("out")
        } else {shareWindow.close()}
    }
    func deviceBinding(_ kind:DeviceKind)->Binding<String> {
        switch kind {
        case .camera:return Binding(get:{self.prefs.camera},set:{id in
            guard id != self.prefs.camera else{return}
            self.prefs.camera=id
            if self.prefs.useCamera{self.refreshCamera()}
        })
        case .mic:return Binding(get:{self.prefs.mic},set:{id in
            guard id != self.prefs.mic else{return}
            self.prefs.mic=id
            if self.prefs.outgoing{self.restart()}
        })
        case .caller:return Binding(get:{self.prefs.call},set:{self.setSource($0)})
        }
    }
    var placement:Binding<String>{
        Binding(get:{self.prefs.style.position ?? "Bottom"},set:{self.prefs.style.position=$0})
    }
    var hasCameraSigning:Bool {Bundle.main.object(forInfoDictionaryKey:"SignedCamera") as? Bool == true}
}
enum DeviceKind:String,CaseIterable {
    case mic="Microphone",camera="Camera",caller="Incoming audio"
    var symbols:(String,String) {
        switch self {
        case .mic:return ("mic.fill","mic.slash.fill")
        case .camera:return ("video.fill","video.slash.fill")
        case .caller:return ("headphones","speaker.slash.fill")
        }
    }
    @MainActor func toggle(_ s:Session)->Binding<Bool>{
        switch self{case .mic:s.microphone;case .camera:s.cameraEnabled;case .caller:s.incoming}
    }
}
struct DevicePicker:View {
    @ObservedObject var session:Session
    let kind:DeviceKind
    var body:some View {
        let devices=kind == .caller ? session.apps:kind == .camera ? session.cameras:session.inputs
        let value=session.deviceBinding(kind)
        Picker(kind.rawValue,selection:value){
            if kind == .caller {
                Text("Off").tag("off")
                Text("All system audio").tag("")
            }else{Text("System default").tag("")}
            if !["","off"].contains(value.wrappedValue),!devices.contains(where:{$0.id==value.wrappedValue}){
                Text("Unavailable").tag(value.wrappedValue)
            }
            if !devices.isEmpty{Divider()}
            ForEach(devices){Text($0.name).tag($0.id)}
        }.help("Select "+kind.rawValue.lowercased())
    }
}
struct DeviceControl:View {
    @ObservedObject var session:Session
    let kind:DeviceKind
    var body:some View {
        let toggle=kind.toggle(session)
        let on=toggle.wrappedValue
        let title=(on ? "Turn off ":"Turn on ")+kind.rawValue.lowercased()
        HStack(spacing:0){
            Tool(title,on ? kind.symbols.0:kind.symbols.1,size:34){toggle.wrappedValue.toggle()}
                .opacity(on ? 1:0.72)
                .accessibilityValue(on ? "On":"Off")
            Menu {
                DevicePicker(session:session,kind:kind).pickerStyle(.inline)
                Divider()
                Button("Refresh devices"){session.reload()}
            }label:{Image(systemName:"chevron.down").font(.system(size:10,weight:.bold)).foregroundStyle(.white.opacity(0.85)).frame(width:20,height:30).contentShape(Rectangle())}
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(Touch(radius:9))
            .accessibilityLabel("Choose "+kind.rawValue.lowercased()).help("Choose "+kind.rawValue.lowercased())
        }
    }
}
struct PositionPicker:View{
    @ObservedObject var session:Session
    var body:some View {
        Picker("Caption position",selection:session.placement){
            ForEach(["Top","Center","Bottom"],id:\.self){Text($0)}
        }.help("Position of subtitles in your video")
    }
}

// Select the SwiftUI property wrapper on SDKs that also expose a State macro.
// This keeps command line builds independent of Xcode macro plugins.
typealias ViewState<Value> = SwiftUI.State<Value>
