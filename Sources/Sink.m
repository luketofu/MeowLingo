#import "Sink.h"
#import <CoreMediaIO/CoreMediaIO.h>
static NSArray<NSNumber *> *IDs(UInt32 object,UInt32 key,UInt32 scope){
    CMIOObjectPropertyAddress address={key,scope,kCMIOObjectPropertyElementMain};
    UInt32 len=0;
    if(CMIOObjectGetPropertyDataSize(object,&address,0,NULL,&len) || !len)return @[];
    NSMutableData *data=[NSMutableData dataWithLength:len];
    if(CMIOObjectGetPropertyData(object,&address,0,NULL,len,&len,data.mutableBytes))return @[];
    NSMutableArray *ids=[NSMutableArray array];
    for(unsigned i=0;i<len/4;i++) [ids addObject:@(((UInt32 *)data.bytes)[i])];
    return ids;
}
static void queueChanged(CMIOStreamID stream,void *token,void *refCon) {}
@implementation LukeSink {
    CMIODeviceID _device;
    CMIOStreamID _stream;
    CMSimpleQueueRef _queue;
}
- (BOOL)connect {
    if(_queue)return YES;
    for(NSNumber *obj in IDs(kCMIOObjectSystemObject,kCMIOHardwarePropertyDevices,kCMIOObjectPropertyScopeGlobal)){
        CMIOObjectPropertyAddress a={kCMIODevicePropertyDeviceUID,kCMIOObjectPropertyScopeGlobal,kCMIOObjectPropertyElementMain};
        UInt32 len=sizeof(CFStringRef);CFStringRef value=NULL;
        if(CMIOObjectGetPropertyData(obj.unsignedIntValue,&a,0,NULL,len,&len,&value) || !value)continue;
        NSString *uid=CFBridgingRelease(value);
        if(![uid isEqual:@"com.luke.LiveTranslator.Camera.device"] && ![uid.uppercaseString isEqual:@"B27ED5C3-B3EF-4C29-BE10-B7BACAA5CD41"])continue;
        _device=obj.unsignedIntValue;
        _stream=IDs(_device,kCMIODevicePropertyStreams,kCMIODevicePropertyScopeOutput).firstObject.unsignedIntValue;
        if(!_stream || CMIOStreamCopyBufferQueue(_stream,queueChanged,NULL,&_queue) || !_queue)return NO;
        if(CMIODeviceStartStream(_device,_stream)){CFRelease(_queue);_queue=NULL;return NO;}
        return YES;
    }
    return NO;
}
- (BOOL)push:(CMSampleBufferRef)sample {
    if(!_queue || CMSimpleQueueGetCount(_queue)>=MIN(2,CMSimpleQueueGetCapacity(_queue))) return NO;
    CFRetain(sample);
    if(CMSimpleQueueEnqueue(_queue,sample)){CFRelease(sample);return NO;}
    return YES;
}
- (void)disconnect {
    if(_queue){CMIODeviceStopStream(_device,_stream);CFRelease(_queue);_queue=NULL;}
}
- (void)dealloc {[self disconnect];}
@end
