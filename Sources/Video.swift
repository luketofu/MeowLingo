import AppKit
@preconcurrency import AVFoundation
import VideoToolbox
import SystemExtensions

struct CaptionStyle:Codable,Equatable {
    var family="System"
    var size=39.0
    var ink="#FFFFFF"
    var background="#10121B"
    var opacity=0.78
    var bilingual=true
    var position:String? // nil keeps the original bottom placement
}
extension NSColor {
    convenience init(hex:String) {
        let value=Int(hex.trimmingCharacters(in:CharacterSet(charactersIn:"#")),radix:16) ?? 0xffffff
        self.init(srgbRed:Double(value>>16 & 255)/255,green:Double(value>>8 & 255)/255,blue:Double(value & 255)/255,alpha:1)
    }
    var hex:String {
        let c=usingColorSpace(.sRGB) ?? .white
        return String(format:"#%02X%02X%02X",Int(c.redComponent*255),Int(c.greenComponent*255),Int(c.blueComponent*255))
    }
}

final class Compositor {
    let width=1280,height=720
    private var pool:CVPixelBufferPool?
    private var transfer:VTPixelTransferSession?
    private(set) var overlay:CGImage?
    private var overlayY=38
    private var fading:(image:CGImage?, y:Int, start:Double)?
    static let transitionDuration=0.14
    private var desc:CMVideoFormatDescription?
    private let space=CGColorSpaceCreateDeviceRGB()
    init(useSurface:Bool=true) {
        var attrs:[CFString:Any]=[kCVPixelBufferWidthKey:width,kCVPixelBufferHeightKey:height,
            kCVPixelBufferPixelFormatTypeKey:kCVPixelFormatType_32BGRA]
        if useSurface {
            attrs[kCVPixelBufferIOSurfacePropertiesKey]=[String:Any]()
            attrs[kCVPixelBufferMetalCompatibilityKey]=true
        }
        CVPixelBufferPoolCreate(nil,nil,attrs as CFDictionary,&pool)
        if useSurface {VTPixelTransferSessionCreate(allocator:nil,pixelTransferSessionOut:&transfer)}
        if let transfer {VTSessionSetProperty(transfer,key:kVTPixelTransferPropertyKey_ScalingMode,value:kVTScalingMode_CropSourceToCleanAperture)}
    }
    private func context(_ data:UnsafeMutableRawPointer?,_ w:Int,_ h:Int,_ stride:Int)->CGContext? {
        CGContext(data:data,width:w,height:h,bitsPerComponent:8,bytesPerRow:stride,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }
    // Re-rasterize only when text or style changes, including CJK font fallback.
    func caption(_ original:String,_ translation:String,_ style:CaptionStyle,animated:Bool=false) {
        let prior=overlay, y=overlayY
        rasterize(original,translation,style)
        fading=animated ? (prior,y,clockNow()):nil
    }
    private func rasterize(_ original:String,_ translation:String,_ style:CaptionStyle) {
        overlay=nil
        guard !translation.isEmpty else{return}
        let p=NSMutableParagraphStyle()
        p.alignment = .center;p.lineBreakMode = .byWordWrapping
        let output=NSMutableAttributedString()
        func add(_ text:String,_ size:Double,_ bold:Bool){
            let font=NSFont(name:style.family,size:size) ?? NSFont.systemFont(ofSize:size,weight:bold ? .semibold:.regular)
            output.append(NSAttributedString(string:text,attributes:[.font:font,.foregroundColor:NSColor(hex:style.ink),.paragraphStyle:p]))
        }
        if style.bilingual && !original.isEmpty && original != translation {add(original+"\n",style.size*0.68,false)}
        add(translation,style.size,true)
        let options:NSString.DrawingOptions=[.usesLineFragmentOrigin,.usesFontLeading]
        let maxW=1110
        let bounds=output.boundingRect(with:NSSize(width:maxW,height:2000),options:options)
        if bounds.height>301 && style.size>9 {
            var smaller=style
            smaller.size=max(9,style.size*0.87)
            rasterize(original,translation,smaller)
            return
        }
        let w=min(maxW,Int(ceil(bounds.width))+6)+52
        let h=min(335,Int(ceil(bounds.height))+34)
        guard let ctx=context(nil,w,h,w*4) else{return}
        ctx.setFillColor(NSColor(hex:style.background).withAlphaComponent(style.opacity).cgColor)
        ctx.addPath(CGPath(roundedRect:CGRect(x:0,y:0,width:w,height:h),cornerWidth:19,cornerHeight:19,transform:nil));ctx.fillPath()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:false)
        ctx.clip(to:CGRect(x:20,y:12,width:w-40,height:h-24))
        ctx.setShadow(offset:CGSize(width:0,height:-1),blur:2,color:NSColor.black.cgColor)
        output.draw(with:NSRect(x:26,y:16,width:CGFloat(w-52),height:ceil(bounds.height)+2),options:options)
        NSGraphicsContext.restoreGraphicsState()
        overlay=ctx.makeImage()
        switch style.position {
        case "Top": overlayY=height-h-38
        case "Center": overlayY=(height-h)/2
        default: overlayY=38
        }
    }
    func frame(_ source:CVPixelBuffer,at now:Double=clockNow())->CMSampleBuffer? {
        guard let pool else{return nil}
        var dest:CVPixelBuffer?
        let cap=[kCVPixelBufferPoolAllocationThresholdKey:10] as CFDictionary
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil,pool,cap,&dest)==0,let dest else{return nil}
        let direct=CVPixelBufferGetWidth(source)==width && CVPixelBufferGetHeight(source)==height && CVPixelBufferGetPixelFormatType(source)==kCVPixelFormatType_32BGRA
        if !direct {
            guard let transfer,VTPixelTransferSessionTransferImage(transfer,from:source,to:dest)==0 else{return nil}
        }
        guard CVPixelBufferLockBaseAddress(dest,[])==0 else{return nil}
        let row=CVPixelBufferGetBytesPerRow(dest)
        let ptr=CVPixelBufferGetBaseAddress(dest)!
        if direct {
            guard CVPixelBufferLockBaseAddress(source,.readOnly)==0 else {CVPixelBufferUnlockBaseAddress(dest,[]);return nil}
            let src=CVPixelBufferGetBaseAddress(source)!,stride=CVPixelBufferGetBytesPerRow(source)
            if row==stride {memcpy(ptr,src,row*height)}
            else{for y in 0..<height{memcpy(ptr+y*row,src+y*stride,4*width)}}
            CVPixelBufferUnlockBaseAddress(source,.readOnly)
        }
        if overlay != nil || fading != nil,let ctx=context(ptr,width,height,row){
            func draw(_ image:CGImage,_ y:Int,_ opacity:CGFloat) {
                ctx.setAlpha(opacity)
                ctx.draw(image,in:CGRect(x:(width-image.width)/2,y:y,width:image.width,height:image.height))
            }
            var opacity=1.0
            if let fade=fading {
                let t=min(1,max(0,(now-fade.start)/Self.transitionDuration))
                opacity=t*t*(3-2*t)
                if t>=1 {fading=nil}
                else if let previous=fade.image {draw(previous,fade.y,1-opacity)}
            }
            if let overlay {draw(overlay,overlayY,opacity)}
        }
        CVPixelBufferUnlockBaseAddress(dest,[])
        if desc==nil {CMVideoFormatDescriptionCreateForImageBuffer(allocator:nil,imageBuffer:dest,formatDescriptionOut:&desc)}
        guard let desc else{return nil}
        var timing=CMSampleTimingInfo(duration:CMTime(value:1,timescale:30),presentationTimeStamp:CMClockGetTime(CMClockGetHostTimeClock()),decodeTimeStamp:.invalid)
        var sample:CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator:nil,imageBuffer:dest,formatDescription:desc,sampleTiming:&timing,sampleBufferOut:&sample)
        return sample
    }
}

final class Video:NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let preview=AVSampleBufferDisplayLayer()
    private let queue=DispatchQueue(label:"Luke.camera",qos:.userInitiated)
    private var capture:AVCaptureSession?
    private var shareLayer:AVSampleBufferDisplayLayer?
    func share(_ layer:AVSampleBufferDisplayLayer?) {
        queue.async{[self] in
            shareLayer?.sampleBufferRenderer.flush(removingDisplayedImage:true,completionHandler:nil)
            shareLayer=layer
        }
    }
    private let composer=Compositor(), sink=LukeSink()
    private var enabled=false, connected=false,lastAttempt=0.0,lastFrame=0.0,reported=0.0
    private var total=0,dropped=0,errors=0
    private var firstFrame:Double?
    private var serial=0
    private var activeID=""
    var status:((String,Bool,Bool)->Void)?
    var metrics:((Int,Int,Double?)->Void)?
    private func notify(_ text:String,_ live:Bool,_ virtual:Bool){
        DispatchQueue.main.async{[weak self] in self?.status?(text,live,virtual)}
    }
    func start(id:String,virtual:Bool){
        queue.async{[self] in
            serial+=1
            let key=serial
            enabled=virtual;activeID=id
            AVCaptureDevice.requestAccess(for:.video){[weak self] granted in
                guard let self else{return}
                self.queue.async{
                    guard key==self.serial else{return}
                    guard granted else{self.notify("Allow camera access in System Settings.",false,false);return}
                    self.configure()
                }
            }
        }
    }
    private func configure(){
        let devices=AVCaptureDevice.DiscoverySession(deviceTypes:[.builtInWideAngleCamera,.external,.continuityCamera],mediaType:.video,position:.unspecified).devices.filter{$0.localizedName != "MeowCam"}
        guard let device=devices.first(where:{activeID.isEmpty || $0.uniqueID==activeID}) else{notify("No physical camera available.",false,false);return}
        do {
            let session=AVCaptureSession()
            let input=try AVCaptureDeviceInput(device:device)
            let output=AVCaptureVideoDataOutput()
            guard session.canAddInput(input) else{throw AppError("Camera busy.")}
            session.addInput(input)
            if session.canSetSessionPreset(.hd1280x720){session.sessionPreset = .hd1280x720}
            output.alwaysDiscardsLateVideoFrames=true
            output.videoSettings=[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]
            guard session.canAddOutput(output) else{throw AppError("Camera format unsupported.")}
            session.addOutput(output)
            output.setSampleBufferDelegate(self,queue:queue)
            if device.activeFormat.videoSupportedFrameRateRanges.contains(where:{$0.minFrameRate<=30 && $0.maxFrameRate>=30}){
                try device.lockForConfiguration()
                device.activeVideoMinFrameDuration=CMTime(value:1,timescale:30)
                device.activeVideoMaxFrameDuration=CMTime(value:1,timescale:30)
                device.unlockForConfiguration()
            }
            capture=session;lastAttempt=0;lastFrame=0;reported=clockNow();total=0;errors=0;dropped=0
            NotificationCenter.default.addObserver(self,selector:#selector(interrupted),name:AVCaptureSession.runtimeErrorNotification,object:session)
            NotificationCenter.default.addObserver(self,selector:#selector(interrupted),name:AVCaptureSession.interruptionEndedNotification,object:session)
            session.startRunning()
            notify(session.isRunning ? "Preview active":"Camera unavailable",session.isRunning,false)
        }catch{notify(error.localizedDescription,false,false)}
    }
    @objc private func interrupted(){
        queue.async{[self] in
            guard capture != nil else{return}
            let version=serial;shutdown();notify("Reconnecting camera",false,false)
            queue.asyncAfter(deadline:.now()+1){[self] in if version==serial{configure()}}
        }
    }
    private func shutdown(){
        NotificationCenter.default.removeObserver(self)
        capture?.stopRunning();capture=nil;sink.disconnect();connected=false
        preview.sampleBufferRenderer.flush(removingDisplayedImage:true,completionHandler:nil)
        shareLayer?.sampleBufferRenderer.flush(removingDisplayedImage:true,completionHandler:nil)
        firstFrame=nil
    }
    func stop(){queue.async{[self] in serial+=1;shutdown();composer.caption("","",CaptionStyle());notify("Camera off",false,false)}}
    func caption(_ a:String,_ b:String,_ style:CaptionStyle,since:Double?=nil,animated:Bool=false){
        queue.async{[self] in composer.caption(a,b,style,animated:animated);firstFrame=since}
    }
    func setVirtual(_ value:Bool){queue.async{[self] in enabled=value;lastAttempt=0;if !value{sink.disconnect();connected=false;if capture != nil{notify("Preview active",true,false)}}}}
    func captureOutput(_ output:AVCaptureOutput,didOutput sample:CMSampleBuffer,from connection:AVCaptureConnection){
        guard capture != nil, let buf=sample.imageBuffer else{return}
        let t=clockNow()
        guard t-lastFrame>=0.023 else{return}
        lastFrame=t
        guard let composed=composer.frame(buf) else{dropped+=1;return}
        let renderer=preview.sampleBufferRenderer
        if renderer.requiresFlushToResumeDecoding{renderer.flush()}
        if renderer.isReadyForMoreMediaData {renderer.enqueue(composed)}
        if let mirror=shareLayer?.sampleBufferRenderer {
            if mirror.requiresFlushToResumeDecoding{mirror.flush()}
            if mirror.isReadyForMoreMediaData{mirror.enqueue(composed)}
        }
        if enabled && !connected && t-lastAttempt>2 {
            lastAttempt=t; connected=sink.connect()
            notify(connected ? "MeowCam active":"Preview only · camera extension unavailable",true,connected)
        }
        if connected {
            if sink.push(composed){errors=0}else{dropped+=1;errors+=1}
            if errors>30 {sink.disconnect();connected=false;errors=0;notify("Camera output interrupted",true,false)}
        }
        total+=1
        let elapsed=t-reported
        if elapsed>=1 || firstFrame != nil {
            let fps=elapsed>=1 ? Int((Double(total)/elapsed).rounded()):0
            let lag=firstFrame.map{(clockNow()-$0)*1000}
            firstFrame=nil
            let skips=dropped
            DispatchQueue.main.async{[weak self] in self?.metrics?(fps,skips,lag)}
            if elapsed>=1{reported=t;total=0}
        }
    }
}

final class Activation:NSObject,OSSystemExtensionRequestDelegate {
    var update:((String,Bool)->Void)?
    private var request:OSSystemExtensionRequest?
    func submit(remove:Bool=false) {
        guard Bundle.main.object(forInfoDictionaryKey:"SignedCamera") as? Bool == true else{
            update?("This build needs Apple signing to enable MeowCam. See CAMERA.md.",false);return
        }
        let id="com.luke.LiveTranslator.Camera"
        let r=remove ? OSSystemExtensionRequest.deactivationRequest(forExtensionWithIdentifier:id,queue:.main) : OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier:id,queue:.main)
        request=r;r.delegate=self
        update?("Waiting for macOS",false)
        OSSystemExtensionManager.shared.submitRequest(r)
    }
    func requestNeedsUserApproval(_ request:OSSystemExtensionRequest){update?("Approve MeowCam in System Settings.",false)}
    func request(_ request:OSSystemExtensionRequest,didFinishWithResult result:OSSystemExtensionRequest.Result){
        update?(result == .completed ? "Camera request completed":"Restart your Mac to finish.",result == .completed)
    }
    func request(_ request:OSSystemExtensionRequest,didFailWithError error:Error){update?(error.localizedDescription,false)}
    func request(_ request:OSSystemExtensionRequest,actionForReplacingExtension existing:OSSystemExtensionProperties,withExtension ext:OSSystemExtensionProperties)->OSSystemExtensionRequest.ReplacementAction{.replace}
}
