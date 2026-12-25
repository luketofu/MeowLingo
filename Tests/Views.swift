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
        // Inject bridge replies without opening devices or a network listener.
        let replay=Session()
        replay.prefs.floating=false
        replay.running=true
        replay.prepared=true
        func submit(_ side:String,_ text:String) {
            replay.accept(side,Phrase(text:text,final:true,audioEnd:nil))
        }
        func reply(_ side:String,_ revision:Int,_ text:String) {
            replay.relay.onMessage?(["session":"","side":side,"kind":"caption","n":revision,"text":text])
        }
        submit("out","first")
        submit("in","你好")
        submit("out","second")
        reply("in",1,"hello")
        reply("out",1,"第一")
        reply("out",1,"stale")
        precondition(replay.lanes["out"]?.previous=="第一" && replay.lanes["out"]?.translated=="")
        reply("out",2,"第二")
        precondition(replay.history.map(\.translation)==["第一","hello","第二"])
        precondition(replay.lanes["out"]?.translated=="第二")
        replay.stop()
        precondition(replay.history.count==3)
        print("PASS delayed finals, speaker order, stale responses and history after stop")
        // Partial updates keep their identity, even when speech continues before
        // Chrome replies. No recording or translation service is used in this replay.
        let live=Session()
        live.prefs.floating=false
        live.running=true;live.prepared=true
        func recognize(_ text:String,_ final:Bool=false,at start:Double=0) {
            let words=SpeechWord(text:text,start:start,end:start+1.3).tokens
            live.accept("in",Phrase(text:text,final:final,audioEnd:nil,words:words,rangeStart:start))
        }
        func deliver(_ n:Int,_ text:String) {
            live.relay.onMessage?(["session":"","side":"in","kind":"caption","n":n,"text":text])
        }
        recognize("I like")
        let first=live.incomingFeed.cards[0]
        let start=first.date
        recognize("I like coffee")
        deliver(1,"我喜欢")
        precondition(!first.final && first.original=="I like coffee" && first.translation=="我喜欢")
        live.accept("out",Phrase(text:"Morning",final:true,audioEnd:nil))
        recognize("I like coffee.",true)
        precondition(live.incomingFeed.cards.count==1 && first.final && first.date==start)
        precondition(live.history.map(\.side)==["in","out"])
        recognize("Next",at:1.4)
        recognize("Next sentence.",true,at:1.4)
        recognize("Last phrase",at:3)
        deliver(2,"我喜欢咖啡。")
        deliver(2,"duplicate")
        deliver(3,"下一句。")
        let newest=live.incomingFeed.cards.last!
        precondition(live.incomingFeed.cards.map(\.translation)==["我喜欢咖啡。","下一句。",""])
        precondition(!newest.final && newest.original=="Last phrase")
        recognize("Another phrase.",true,at:3)
        deliver(4,"wrong hypothesis")
        precondition(newest.translation.isEmpty)
        deliver(5,"另一个短语。")
        precondition(newest.final && newest.translation=="另一个短语。")
        precondition(live.incomingFeed.cards.allSatisfy{$0.complete})
        live.stop()
        print("PASS live prefixes, independent feeds, stable timestamps, revisions and delayed answers")
        // Replay ten minutes without silence. Let the first request remain
        // pending while 100+ cards accumulate, then drain with tagged replies.
        let long=Session()
        long.prefs.floating=false
        long.running=true;long.prepared=true
        var speech=[SpeechWord]()
        let total=2400
        for i in 0..<total {
            speech.append(SpeechWord(text:" word\(i)",start:Double(i)*0.25,end:Double(i+1)*0.25))
            let last=i==total-1
            if i%3==2 {
                long.accept("in",Phrase(text:"",final:last,audioEnd:nil,words:speech,rangeStart:0))
                if i==32 {precondition(long.incomingFeed.cards.count>1 && long.history.first!.final)}
            }
        }
        let backlog=long.incomingFeed.cards
        precondition(backlog.count>100 && backlog.count==long.history.count && long.lanes["in"]?.seq==1)
        precondition(backlog.map(\.original).joined(separator:" ")==(0..<total).map{"word\($0)"}.joined(separator:" "))
        func respond(_ n:Int,_ text:String) {
            long.relay.onMessage?(["session":"","kind":"caption","side":"in","n":n,"text":text])
        }
        respond(1,"partial")
        for (index,record) in backlog.enumerated() {
            let n=index+2
            precondition(long.lanes["in"]?.seq==n)
            respond(n,"translation \(index)")
            respond(n,"duplicate")
            precondition(record.final && record.complete && record.translation=="translation \(index)")
            precondition(long.history[index] === record)
        }
        precondition(long.lanes["in"]?.translated==backlog.last?.translation)
        long.stop()
        print("PASS ten-minute session replay, \(total) words, \(backlog.count) translated cards and delayed/duplicate replies")

        let retry=Session()
        retry.prefs.floating=false
        retry.prepareFeeds(keepingConversation:false)
        retry.running=true;retry.prepared=true
        func post(_ value:String) {retry.entry=value;retry.post()}
        func answer(_ text:String) {
            retry.relay.onMessage?(["session":"","kind":"caption","side":"out",
                "n":retry.lanes["out"]!.seq,"text":text])
        }
        post("First");answer("一")
        post("Second")
        let interrupted=retry.history.last!
        retry.relay.onFailure?("Offline")
        precondition(!retry.running && interrupted.interrupted)
        retry.prepareFeeds(keepingConversation:false)
        retry.running=true;retry.prepared=true
        post("Third")
        answer("二");answer("三")
        precondition(retry.history.map(\.translation)==["一","二","三"] && !interrupted.interrupted)
        post("Empty result");post("Next")
        answer("");answer("下一句")
        precondition(retry.history[3].interrupted && retry.history[4].complete)
        retry.stop()
        retry.prepareFeeds(keepingConversation:false)
        precondition(retry.outgoingFeed.cards.isEmpty && retry.history.isEmpty)
        print("PASS a lost connection resumes the pending card, empty replies cannot block later cards, fresh sessions reset")

        let suite="MeowLingo.AppearanceTests."+UUID().uuidString
        let uiDefaults=UserDefaults(suiteName:suite)!
        defer {uiDefaults.removePersistentDomain(forName:suite)}
        let session=Session(appearanceDefaults:uiDefaults)
        session.prefs=Settings()
        func render<V:View>(_ name:String,_ view:V,_ width:CGFloat,_ height:CGFloat,_ theme:ColorScheme = .light)throws{
            let host=NSHostingView(rootView:view.defaultAppStorage(uiDefaults).environment(\.colorScheme,theme).frame(width:width,height:height))
            host.appearance=NSAppearance(named:theme == .dark ? .darkAqua:.aqua)
            host.sizingOptions=[]
            host.frame=NSRect(x:0,y:0,width:width,height:height)
            // A window gives SwiftUI real scroll geometry, including the initial
            // bottom anchor. Never show this fixture or activate the test app.
            let window=NSWindow(contentRect:host.bounds,styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false
            window.contentView=host
            defer {window.close()}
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
        session.section = .audio
        session.captureID=CaptureIdentity.inspect()
        precondition(Set(CallTarget.known.keys).isSubset(of:Set(session.apps.map(\.id))))
        try render("audio",PreferencesView(session:session).background(.background),750,572)
        session.section = .subtitles
        try render("preferences",PreferencesView(session:session).background(.background),750,572)
        session.section = .appearance
        try render("appearance",PreferencesView(session:session).background(.background),750,572)
        session.translationAppearance.select(.classic)
        try render("appearance-dark",PreferencesView(session:session).background(.background),694,515,.dark)
        session.translationAppearance.select(.floatingCards)
        session.prefs.call="com.google.Chrome"
        session.prefs.floating=false
        session.running=true;session.prepared=true
        session.lanes["in"]?.status="Listening"
        func show(_ side:String,_ original:String,_ translation:String,final:Bool=true) {
            let phrase=Phrase(text:original,final:final,audioEnd:nil)
            session.accept(side,phrase)
            let n=session.lanes[side]!.seq
            session.relay.onMessage?(["session":"","side":side,"kind":"caption","n":n,"text":translation])
        }
        show("in","对啊，太久没见了。","It’s been so long since we last met.")
        show("in","你最近工作怎么样？","How’s work been recently?")
        show("in","我知道有一家特别好吃的。","I know a really good place.")
        show("in","你有时间吗？","Do you have time?")
        show("in","我们等下去吃火锅吧？","Shall we go eat hot pot later?",final:false)
        try render("caller",view.background(Color(white:0.975)),1070,665)
        try render("caller-dark",view.background(Color(white:0.125)),1070,665,.dark)
        session.lanes["out"]?.status="Listening"
        show("out","I’ll be in Shanghai next Friday.","下周五我会在上海。")
        show("out","How about seven?","七点怎么样？",final:false)
        try render("conversation",view.background(Color(white:0.975)),1070,588)
        try render("conversation-dark",view.background(Color(white:0.125)),1070,588,.dark)
        try render("conversation-small",view.background(Color(white:0.975)),601,670)
        try checkAppearance(uiDefaults)
        checkReadingPosition(session.incomingFeed)
        checkLifecycle(uiDefaults)
        session.translationAppearance.select(.classic)
        try render("classic",view.background(Color(white:0.975)),1070,588)
        try render("classic-dark",view.background(Color(white:0.125)),1070,588,.dark)
        try render("classic-small",view.background(Color(white:0.975)),601,670)
        uiDefaults.set(true,forKey:"largeType")
        try render("classic-large",view.background(Color(white:0.975)),825,637)
        session.translationAppearance.select(.floatingCards)
        show("out","How about seven?","七点怎么样？")
        show("out","Where shall we eat tonight?",String(repeating:"今天我们去哪里吃饭呢？",count:9))
        try render("large",view.background(Color(white:0.975)),825,637)
        try render("expanded",Workspace(session:session,expanded:.constant(true)).background(Color(white:0.975)),950,560)
    }

    @MainActor static func checkLifecycle(_ store:UserDefaults) {
        weak var previous:Session?
        weak var oldDisplay:TranslationAppearanceStore?
        autoreleasepool {
            let session=Session(appearanceDefaults:store)
            previous=session
            oldDisplay=session.translationAppearance
            session.video.metrics?(30,0,12)
            var changes=0
            let observer=session.objectWillChange.sink { changes+=1 }
            for _ in 0..<100 { session.video.metrics?(30,0,12) }
            precondition(changes==0)
            session.video.metrics?(29,0,12)
            precondition(changes==1 && session.fps==29)
            observer.cancel()
            session.running=true
            let words=SpeechWord(text:"Keep this phrase",start:0,end:1).tokens
            session.accept("out",Phrase(text:"Keep this phrase",final:false,audioEnd:nil,words:words))
            session.stop()
            precondition(session.history.count==1 && session.history.first?.final==true)
        }
        RunLoop.current.run(until:Date(timeIntervalSinceNow:0.1))
        precondition(previous==nil && oldDisplay==nil)
        print("PASS unchanged frame metrics stay quiet, stopped session and appearance store are released")
    }

    @MainActor static func checkReadingPosition(_ feed:TranslationFeed) {
        var offset:CGFloat?=48
        let bookmark=Binding<CGFloat?>(get:{offset},set:{offset=$0})
        let host=NSHostingView(rootView:CardStack(feed:feed,readingOffset:bookmark))
        host.sizingOptions=[]
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:365,height:170),
                            styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        window.contentView=host
        defer {window.close()}
        // During a transition the list can briefly fit before the final layout.
        for height:CGFloat in [170,800,170] {
            window.setContentSize(NSSize(width:365,height:height))
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.1))
        }
        precondition(offset==48,"A temporary layout change discarded the reader's position")
        print("PASS temporary layout changes preserve the reader's position")
    }

    // Keep one live view mounted across preference changes and bridge replies.
    @MainActor static func checkAppearance(_ store:UserDefaults) throws {
        let key=TranslationAppearance.key
        store.removeObject(forKey:key)
        let live=Session(appearanceDefaults:store)
        let display=live.translationAppearance
        precondition(display.selection == .floatingCards)
        live.prefs.floating=false
        live.prefs.call="com.google.Chrome"
        live.running=true;live.prepared=true
        live.entry="Unsent caption"
        let token=live.relay.token
        let prefs=live.prefs
        func send(_ side:String,_ text:String,final:Bool=true) {
            live.accept(side,Phrase(text:text,final:final,audioEnd:nil))
        }
        func reply(_ side:String,_ n:Int,_ text:String) {
            live.relay.onMessage?(["session":"","kind":"caption","side":side,"n":n,"text":text])
        }
        send("in","你好。");reply("in",1,"Hello.")
        send("out","What time?");reply("out",1,"几点？")
        send("out","Tomorrow",final:false)
        send("in","明天",final:false)
        let prior=live.history.map(ObjectIdentifier.init)
        let incoming=live.incomingFeed.cards.last!,outgoing=live.outgoingFeed.cards.last!
        let host=NSHostingView(rootView:Conversation(session:live,horizontal:false)
            .frame(width:367,height:474).defaultAppStorage(store))
        host.sizingOptions=[]
        host.frame=NSRect(x:0,y:0,width:367,height:474)
        let window=NSWindow(contentRect:host.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        window.contentView=host
        defer {window.close();live.stop()}
        let picker=NSHostingView(rootView:TranslationAppearancePicker(store:display)
            .frame(width:500,height:200))
        picker.sizingOptions=[]
        picker.frame=NSRect(x:0,y:0,width:500,height:200)
        let settings=NSWindow(contentRect:picker.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        settings.isReleasedWhenClosed=false
        settings.contentView=picker
        defer {settings.close()}
        func frame(_ host:NSView)->Data {
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.35))
            host.layoutSubtreeIfNeeded()
            let image=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:image)
            return image.representation(using:.png,properties:[:])!
        }
        precondition(store.object(forKey:key)==nil)
        let initial=frame(host)
        let cardsPicker=frame(picker)
        display.select(.classic)
        let classic=frame(host)
        let classicPicker=frame(picker)
        precondition(cardsPicker != classicPicker && TranslationAppearanceStore(defaults:store).selection == .classic)
        precondition(initial != classic && live.history.map(ObjectIdentifier.init)==prior)
        precondition(live.lanes["in"]?.seq==2 && live.lanes["out"]?.seq==2)
        reply("in",2,"Tomorrow");reply("out",2,"明天")
        precondition(incoming.translation=="Tomorrow" && outgoing.translation=="明天")
        send("out","Tomorrow at seven.");send("in","明天七点。")
        let pending=frame(host)
        display.select(.floatingCards)
        precondition(frame(host) != pending && frame(picker) == cardsPicker)
        var publications=0
        let subscription=live.objectWillChange.sink { publications+=1 }
        for iteration in 0..<100 {
            let mode:TranslationAppearance=iteration.isMultiple(of:2) ? .classic:.floatingCards
            display.select(mode)
            display.select(mode)
            precondition(display.selection==mode && TranslationAppearanceStore(defaults:store).selection==mode)
        }
        subscription.cancel()
        precondition(publications==0 && live.lanes["out"]?.seq==3 && live.lanes["in"]?.seq==3)
        print("PASS selector and conversation redraw both ways, 100 switches persist without session updates")
        reply("out",3,"明天七点。");reply("in",3,"Tomorrow at seven.")
        precondition(live.running && live.prepared && live.relay.token==token && live.prefs==prefs)
        precondition(live.entry=="Unsent caption" && live.history.prefix(2).map(ObjectIdentifier.init)==prior)
        precondition(live.history.count==4 && incoming === live.incomingFeed.cards.last &&
                     outgoing === live.outgoingFeed.cards.last && live.history.allSatisfy(\.complete))
        precondition(incoming.translation=="Tomorrow at seven." && outgoing.translation=="明天七点。")
        print("PASS live appearance changes preserve both pending translations, card identities, history, draft and session")
        live.prefs.timeout=1
        send("in","后天。");send("out","On Friday.")
        live.expireOverlays(at:clockNow()+2)
        for side in ["in","out"] {
            precondition(live.lanes[side]?.overlayExpired==true && live.lanes[side]?.seq==4)
        }
        display.select(.classic)
        reply("in",4,"The day after tomorrow.");reply("out",4,"星期五。")
        for side in ["in","out"] {
            let line=live.lanes[side]!
            precondition(!line.overlayExpired && line.original==line.translatedSource && !line.translated.isEmpty)
        }
        live.expireOverlays(at:clockNow()+2)
        precondition(live.lanes["in"]?.translated=="The day after tomorrow." &&
                     live.lanes["out"]?.translated=="星期五。" && live.history.allSatisfy(\.complete))
        live.stop()
        live.stop()
        precondition(live.history.count==6 && display.selection == .classic)
        print("PASS overlay timeouts preserve late captions on both sides, duplicate stop keeps history and selection")
    }
}
