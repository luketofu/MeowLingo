import SwiftUI
import AVFoundation

final class DisplayView:NSView {
    let display:AVSampleBufferDisplayLayer
    init(_ layer:AVSampleBufferDisplayLayer) {
        display=layer;super.init(frame:.zero);wantsLayer=true
        display.videoGravity = .resizeAspect
        self.layer?.addSublayer(display)
    }
    required init?(coder:NSCoder){nil}
    override func layout(){super.layout();CATransaction.begin();CATransaction.setDisableActions(true);display.frame=bounds;CATransaction.commit()}
}
struct CameraView:NSViewRepresentable {
    var display:AVSampleBufferDisplayLayer
    func makeNSView(context:Context)->DisplayView{DisplayView(display)}
    func updateNSView(_ view:DisplayView,context:Context){}
}
// A clean, manually shareable window for calls that support window sharing.
// It receives the same rendered frames, never the incoming transcript or controls.
@MainActor final class ShareWindow:NSObject,NSWindowDelegate {
    private var window:NSWindow?
    private weak var video:Video?
    func show(_ video:Video){
        if let window {window.makeKeyAndOrderFront(nil);return}
        self.video=video
        let w=NSWindow(contentRect:NSRect(x:0,y:0,width:896,height:504),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        w.title="MeowLingo · Captioned Video";w.isReleasedWhenClosed=false;w.delegate=self
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.backgroundColor = .black;w.contentAspectRatio=NSSize(width:16,height:9);w.contentMinSize=NSSize(width:320,height:180)
        let layer=AVSampleBufferDisplayLayer()
        w.contentView=DisplayView(layer)
        video.share(layer)
        w.center();w.makeKeyAndOrderFront(nil);window=w
    }
    func fullScreen(_ video:Video){
        show(video)
        guard let window,!window.styleMask.contains(.fullScreen) else{return}
        window.toggleFullScreen(nil)
    }
    func windowWillClose(_ notification:Notification){video?.share(nil);window=nil}
    func close(){window?.close()}
}

private final class PanelHandle:NSView {
    var resize=false
    private var point=NSPoint.zero,initial=NSRect.zero
    override var acceptsFirstResponder:Bool{false}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func mouseDown(with event:NSEvent){
        guard let window else{return}
        if !resize {window.performDrag(with:event);return}
        point=NSEvent.mouseLocation;initial=window.frame
    }
    override func mouseDragged(with event:NSEvent){
        guard resize,let window else{return}
        let next=NSEvent.mouseLocation
        let width=max(window.minSize.width,initial.width+next.x-point.x)
        let height=max(window.minSize.height,initial.height+point.y-next.y)
        window.setFrame(NSRect(x:initial.minX,y:initial.maxY-height,width:width,height:height),display:true)
    }
}
private struct Handle:NSViewRepresentable {
    var resize=false
    func makeNSView(context:Context)->PanelHandle{let h=PanelHandle();h.resize=resize;return h}
    func updateNSView(_ view:PanelHandle,context:Context){}
}
struct IncomingControls:View {
    @AppStorage("incomingText") var mode="Follow video"
    @AppStorage("incomingScale") var scale=1.0
    @AppStorage("incomingOpacity") var opacity = -1.0
    let style:CaptionStyle
    var body:some View {
        Picker("Show",selection:$mode){
            ForEach(["Follow video","Both","Original","Translation"],id:\.self){Text($0)}
        }
        Slider(value:$scale,in:0.6...2,step:0.05){Text("Text size · \(Int((scale*100).rounded()))%")}.help("Scale floating subtitles independently")
        Slider(value:Binding(get:{opacity<0 ? style.opacity:opacity},set:{opacity=$0}),in:0...1,step:0.01){
            Text("Opacity · \(Int(((opacity<0 ? style.opacity:opacity)*100).rounded()))%")
        }.help("Floating subtitle background")
        Button("Match video style"){mode="Follow video";scale=1;opacity = -1}
    }
}
private final class CaptionPanel:NSPanel {
    override var canBecomeKey:Bool{true}
}
@MainActor private final class IncomingText:ObservableObject {
    struct Caption{let source:String,target:String,style:CaptionStyle}
    @Published var value=Caption(source:"",target:"",style:CaptionStyle())
}
private struct FloatingContent:View {
    @ObservedObject var data:IncomingText
    @Environment(\.accessibilityReduceTransparency) var solid
    @Environment(\.accessibilityVoiceOverEnabled) var spoken
    @AppStorage("incomingText") var mode="Follow video"
    @AppStorage("incomingScale") var scale=1.0
    @AppStorage("incomingOpacity") var alpha = -1.0
    @ViewState private var hover=false; @ViewState private var editing=false
    private func font(_ family:String,_ size:CGFloat)->Font{family=="System" ? .system(size:size):.custom(family,size:size)}
    var body:some View{
        let text=data.value
        let s=text.style
        let both=(mode=="Both" || (mode=="Follow video" && s.bilingual)) && text.source != text.target
        let size=CGFloat(s.size)*0.72*scale
        let visible=hover || editing || spoken
        ZStack{
            RoundedRectangle(cornerRadius:20).fill(Color(nsColor:NSColor(hex:s.background)).opacity(solid ? 1:alpha<0 ? s.opacity:alpha))
            VStack(spacing:4){
                if both {Text(text.source).font(font(s.family,size*0.70)).opacity(0.87).lineLimit(2)}
                Text(mode=="Original" ? text.source:text.target).font(font(s.family,size)).fontWeight(.semibold).lineLimit(4).layoutPriority(1)
            }.minimumScaleFactor(0.5).multilineTextAlignment(.center).truncationMode(.head)
                .foregroundStyle(Color(nsColor:NSColor(hex:s.ink))).shadow(color:.black.opacity(0.65),radius:2,y:1)
                .padding(.horizontal,26).padding(.vertical,10)
                .contentTransition(Motion.reduced ? .identity:.opacity)
                .animation(Motion.reduced ? nil:.easeOut(duration:0.10),value:text.target)
                .allowsHitTesting(false)
            Handle().accessibilityHidden(true)
        }
        .overlay(alignment:.topTrailing){
            Tool("Floating subtitle controls","textformat.size",size:31){editing=true}
                .crystal(Circle()).opacity(visible ? 1:0).padding(6)
                .popover(isPresented:$editing){
                    VStack(alignment:.leading,spacing:12){
                        Text("Floating subtitles").font(.headline)
                        IncomingControls(style:s)
                    }.padding(18).frame(width:302)
                }
        }
        .overlay(alignment:.bottomTrailing){
            Image(systemName:"arrow.down.right").font(.caption.bold()).foregroundStyle(.white).shadow(radius:2)
                .opacity(visible ? 0.85:0).frame(width:26,height:26).overlay(Handle(resize:true)).help("Drag to resize")
        }
        .onHover{hover=$0}.animation(Motion.fade,value:visible)
        .accessibilityElement(children:.contain)
    }
}
@MainActor final class Floating {
    private let panel:NSPanel
    private let data=IncomingText()
    init(){
        panel=CaptionPanel(contentRect:NSRect(x:0,y:0,width:660,height:118),styleMask:[.nonactivatingPanel,.resizable,.borderless],backing:.buffered,defer:false)
        panel.level = .floating;panel.isOpaque=false;panel.backgroundColor = .clear
        panel.hasShadow=false;panel.isMovableByWindowBackground=false;panel.hidesOnDeactivate=false
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.minSize=NSSize(width:265,height:78)
        panel.acceptsMouseMovedEvents=true
        if let screen=NSScreen.main?.visibleFrame {panel.setFrameOrigin(NSPoint(x:screen.midX-330,y:screen.minY+82))}
        panel.setFrameAutosaveName("IncomingSubtitles")
    }
    func present(_ source:String,_ target:String,_ style:CaptionStyle){
        data.value = .init(source:source,target:target,style:style)
        if panel.contentView as? NSHostingView<FloatingContent> == nil {
            let view=NSHostingView(rootView:FloatingContent(data:data));view.sizingOptions=[]
            panel.contentView=view
        }
        if !panel.isVisible{panel.orderFrontRegardless()}
    }
    func hide(){
        panel.orderOut(nil)
        panel.contentView=nil
        data.value = .init(source:"",target:"",style:CaptionStyle())
    }
}
