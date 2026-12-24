import SwiftUI

extension Language {
    var native:String {
        switch id {
        case "zh":return "普通话"
        case "zh-Hant":return "繁體中文"
        case "no":return "Norsk"
        default:
            let lang=Locale(identifier:locale)
            return lang.localizedString(forLanguageCode:id) ?? name
        }
    }
    var searchKey:String {name+" "+native+" "+id+" "+locale+(id=="zh" ? " Chinese 中文 Mandarin Simplified Putonghua":"")}
}
struct LanguageHistory:Codable {
    var recent=[String]()
    var counts=[String:Int]()
    static let key="languageChoices"
    static func load()->Self {
        (try? JSONDecoder().decode(Self.self,from:UserDefaults.standard.data(forKey:key) ?? Data())) ?? Self()
    }
    mutating func mark(_ id:String){
        counts[id,default:0]+=1
        recent=Array(([id]+recent.filter{$0 != id}).prefix(5))
    }
    func save(){if let data=try? JSONEncoder().encode(self){UserDefaults.standard.set(data,forKey:Self.key)}}
    func sections(_ search:String)->[(String,[Language])]{
        let term=search.trimmingCharacters(in:.whitespacesAndNewlines)
        let all=Language.all.sorted{$0.name<$1.name}
        if !term.isEmpty {
            return [("Results",all.filter{$0.searchKey.localizedStandardContains(term)})]
        }
        var seen=Set<String>()
        let top=counts.keys.sorted{a,b in
            let x=counts[a,default:0],y=counts[b,default:0]
            return x==y ? a<b:x>y
        }
        let frequent=Array((top+["en","zh","es","ja","pt","ko"]).filter{seen.insert($0).inserted}.prefix(4))
        let latest=recent.filter{!frequent.contains($0)}.prefix(3)
        // The last selection remains visible in Recents even if it is also frequent.
        let recents=Array(([recent.first].compactMap{$0}+latest.filter{$0 != recent.first}).prefix(3))
        return [("Recent",recents.map(Language.find)),("Frequent",frequent.filter{!recents.contains($0)}.map(Language.find)),
                ("More languages",all.filter{!recents.contains($0.id) && !frequent.contains($0.id)})].filter{!$0.1.isEmpty}
    }
}
extension Session {
    func chooseLanguage(_ value:String,forMe:Bool){
        guard value != (forMe ? prefs.from:prefs.to) else{return}
        var history=LanguageHistory.load()
        history.mark(value);history.save()
        if forMe{prefs.from=value}else{prefs.to=value}
        restart()
    }
}
struct LanguageList:View {
    let selected:String
    let choose:(String)->Void
    @ViewState private var search=""
    @ViewState private var highlight=""
    @FocusState private var focused:Bool
    @Environment(\.dismiss) var dismiss
    @ViewState private var history=LanguageHistory.load()
    func submit(_ id:String){guard !id.isEmpty else{return};dismiss();choose(id)}
    var body:some View {
        let groups=history.sections(search)
        let codes=groups.flatMap{$0.1.map(\.id)}
        VStack(spacing:0) {
            HStack(spacing:8){
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Search languages",text:$search).textFieldStyle(.plain).focused($focused)
                    .onSubmit{submit(codes.contains(highlight) ? highlight:codes.first ?? "")}
                if !search.isEmpty {Tool("Clear search","xmark.circle.fill",size:22){search="";focused=true}}
            }.padding(.horizontal,12).frame(height:35).background(.quaternary.opacity(0.6),in:Capsule()).padding(12)
            Divider()
            ScrollViewReader{reader in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:1){
                        if codes.isEmpty{ContentUnavailableView.search(text:search).frame(height:230)}
                        ForEach(groups,id:\.0){title,rows in
                            Text(title).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal,10).padding(.top,12).padding(.bottom,4)
                            ForEach(rows){lang in
                                Button{submit(lang.id)} label:{
                                    HStack(spacing:8){
                                        Text(lang.name)
                                        Spacer()
                                        if lang.native != lang.name {Text(lang.native).foregroundStyle(.secondary)}
                                        Image(systemName:"checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor).opacity(selected==lang.id ? 1:0)
                                    }.lineLimit(1).padding(.horizontal,10).frame(height:34)
                                    .background(Color.accentColor.opacity(highlight==lang.id ? 0.13:0),in:RoundedRectangle(cornerRadius:9))
                                }.id(lang.id).buttonStyle(Touch(radius:9)).accessibilityAddTraits(selected==lang.id ? .isSelected:[])
                            }
                        }
                    }.padding(.horizontal,8).padding(.bottom,10)
                }
                .onChange(of:search){_,_ in highlight=codes.first ?? "";if let first=codes.first{reader.scrollTo(first,anchor:.top)}}
                .onChange(of:highlight){_,id in reader.scrollTo(id)}
            }
        }.frame(width:326,height:414)
        .onAppear{focused=true}
        .onKeyPress(keys:[.upArrow,.downArrow]){key in
            guard !codes.isEmpty else{return .ignored}
            let i=codes.firstIndex(of:highlight) ?? (key.key == .upArrow ? codes.count:-1)
            highlight=codes[max(0,min(codes.count-1,i+(key.key == .upArrow ? -1:1)))]
            return .handled
        }
    }
}
struct LanguageControl:View {
    @ObservedObject var session:Session
    @Environment(\.colorScheme) var scheme
    let me:Bool
    @ViewState private var open=false
    var body:some View{
        let item=Language.find(me ? session.prefs.from:session.prefs.to)
        let label=me ? "You speak":"Caller speaks"
        Button{open=true}label:{
            VStack(spacing:3){
                Text(label).font(.callout).foregroundStyle(scheme == .dark ? Color(white:0.78):Color(white:0.35))
                HStack(spacing:6){
                    Text(item.name).foregroundStyle(scheme == .dark ? Color.white:Color(white:0.10)).font(.system(size:16,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.72)
                    Image(systemName:"chevron.down").font(.system(size:10,weight:.bold)).foregroundStyle(scheme == .dark ? Color(white:0.8):Color(white:0.38))
                        .rotationEffect(.degrees(open ? 180:0)).animation(Motion.spring,value:open)
                }
            }.padding(.horizontal,5).frame(maxWidth:.infinity,minHeight:50)
            .contentTransition(Motion.reduced ? .identity:.opacity).animation(Motion.fade,value:item.id)
        }.buttonStyle(Touch(radius:25)).help(label+" · "+item.native)
        .accessibilityLabel(label).accessibilityValue(item.name)
        .popover(isPresented:$open,arrowEdge:.bottom){
            LanguageList(selected:item.id){id in open=false;session.chooseLanguage(id,forMe:me)}
        }
    }
}
struct LanguageBar:View {
    @ObservedObject var session:Session
    @ViewState private var turns=0
    var body:some View {
        HStack(spacing:4){
            LanguageControl(session:session,me:true)
            Button{session.swap()}label:{
                Image(systemName:"arrow.left.arrow.right").font(.system(size:16,weight:.semibold))
                    .foregroundStyle(Color.accentColor).rotationEffect(.degrees(Double(turns)*180))
                    .frame(width:36,height:36).background(Color.accentColor.opacity(0.11),in:Circle())
            }.buttonStyle(Touch(radius:18)).help("Swap languages (⇧⌘S)").accessibilityLabel("Swap languages")
            LanguageControl(session:session,me:false)
        }.padding(5).crystal(Capsule())
        .onChange(of:session.prefs.from){old,_ in if old==session.prefs.to{withAnimation(Motion.spring){turns+=1}}}
    }
}
