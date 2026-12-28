import SwiftUI
import AVFoundation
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
        let micSession=Session()
        micSession.prefs.floating=false
        micSession.prefs.outgoing=false
        micSession.prefs.useCamera=false
        micSession.prefs.call="off"
        micSession.running=true
        micSession.relay.onMessage?(["kind":"status","session":"","state":"ready"])
        micSession.prefs.outgoing=true
        let initialToken=micSession.relay.token
        micSession.accept("in",Phrase(text:"Are you there",final:false,audioEnd:nil))
        micSession.accept("out",Phrase(text:"Good morning",final:false,audioEnd:nil))
        let mine=micSession.outgoingFeed.cards[0],theirs=micSession.incomingFeed.cards[0]
        micSession.deviceBinding(.mic).wrappedValue="test-input"
        precondition(micSession.outgoingFeed.cards.first===mine && !mine.final)
        precondition(micSession.prefs.mic=="test-input")
        micSession.microphone.wrappedValue=false
        precondition(micSession.lanes["out"]?.status=="Text only")
        precondition(micSession.running && micSession.prepared && micSession.relay.token==initialToken)
        precondition(micSession.incomingFeed.cards.first===theirs && !theirs.final)
        precondition(mine.final && mine.original=="Good morning")
        micSession.deviceBinding(.mic).wrappedValue=""
        micSession.stop()
        print("PASS microphone selection and mute preserve the translation session, pending speech and caller")
        let replay=Session()
        replay.prefs.floating=false
        replay.running=true
        replay.prepared=true
        func submit(_ side:String,_ text:String) {
            if side=="out" {replay.entry=text;replay.post()}
            else {replay.accept(side,Phrase(text:text,final:true,audioEnd:nil));replay.finishUtterance(side)}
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
        precondition(replay.outgoingSubtitles.visible?.translation=="第一")
        reply("out",2,"第二")
        precondition(replay.outgoingSubtitles.visible?.translation=="第一")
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
            if final {live.finishUtterance("in")}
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
        live.entry="Morning";live.post()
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
        // Replay ten minutes with explicit turn boundaries. Let the first request remain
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
                long.accept("in",Phrase(text:"",final:last,audioEnd:nil,words:speech,rangeStart:speech[0].start))
                if i%18==17 || last {long.finishUtterance("in");speech.removeAll()}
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
        try render("speed-dark",PreferencesView(session:session).background(.background),694,515,.dark)
        try checkPacing(uiDefaults)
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
            if final {session.finishUtterance(side)}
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
        let before=session.incomingFeed.cards.map(ObjectIdentifier.init)
        let reader=CallerReader(feed:session.incomingFeed,display:session.translationAppearance)
        uiDefaults.set("Both",forKey:"callerTranscriptMode")
        uiDefaults.set(20.0,forKey:"callerTranscriptSize")
        uiDefaults.set(true,forKey:"youCollapsed")
        try render("both-collapsed",view.background(Color(white:0.975)),1070,588)
        try render("reader",reader.background(.background),720,540)
        uiDefaults.set("Original",forKey:"callerTranscriptMode")
        try render("reader-original",reader.background(.background),720,540,.dark)
        for key in ["callerTranscriptMode","callerTranscriptSize","youCollapsed"] {
            uiDefaults.removeObject(forKey:key)
        }
        precondition(session.incomingFeed.cards.map(ObjectIdentifier.init)==before)
        precondition(session.running && session.prepared)
        print("PASS collapsed You, reader, larger type and all three Caller modes preserve live records")
        checkCallerContinuity(uiDefaults)
        try checkAppearance(uiDefaults)
        checkReadingPosition(session.incomingFeed)
        checkGrowingParagraph()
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
        session.finishUtterance("in")
        show("in","重庆是一座非常有趣的城市，因为那里有令人惊叹的建筑、美丽的山脉，还有直接穿过居民楼的列车。",
             "Chongqing is a very interesting city because it has incredible architecture, beautiful mountains, and trains that pass directly through residential buildings.")
        uiDefaults.set("Both",forKey:"callerTranscriptMode")
        try render("chongqing",reader.background(.background),720,540)
        uiDefaults.set(26,forKey:"callerTranscriptSize")
        try render("largest",view.background(Color(white:0.125)),825,637,.dark)
        try render("expanded",Workspace(session:session,expanded:.constant(true)).background(Color(white:0.975)),950,560)
    }

    @MainActor static func checkPacing(_ store:UserDefaults) throws {
        let live=Session(appearanceDefaults:store)
        let presentation=live.outgoingSubtitles
        precondition(presentation.speed == ReadingPace.balanced)
        live.prefs.timeout=1
        live.prefs.floating=false
        live.running=true
        live.prepared=true
        let token=live.relay.token
        func reply(_ n:Int,_ text:String) {
            live.relay.onMessage?(["session":"","side":"out","kind":"caption","n":n,"text":text])
        }
        func waitFor(_ condition:()->Bool) {
            let until=clockNow()+3.5
            while !condition() && clockNow()<until {
                RunLoop.current.run(until:Date(timeIntervalSinceNow:0.02))
            }
            precondition(condition(),"Presenter missed its wake-up")
        }
        presentation.setSpeed(0.137)
        live.entry="First";live.post()
        live.entry="Second";live.post()
        live.entry="Third";live.post()
        reply(1,"一");reply(1,"重复");reply(2,"二");reply(3,"三")
        precondition(live.history.map(\.translation)==["一","二","三"])
        precondition(presentation.visible?.translation=="一" && live.lanes["out"]?.seq==3)
        precondition(SubtitlePresenter(defaults:store).speed==0.137)
        live.translationAppearance.select(.classic)
        live.translationAppearance.select(.floatingCards)
        presentation.setSpeed(1)
        precondition(live.running && live.prepared && live.relay.token==token && presentation.visible?.translation=="一")
        waitFor {presentation.visible?.translation=="二"}
        waitFor {presentation.visible?.translation=="三"}
        waitFor {presentation.visible==nil}
        precondition(live.history.map(\.translation)==["一","二","三"])
        print("PASS real timer delivers three delayed finals once in order, active slider and appearance changes preserve jobs")
        func pcm(_ value:Float, _ tenths:Int) {
            let format=AVAudioFormat(standardFormatWithSampleRate:16000,channels:1)!
            let audio=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:1600)!
            audio.frameLength=1600
            for i in 0..<1600 {audio.floatChannelData![0][i]=value}
            for _ in 0..<tenths {live.micMeter.observe(audio)}
        }
        let words=SpeechWord(text:"Good morning",start:0,end:0.65).tokens
        live.accept("out",Phrase(text:"Good morning",final:true,audioEnd:nil,words:words))
        reply(4,"早上好")
        precondition(presentation.visible==nil && live.history.count==3)
        pcm(0.1,7)
        pcm(0,13)
        waitFor {live.history.count==4 && presentation.visible?.translation=="早上好"}
        precondition(live.lanes["out"]?.seq==4 && presentation.visible?.final==true)
        precondition(presentation.pauseDuration==1.2)
        func recognition(_ text:String, _ t:Double) {
            let range=SpeechWord(text:text,start:t,end:t+1)
            live.accept("out",Phrase(text:text,final:true,audioEnd:nil,words:range.tokens,rangeStart:t))
        }
        pcm(0.1,10)
        recognition("I don't know",2)
        pcm(0,8)
        RunLoop.current.run(until:Date(timeIntervalSinceNow:0.18))
        precondition(live.history.count==4)
        pcm(0.1,8)
        recognition("if this is working or not,",3.8)
        recognition("but my name is look.",4.8)
        recognition("but my name is Luke.",4.8)
        let sentence="I don't know if this is working or not, but my name is Luke."
        precondition(live.lanes["out"]?.original==sentence && live.outgoingFeed.cards.count==5)
        presentation.setPause(3.0)
        presentation.setSpeed(0.34)
        pcm(0.1,12)
        pcm(0,15)
        RunLoop.current.run(until:Date(timeIntervalSinceNow:0.35))
        precondition(live.history.count==4)
        presentation.setPause(1.19)
        waitFor {live.history.count==5}
        reply(5,"我不知道")
        reply(6,"我不知道这是否有效，但我叫卢克。")
        reply(5,"错误")
        waitFor {presentation.visible?.id==live.history.last?.id}
        precondition(live.history.last?.original==sentence && live.history.last?.complete==true)
        precondition(presentation.visible?.original==sentence && presentation.visible?.translation=="我不知道这是否有效，但我叫卢克。")
        print("PASS silence-only commit, hesitation, ASR corrections, late Chrome prefix, both sliders and exact Luke caption")
        presentation.setPause(2.37)
        presentation.setSpeed(1)
        pcm(0.1,10)
        recognition("Thank you.",7.4)
        live.finishUtterance()
        reply(7,"谢谢。")
        precondition(live.history.last?.translation=="谢谢。")
        live.stop()
        precondition(presentation.visible==nil && live.history.count==6)
        live.swap()
        live.prepareFeeds(keepingConversation:true)
        precondition(presentation.speed==1 && SubtitlePresenter(defaults:store).speed==1)
        precondition(SubtitlePresenter(defaults:store).pauseDuration==2.4)
        presentation.restoreDefaults()
        let restored=SubtitlePresenter(defaults:store)
        precondition(restored.speed==0.5 && restored.pauseDuration==1.2)
        print("PASS natural pause promotes an existing partial, stop clears video, speed persists through swap and reset")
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
        let host=NSHostingView(rootView:CardStack(feed:feed,readingOffset:bookmark,caller:CallerFormat(mode:.both,size:18,cards:true)))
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
    @MainActor static func checkGrowingParagraph() {
        for follow in [false,true] {
            let feed=TranslationFeed()
            let paragraph=SubtitleRecord(id:1,side:"in",original:String(repeating:"Today we took the train to Chongqing. ",count:24),date:Date())
            feed.append(paragraph)
            var offset:CGFloat?=follow ? nil:72
            var y:CGFloat = -1
            var gap:CGFloat = -1
            let binding=Binding<CGFloat?>(get:{offset},set:{offset=$0})
            let view=CardStack(feed:feed,readingOffset:binding,caller:CallerFormat(mode:.original,size:18,cards:false))
                .onScrollGeometryChange(for:CGPoint.self) { g in
                    CGPoint(x:g.visibleRect.minY,y:g.contentSize.height-g.visibleRect.maxY)
                } action: { _,p in y=p.x;gap=p.y }
            let host=NSHostingView(rootView:view)
            host.sizingOptions=[]
            let window=NSWindow(contentRect:NSRect(x:0,y:0,width:360,height:236),
                                styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false
            window.contentView=host
            defer {window.close()}
            func settle() {
                host.layoutSubtreeIfNeeded()
                RunLoop.current.run(until:Date(timeIntervalSinceNow:0.39))
            }
            settle()
            let saved=y
            paragraph.revise(paragraph.original+String(repeating:"The mountains are beautiful. ",count:30),final:false)
            settle()
            print("Reading position",follow,saved,y,gap)
            precondition(follow ? (y>saved && abs(gap)<2):(abs(saved-72)<2 && abs(y-saved)<2))
            paragraph.revise(paragraph.original,final:true)
            feed.append(SubtitleRecord(id:2,side:"in",original:"Another sentence.",date:Date()))
            settle()
            precondition(follow ? abs(gap)<2:abs(y-saved)<2)
        }
        print("PASS auto-follow and pinned scroll position during paragraph growth and new turns")
    }
    @MainActor static func checkCallerContinuity(_ store:UserDefaults) {
        let english="Chongqing is a very interesting city because it has incredible architecture, beautiful mountains, and trains that pass directly through residential buildings."
        let mandarin="重庆是一座非常有趣的城市，因为那里有令人惊叹的建筑、美丽的山脉，还有直接穿过居民楼的列车。"
        for seconds in [10,30,60,300] {
            for chinese in [false,true] {
                let live=Session(appearanceDefaults:store)
                live.prefs.floating=false
                live.prefs.from=chinese ? "en":"zh"
                live.prefs.to=chinese ? "zh":"en"
                live.running=true;live.prepared=true
                live.outgoingSubtitles.setPause(1.2)
                func pcm(_ value:Float,_ tenths:Int) {
                    let format=AVAudioFormat(standardFormatWithSampleRate:16000,channels:1)!
                    let audio=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:1600)!
                    audio.frameLength=1600
                    for i in 0..<1600 {audio.floatChannelData![0][i]=value}
                    for _ in 0..<tenths {live.callerMeter.observe(audio)}
                }
                func reply(_ n:Int,_ text:String) {
                    live.relay.onMessage?(["session":"","kind":"caption","side":"in","n":n,"text":text])
                }
                let pieces=chinese ? ["重庆是一座非常有趣的城市，","因为那里有","令人惊叹的建筑、","美丽的山脉，","还有直接穿过居民楼的列车。"]:
                    ["Chongqing is","a very interesting city","because it has incredible architecture,","beautiful mountains,","and trains that pass directly through residential buildings."]
                let count=seconds/10
                let expected=Array(repeating:chinese ? mandarin:english,count:count).joined(separator:chinese ? "":" ")
                let translated=Array(repeating:chinese ? english:mandarin,count:count).joined(separator:chinese ? " ":"")
                live.accept("out",Phrase(text:"Independent microphone",final:false,audioEnd:nil))
                for i in 0..<(seconds/2) {
                    let text=pieces[i%pieces.count],start=Double(i*2)
                    pcm(0.12,12);pcm(0,8)
                    for final in [false,true] {
                        let value=final ? text:String(text.dropLast())
                        let words=SpeechWord(text:value,start:start,end:start+2).tokens
                        live.accept("in",Phrase(text:value,final:final,audioEnd:nil,words:words,rangeStart:start))
                    }
                    precondition(live.history.isEmpty && live.incomingFeed.cards.count==1)
                }
                let record=live.incomingFeed.cards[0]
                precondition(record.original==expected && live.lanes["in"]?.seq==1)
                reply(1,"prefix")
                precondition(record.translation=="prefix")
                RunLoop.current.run(until:Date(timeIntervalSinceNow:0.11))
                precondition(live.history.isEmpty)
                pcm(0.12,2);pcm(0,13)
                RunLoop.current.run(until:Date(timeIntervalSinceNow:0.14))
                precondition(live.history.count==1 && live.history[0] === record && record.final)
                reply(2,translated);reply(1,"stale");reply(2,"duplicate")
                precondition(record.complete && record.translation==translated && record.original==expected)
                precondition(live.outgoingSubtitles.visible==nil && !live.outgoingFeed.cards[0].final)
                precondition(live.callerSubtitles.visible != nil)
                live.stop()
                precondition(live.history.map(\.side)==["out","in"] && live.history[1] === record)
                print("PASS Caller",chinese ? "zh-en":"en-zh",seconds,"seconds, single turn, corrected ranges, PCM silence, delayed responses and independent You")
            }
        }
    }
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
            if final {live.finishUtterance(side)}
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
        live.callerSubtitles.clear()
        live.outgoingSubtitles.setSpeed(1)
        precondition(live.callerSubtitles.speed==1)
        send("in","后天。");send("out","On Friday.")
        RunLoop.current.run(until:Date(timeIntervalSinceNow:1.1))
        precondition(live.callerSubtitles.visible==nil)
        precondition(live.lanes["in"]?.seq==4 && live.lanes["out"]?.seq==4)
        display.select(.classic)
        reply("in",4,"The day after tomorrow.");reply("out",4,"星期五。")
        for side in ["in","out"] {
            let line=live.lanes[side]!
            precondition(line.original==line.translatedSource && !line.translated.isEmpty)
        }
        precondition(live.callerSubtitles.visible?.translation=="The day after tomorrow.")
        RunLoop.current.run(until:Date(timeIntervalSinceNow:2))
        precondition(live.callerSubtitles.visible==nil)
        precondition(live.lanes["in"]?.translated=="The day after tomorrow." &&
                     live.lanes["out"]?.translated=="星期五。" && live.history.allSatisfy(\.complete))
        live.stop()
        live.stop()
        precondition(live.history.count==6 && display.selection == .classic)
        print("PASS overlay timeouts preserve late captions on both sides, duplicate stop keeps history and selection")
    }
}
