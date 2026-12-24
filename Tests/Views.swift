import SwiftUI
import AppKit

// Offscreen checks only. No device capture, Chrome session or live call.
@main struct ViewCheck {
    @MainActor static func main() throws {
        setbuf(stdout,nil)
        let _=NSApplication.shared
        let path=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        NSImage(contentsOfFile:"Packaging/MeowLingoMark.png")?.setName("MeowLingoMark")
        NSApp.applicationIconImage=NSImage(contentsOfFile:"Packaging/MeowLingo.icns")
        let session=Session()
        session.prefs=Settings()
        func render<V:View>(_ name:String,_ view:V,_ width:CGFloat,_ height:CGFloat,_ theme:ColorScheme = .light)throws{
            let host=NSHostingView(rootView:view.environment(\.colorScheme,theme).frame(width:width,height:height))
            host.appearance=NSAppearance(named:theme == .dark ? .darkAqua:.aqua)
            host.sizingOptions=[]
            host.frame=NSRect(x:0,y:0,width:width,height:height)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.1))
            host.layoutSubtreeIfNeeded()
            let r=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:r)
            try r.representation(using:.png,properties:[:])!.write(to:path.appendingPathComponent(name+".png"))
            precondition(r.pixelsWide>=Int(width) && r.pixelsHigh>=Int(height))
            print("Rendered",name)
        }
        var history=LanguageHistory()
        for id in ["fr","pt","zh","zh","en","en","en"]{history.mark(id)}
        let all=history.sections("").flatMap{$0.1.map(\.id)}
        precondition(Set(all)==Set(Language.all.map(\.id)) && Set(all).count==all.count)
        precondition(history.recent.first=="en" && history.counts["zh"]==2)
        precondition(history.sections("中文").first!.1.contains(where:{$0.id=="zh"}))
        precondition(history.sections("español").first!.1.first?.id=="es")
        precondition(history.sections("unknown language").first!.1.isEmpty)
        precondition(PreferencePage.allCases.count==9)
        for symbol in PreferencePage.allCases.map(\.icon)+["macwindow.on.rectangle","arrow.up.backward.and.arrow.down.forward.square","arrow.down.right.and.arrow.up.left","captions.bubble","textformat.size"] {
            precondition(NSImage(systemSymbolName:symbol,accessibilityDescription:nil) != nil,"Missing symbol "+symbol)
        }
        session.swap()
        precondition(session.prefs.from=="zh" && session.prefs.to=="en")
        session.swap()
        precondition(session.prefs.from=="en" && session.prefs.to=="zh")
        session.setSource("com.google.Chrome")
        session.incoming.wrappedValue=false
        precondition(session.prefs.call=="off")
        session.incoming.wrappedValue=true
        precondition(session.prefs.call=="com.google.Chrome")
        session.setSource("off")
        print("PASS language coverage, recency, frequency, native search, settings, symbols, swap and source restoration")
        let view=Workspace(session:session,expanded:.constant(false))
        try render("light",view.background(Color(white:0.975)),1070,588)
        try render("dark",view.background(Color(white:0.125)),1070,588,.dark)
        try render("narrow",view.background(Color(white:0.975)),600,668)
        try render("picker",LanguageList(selected:"zh",choose:{_ in}).background(.background),326,414)
        session.section = .about
        try render("about",PreferencesView(session:session).background(.background),750,572)
        try render("about-dark",PreferencesView(session:session).background(.background),750,572,.dark)
        try render("welcome",Welcome(introduced:.constant(false)).background(.background),465,520)
        session.section = .subtitles
        try render("preferences",PreferencesView(session:session).background(.background),750,572)
        session.prefs.call="com.google.Chrome"
        session.lanes["out"]=Line(original:"I’ll be in Shanghai next Friday.",translated:"下周五我会在上海。",status:"Listening",elapsedMS:37)
        session.lanes["in"]=Line(original:"太好了！我们一起去吃火锅吧。",translated:"Great! Let’s have hot pot together.",status:"Listening",elapsedMS:44)
        try render("conversation",view.background(Color(white:0.975)),1070,588)
        UserDefaults.standard.set(true,forKey:"largeType")
        defer{UserDefaults.standard.removeObject(forKey:"largeType")}
        session.lanes["out"]?.translated=String(repeating:"今天我们去哪里吃饭呢？",count:9)
        try render("large",view.background(Color(white:0.975)),825,637)
        try render("expanded",Workspace(session:session,expanded:.constant(true)).background(Color(white:0.975)),950,560)
    }
}
