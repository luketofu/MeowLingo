#import "CallInput.h"
#import <libproc.h>
#import <stdatomic.h>

NSString *MLProcessPath(pid_t pid) {
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid,path,sizeof(path)) <= 0) return nil;
    return [NSString stringWithUTF8String:path];
}

// The hardware callback can only copy bytes and signal the consumer. No Swift,
// Objective-C messaging, locks, logging, allocations or conversion on this thread.
enum { Slots=16, SlotSize=32768 };
typedef struct {
    _Atomic unsigned head,tail;
    _Atomic bool lost;
    unsigned size[Slots];
    unsigned char bytes[Slots][SlotSize];
    void *signal;
} CallRing;

static OSStatus push(AudioObjectID device, const AudioTimeStamp *now,
    const AudioBufferList *input, const AudioTimeStamp *when, AudioBufferList *output,
    const AudioTimeStamp *outputTime, void *context) {
    CallRing *ring=context;
    if (!input || !input->mNumberBuffers) return noErr;
    const AudioBuffer *b=input->mBuffers;
    if (!b->mData || !b->mDataByteSize) return noErr;
    unsigned head=atomic_load_explicit(&ring->head,memory_order_relaxed);
    unsigned next=(head+1)%Slots;
    if (input->mNumberBuffers!=1 || b->mNumberChannels!=1 || b->mDataByteSize>SlotSize ||
        next==atomic_load_explicit(&ring->tail,memory_order_acquire)) {
        atomic_store(&ring->lost,true);
    } else {
        memcpy(ring->bytes[head],b->mData,b->mDataByteSize);
        ring->size[head]=b->mDataByteSize;
        atomic_store_explicit(&ring->head,next,memory_order_release);
    }
    dispatch_source_merge_data((__bridge dispatch_source_t)ring->signal,1);
    return noErr;
}

@implementation MLCallInput {
    AudioObjectID _device;
    AudioDeviceIOProcID _io;
    AVAudioFormat *_format;
    dispatch_source_t _source;
    void (^_receive)(AVAudioPCMBuffer *);
    CallRing *_ring;
}
- (instancetype)initWithDevice:(AudioObjectID)device format:(AVAudioFormat *)format
                         queue:(dispatch_queue_t)queue receive:(void (^)(AVAudioPCMBuffer *))receive {
    if ((self=[super init])) {
        _device=device;
        _format=format;
        _receive=[receive copy];
        _ring=calloc(1,sizeof(CallRing));
        _source=dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_ADD,0,0,queue);
        __weak MLCallInput *weakSelf=self;
        dispatch_source_set_event_handler(_source, ^{ [weakSelf drain]; });
        dispatch_resume(_source);
    }
    return self;
}
- (OSStatus)start {
    if (!_ring || !_source || _io) return kAudioHardwareIllegalOperationError;
    _ring->signal=(__bridge void *)_source;
    OSStatus err=AudioDeviceCreateIOProcID(_device,push,_ring,&_io);
    if (err!=noErr) return err;
    return AudioDeviceStart(_device,_io);
}
- (void)drain {
    if (!_io || !_receive) return;
    const UInt32 stride=_format.streamDescription->mBytesPerFrame;
    if (atomic_exchange(&_ring->lost,false)) { _receive(nil); return; }
    for (unsigned count=0;count<Slots;count++) {
        unsigned tail=atomic_load_explicit(&_ring->tail,memory_order_relaxed);
        if (tail==atomic_load_explicit(&_ring->head,memory_order_acquire)) break;
        UInt32 size=_ring->size[tail];
        if (!stride || size%stride) { _receive(nil); return; }
        AVAudioPCMBuffer *pcm=[[AVAudioPCMBuffer alloc] initWithPCMFormat:_format frameCapacity:size/stride];
        if (!pcm) { _receive(nil); return; }
        pcm.frameLength=size/stride;
        memcpy(pcm.mutableAudioBufferList->mBuffers[0].mData,_ring->bytes[tail],size);
        atomic_store_explicit(&_ring->tail,(tail+1)%Slots,memory_order_release);
        _receive(pcm);
        if (!_io) break;
    }
}
- (void)stop {
    if (_io) {
        AudioDeviceStop(_device,_io);
        AudioDeviceDestroyIOProcID(_device,_io);
        _io=NULL;
    }
    if (_source) dispatch_source_cancel(_source);
    _receive=nil;
}
- (void)dealloc { [self stop]; free(_ring); }
@end
