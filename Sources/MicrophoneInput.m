#import "MicrophoneInput.h"
#import <AudioToolbox/AudioToolbox.h>
#import <stdatomic.h>

// One producer (AUHAL) and one consumer (serial worker). A full ring is a
// reported interruption, never a wait on the realtime thread.
enum { MicSlots=32 };
typedef struct {
    AudioUnit unit;
    AudioBufferList *list;
    float *samples;
    void *signal;
    UInt32 channels, capacity, frames[MicSlots];
    _Atomic UInt32 head, tail;
    _Atomic OSStatus failure;
} MicRing;

static OSStatus capture(void *context, AudioUnitRenderActionFlags *flags,
                        const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *unused) {
    MicRing *r=context;
    if (!frames) return noErr;
    UInt32 head=atomic_load_explicit(&r->head,memory_order_relaxed);
    UInt32 next=(head+1)%MicSlots;
    OSStatus status=noErr;
    if (frames>r->capacity || next==atomic_load_explicit(&r->tail,memory_order_acquire)) {
        status=kAudioUnitErr_TooManyFramesToProcess;
    } else {
        r->list->mNumberBuffers=r->channels;
        for (UInt32 i=0;i<r->channels;i++) {
            r->list->mBuffers[i]=(AudioBuffer){1,frames*sizeof(float),
                r->samples+(head*r->channels+i)*r->capacity};
        }
        status=AudioUnitRender(r->unit,flags,time,1,frames,r->list);
        if (!status) {
            for (UInt32 i=0;i<r->channels;i++) {
                AudioBuffer *b=&r->list->mBuffers[i];
                if (!b->mData || b->mDataByteSize<frames*sizeof(float)) {
                    status=kAudioUnitErr_FormatNotSupported;
                    break;
                }
                if (*flags & kAudioUnitRenderAction_OutputIsSilence) memset(b->mData,0,frames*sizeof(float));
            }
        }
        if (!status) {
            r->frames[head]=frames;
            atomic_store_explicit(&r->head,next,memory_order_release);
        }
    }
    if (status) atomic_store_explicit(&r->failure,status,memory_order_release);
    dispatch_source_merge_data((__bridge dispatch_source_t)r->signal,1);
    return noErr;
}

@implementation MLMicrophoneInput {
    AudioDeviceID _device;
    dispatch_source_t _signal;
    void (^_receive)(AVAudioPCMBuffer *,OSStatus);
    MicRing *_ring;
    AVAudioFormat *_client;
    BOOL _started, _initialized;
}
- (instancetype)initWithDevice:(AudioDeviceID)device queue:(dispatch_queue_t)queue
                       receive:(void (^)(AVAudioPCMBuffer *,OSStatus))receive {
    if ((self=[super init])) {
        _device=device;
        _stage=@"Allocate input";
        _receive=[receive copy];
        _ring=calloc(1,sizeof(MicRing));
        _signal=dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_ADD,0,0,queue);
        __weak MLMicrophoneInput *weakSelf=self;
        dispatch_source_set_event_handler(_signal,^{ [weakSelf drain]; });
        dispatch_resume(_signal);
    }
    return self;
}
- (OSStatus)start {
    MicRing *r=_ring;
    if (!r || r->unit || !_receive) return kAudioHardwareIllegalOperationError;
    AudioComponentDescription description={kAudioUnitType_Output,kAudioUnitSubType_HALOutput,kAudioUnitManufacturer_Apple,0,0};
    AudioComponent component=AudioComponentFindNext(NULL,&description);
    if (!component) return kAudioUnitErr_InvalidProperty;
    r->signal=(__bridge void *)_signal;
    _stage=@"Create input unit";
    OSStatus err=AudioComponentInstanceNew(component,&r->unit);
    if (err) return err;
    // All writes are local to this unit. Do not touch the default device,
    // its stream format, the I/O buffer size, voice processing or hog mode.
    UInt32 yes=1,no=0;
    _stage=@"Enable input only";
    err=AudioUnitSetProperty(r->unit,kAudioOutputUnitProperty_EnableIO,kAudioUnitScope_Input,1,&yes,sizeof(yes));
    if (err) return err;
    err=AudioUnitSetProperty(r->unit,kAudioOutputUnitProperty_EnableIO,kAudioUnitScope_Output,0,&no,sizeof(no));
    if (err) return err;
    _stage=@"Select microphone";
    err=AudioUnitSetProperty(r->unit,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&_device,sizeof(_device));
    if (err) return err;
    AudioStreamBasicDescription hw={0};
    UInt32 size=sizeof(hw);
    _stage=@"Read input format";
    err=AudioUnitGetProperty(r->unit,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Input,1,&hw,&size);
    if (err) return err;
    _channels=hw.mChannelsPerFrame; _sampleRate=hw.mSampleRate;
    if (!isfinite(_sampleRate) || _sampleRate<=0 || !_channels || _channels>64) return kAudioUnitErr_FormatNotSupported;
    r->channels=_channels;
    _client=[[AVAudioFormat alloc] initStandardFormatWithSampleRate:_sampleRate channels:_channels];
    if (!_client) return kAudioUnitErr_FormatNotSupported;
    _stage=@"Configure software PCM";
    err=AudioUnitSetProperty(r->unit,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Output,1,
                             _client.streamDescription,sizeof(hw));
    if (err) return err;
    AURenderCallbackStruct cb={capture,r};
    err=AudioUnitSetProperty(r->unit,kAudioOutputUnitProperty_SetInputCallback,kAudioUnitScope_Global,0,&cb,sizeof(cb));
    if (err) return err;
    _stage=@"Initialize shared capture";
    err=AudioUnitInitialize(r->unit);
    if (err) return err;
    _initialized=YES;
    UInt32 maximum=0;
    size=sizeof(maximum);
    err=AudioUnitGetProperty(r->unit,kAudioUnitProperty_MaximumFramesPerSlice,kAudioUnitScope_Global,0,&maximum,&size);
    if (err) return err;
    if (!maximum || maximum>65536) return kAudioUnitErr_TooManyFramesToProcess;
    r->capacity=maximum;
    r->list=calloc(1,offsetof(AudioBufferList,mBuffers)+sizeof(AudioBuffer)*_channels);
    r->samples=calloc((size_t)MicSlots*_channels*maximum,sizeof(float));
    if (!r->list || !r->samples) return memFullErr;
    _stage=@"Start shared capture";
    err=AudioOutputUnitStart(r->unit);
    _started=(err==noErr);
    return err;
}
- (void)drain {
    MicRing *r=_ring;
    if (!_started || !_receive) return;
    OSStatus error=atomic_exchange(&r->failure,noErr);
    if (error) { _receive(nil,error); return; }
    for (int i=0;i<MicSlots && _started;i++) {
        UInt32 tail=atomic_load_explicit(&r->tail,memory_order_relaxed);
        if (tail==atomic_load_explicit(&r->head,memory_order_acquire)) break;
        UInt32 n=r->frames[tail];
        AVAudioPCMBuffer *pcm=[[AVAudioPCMBuffer alloc] initWithPCMFormat:_client frameCapacity:n];
        if (!pcm) { _receive(nil,memFullErr); return; }
        pcm.frameLength=n;
        for (UInt32 ch=0;ch<r->channels;ch++) {
            memcpy(pcm.floatChannelData[ch],r->samples+(tail*r->channels+ch)*r->capacity,n*sizeof(float));
        }
        atomic_store_explicit(&r->tail,(tail+1)%MicSlots,memory_order_release);
        _receive(pcm,noErr);
    }
}
- (void)stop {
    if (_ring && _ring->unit) {
        if (_started) AudioOutputUnitStop(_ring->unit);
        if (_initialized) AudioUnitUninitialize(_ring->unit);
        AudioComponentInstanceDispose(_ring->unit);
        _ring->unit=NULL;
    }
    _started=NO;
    if (_signal) dispatch_source_cancel(_signal);
    _receive=nil;
}
- (void)dealloc {
    [self stop];
    if (_ring) { free(_ring->samples); free(_ring->list); free(_ring); }
}
@end
