import AVFoundation
import os

// One read-only meter per speech lane. The UI polls a single value, never audio.
// The analyzer has already received the buffer when this observer is called.
final class LevelMeter: @unchecked Sendable {
    private struct Peak { var level=0.0, time=0.0, voiced=0.0 }
    private let peak=OSAllocatedUnfairLock(initialState:Peak())
    func observe(_ pcm:AVAudioPCMBuffer) {
        let n=Int(pcm.frameLength)
        guard n>0 else{return}
        let stride=pcm.stride, step=max(1,n/128)
        func rms<T:Numeric>(_ p:UnsafePointer<T>,scale:Double,_ toDouble:(T)->Double)->Double {
            var sum=0.0,i=0
            while i<n {
                let v=toDouble(p[i*stride])*scale
                sum+=v*v;i+=step
            }
            return sqrt(sum/Double((n+step-1)/step))
        }
        let value:Double
        if let p=pcm.floatChannelData {value=rms(p[0],scale:1,Double.init)}
        else if let p=pcm.int16ChannelData {value=rms(p[0],scale:1/32768,Double.init)}
        else if let p=pcm.int32ChannelData {value=rms(p[0],scale:1/2147483648,Double.init)}
        else{return}
        guard value.isFinite else{return}
        let now=clockNow()
        peak.withLock{ p in
            let level=max(0,min(1,(20*log10(max(0.00001,value))+56)/50))
            p=Peak(level:max(level,p.level*max(0,1-(now-p.time)*7)),time:now,voiced:level>0.16 ? now:p.voiced)
        }
    }
    func read()->Double {
        let now=clockNow()
        return peak.withLock{ p in now-p.time>0.15 ? 0:p.level }
    }
    var silence:Double {peak.withLock{clockNow()-$0.voiced}}
    func reset(){peak.withLock{$0=Peak()}}
}
