import AppKit
import Network
typealias Packet = [String:Any]

struct HTTP {
    let path:String
    let body:Data
    static func parse(_ bytes:Data,port:Int,token:String) throws -> HTTP? {
        guard bytes.count < 65536 else {throw AppError("Oversize request")}
        guard let split = bytes.range(of:Data("\r\n\r\n".utf8)) else {return nil}
        let lines=String(decoding:bytes[..<split.lowerBound],as:UTF8.self).components(separatedBy:"\r\n")
        let line=lines[0].components(separatedBy:" ")
        var h=[String:String]()
        for field in lines.dropFirst() {
            let kv=field.split(separator:":",maxSplits:1)
            if kv.count==2 {h[kv[0].lowercased()]=kv[1].trimmingCharacters(in:.whitespaces)}
        }
        let host="127.0.0.1:\(port)"
        guard line.count==3,h["host"]==host,h["transfer-encoding"]==nil else {throw AppError("Host")}
        if line[0]=="GET",["/","/queue.js","/engine.js","/meowlingo.png"].contains(line[1]) {return HTTP(path:line[1],body:Data())}
        guard line[0]=="POST",["/report","/poll"].contains(line[1]),h["origin"]=="http://"+host,
              h["x-luke"]==token,h["content-type"]=="application/json",let count=Int(h["content-length"] ?? ""),count>=0,count<60000 else {throw AppError("Request")}
        let tail=bytes[split.upperBound...]
        guard tail.count>=count else{return nil}
        return HTTP(path:line[1],body:Data(tail.prefix(count)))
    }
}

struct AppError:LocalizedError {
    var errorDescription:String?
    init(_ message:String){errorDescription=message}
}

final class Bridge {
    // All mutable state lives on the main queue. Only text enters this bridge.
    #if SPEECH_REPLAY
    let port=48735 // Keep integration tests independent of the installed app.
    #else
    let port=48734
    #endif
    private(set) var token=UUID().uuidString
    private var listener:NWListener?
    private var waiting:NWConnection?
    private var pollTimer:Timer?
    private var config:Packet?
    private var pending=[String:Packet]()
    private var connections=[ObjectIdentifier:NWConnection]()
    private var last=Date.distantPast
    var onMessage:((Packet)->Void)?
    var onFailure:((String)->Void)?
    var online:Bool {Date().timeIntervalSince(last)<12}
    func run(_ packet:Packet) {
        config=packet;pending.removeAll()
        if listener != nil {
            if online {flush([packet])} else {open()}
            return
        }
        do {
            let p=NWParameters.tcp
            p.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:NWEndpoint.Port(rawValue:UInt16(port))!)
            let server=try NWListener(using:p)
            listener=server
            server.stateUpdateHandler={ [weak self] state in
                guard let self else{return}
                switch state {
                case .ready:self.open()
                case .failed(let e),.waiting(let e):
                    self.onFailure?("Chrome connection: "+e.localizedDescription)
                    self.listener?.cancel();self.listener=nil
                default:break
                }
            }
            server.newConnectionHandler={ [weak self] c in self?.accept(c) }
            server.start(queue:.main)
        } catch {onFailure?(error.localizedDescription)}
    }
    func open(){
        // A listener can become ready after Stop. Never launch a helper for an idle window.
        guard config != nil else {return}
        guard let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.google.Chrome") else {onFailure?("Install Google Chrome first.");return}
        token=UUID().uuidString;last=Date.distantPast
        flush([["kind":"stop"]])
        let page=URL(string:"http://127.0.0.1:\(port)/#"+token)!
        // Chrome owns the model. MeowLingo owns the foreground conversation window.
        let options=NSWorkspace.OpenConfiguration()
        options.activates=false
        let openingToken=token
        NSWorkspace.shared.open([page],withApplicationAt:url,configuration:options){ [weak self] _,err in
            if let err {DispatchQueue.main.async{
                guard let self,self.token==openingToken,self.config != nil else{return}
                self.onFailure?(err.localizedDescription)
            }}
        }
    }
    func stop(){
        config=nil;pending.removeAll();flush([["kind":"stop"]])
    }
    func send(_ p:Packet) {
        pending[p["side"] as! String]=p
        if waiting != nil {drain()}
    }
    private func drain(){
        let list=Array(pending.values);pending.removeAll();flush(list)
    }
    private func flush(_ commands:[Packet]) {
        guard let c=waiting else{return}
        waiting=nil;pollTimer?.invalidate()
        reply(c,(try? JSONSerialization.data(withJSONObject:commands)) ?? Data("[]".utf8))
    }
    private func accept(_ c:NWConnection){
        guard connections.count<24 else {c.cancel();return}
        connections[ObjectIdentifier(c)]=c
        c.stateUpdateHandler={ [weak self,weak c] state in
            guard let self,let c else{return}
            switch state {
            case .failed,.cancelled:
                self.connections.removeValue(forKey:ObjectIdentifier(c))
                if self.waiting === c {self.waiting=nil}
            default:break
            }
        }
        c.start(queue:.main)
        DispatchQueue.main.asyncAfter(deadline:.now()+12){ [weak c] in c?.cancel() }
        read(c,Data())
    }
    private func read(_ c:NWConnection,_ previous:Data) {
        c.receive(minimumIncompleteLength:1,maximumLength:65536){ [weak self] bytes,_,done,err in
            guard let self,let bytes,err==nil else{c.cancel();return}
            let all=previous+bytes
            do {
                guard let req=try HTTP.parse(all,port:self.port,token:self.token) else{
                    if done{c.cancel()}else{self.read(c,all)};return
                }
                if req.path=="/report" || req.path=="/poll" {
                    guard let obj=try JSONSerialization.jsonObject(with:req.body) as? Packet else{throw AppError("JSON")}
                    self.last=Date()
                    if req.path=="/report"{self.reply(c,Data("{}".utf8));self.onMessage?(obj);return}
                    self.flush([]);self.waiting=c
                    if let setup=self.config, (obj["session"] as? String) != (setup["session"] as? String) {self.flush([setup])}
                    else if self.config==nil, (obj["session"] as? String) != "" {self.flush([["kind":"stop"]])}
                    else if !self.pending.isEmpty {self.drain()}
                    else {self.pollTimer=Timer.scheduledTimer(withTimeInterval:4,repeats:false){[weak self] _ in self?.flush([])}}
                } else {
                    let file=req.path=="/" ? "index.html":String(req.path.dropFirst())
                    let data=try Data(contentsOf:Bundle.main.resourceURL!.appendingPathComponent("Bridge/"+file))
                    self.reply(c,data,mime:file=="meowlingo.png" ? "image/png":file.hasSuffix(".js") ? "text/javascript":"text/html")
                }
            } catch {self.reply(c,Data(),status:"403 Forbidden")}
        }
    }
    private func reply(_ c:NWConnection,_ payload:Data,mime:String="application/json",status:String="200 OK"){
        let hdr="HTTP/1.1 \(status)\r\nContent-Type: \(mime); charset=utf-8\r\nContent-Length: \(payload.count)\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Security-Policy: default-src 'self'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'\r\nReferrer-Policy: no-referrer\r\n\r\n"
        c.send(content:Data(hdr.utf8)+payload,completion:.contentProcessed{ _ in c.cancel() })
    }
}
