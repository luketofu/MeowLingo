import AVFoundation
import os

// One read-only meter per speech lane. The UI polls a single value, never audio.
// The analyzer has already received the buffer when this observer is called.
final class LevelMeter: @unchecked Sendable {
    private struct Peak { var level=0.0, time=0.0, voiced=0.0; var activity=SpeechActivity() }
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
            p.activity.observe(rms:value,duration:Double(n)/pcm.format.sampleRate)
            p.level=max(level,p.level*max(0,1-(now-p.time)*7))
            p.time=now
            if level>0.16 {p.voiced=now}
        }
    }
    func read()->Double {
        let now=clockNow()
        return peak.withLock{ p in now-p.time>0.15 ? 0:p.level }
    }
    var silence:Double {peak.withLock{clockNow()-$0.voiced}}
    func detect(speech:Bool, through time:Double) {
        peak.withLock { $0.activity.detect(speech:speech,through:time) }
    }
    var quiet:Double { peak.withLock { $0.activity.quiet } }
    func reset(){peak.withLock{$0=Peak()}}
}

// Use the captured sample clock. A stalled microphone, slow recognizer or
// sleeping Mac never counts as a run of silent samples.
struct SpeechActivity {
    private(set) var elapsed = 0.0
    private var lastVoice = 0.0
    private var noise = 0.002
    private var attack = 0.0
    private var floorWindow = 0.0
    private var low = Double.infinity, high = 0.0
    private var lastDetection = 0.0
    private var detectorSpeaking = false

    mutating func observe(rms: Double, duration: Double) {
        guard duration.isFinite, duration > 0 else { return }
        elapsed += duration
        // A constant fan above the initial threshold must not hold the
        // microphone open forever. Learn only a steady, low-energy baseline.
        low = min(low,rms)
        high = max(high,rms)
        floorWindow += duration
        if floorWindow >= 0.6 {
            if !detectorSpeaking && high < 0.04 && high < low * 1.8 {
                noise = max(noise,low)
            }
            low = .infinity
            high = 0
            floorWindow = 0
        }
        // Respond immediately to a possible onset, then require sustained
        // energy before resetting the pause for a click or a single spike.
        let gate = max(0.003, noise * (attack > 0 ? 2.1 : 3.2))
        if rms > gate {
            attack += duration
            if attack >= 0.032 { lastVoice = elapsed }
        } else {
            attack = 0
            noise += (rms - noise) * min(1, duration * 2)
        }
    }
    mutating func detect(speech: Bool, through time: Double) {
        guard time.isFinite, time >= lastDetection else { return }
        lastDetection = time
        detectorSpeaking = speech
        if speech { lastVoice = max(lastVoice,time) }
    }
    var quiet: Double {
        if attack > 0 && attack < 0.032 { return 0 }
        if detectorSpeaking && elapsed-lastDetection < 0.25 { return 0 }
        return max(0,elapsed-lastVoice)
    }
}
