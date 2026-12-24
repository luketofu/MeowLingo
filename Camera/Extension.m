// MeowCam. CMIO sink for the desktop producer and source for video clients.
#import <CoreMediaIO/CoreMediaIO.h>
#import <CoreAudio/CoreAudio.h>
#import <Foundation/Foundation.h>

static uint64_t nanotime(void) {
    return CMTimeConvertScale(CMClockGetTime(CMClockGetHostTimeClock()),1000000000,kCMTimeRoundingMethod_Default).value;
}
@interface Port : NSObject <CMIOExtensionStreamSource>
@property(nonatomic,strong) CMIOExtensionStream *stream;
@property(atomic,strong) NSArray *formats;
@property(nonatomic) BOOL isSink;
@property(nonatomic,strong) CMIOExtensionClient *sender;
@property(nonatomic) int count;
@property(nonatomic,copy) void (^changed)(void);
@end
@implementation Port
- (instancetype)initAsSink:(BOOL)sink format:(CMIOExtensionStreamFormat *)format {
    if ((self=[super init])) {
        _isSink=sink; _formats=@[format];
        NSUUID *uuid=[[NSUUID alloc]initWithUUIDString:sink?@"47BD0D20-2F1A-4551-880B-404245AF4E58":@"40FC38D4-E84B-4D94-BC91-966A8A8D6B21"];
        _stream=[[CMIOExtensionStream alloc] initWithLocalizedName:sink?@"MeowCam compositor":@"MeowCam"
             streamID:uuid direction:sink?CMIOExtensionStreamDirectionSink:CMIOExtensionStreamDirectionSource
             clockType:CMIOExtensionStreamClockTypeHostTime source:self];
    }
    return self;
}
- (NSSet *)availableProperties {
    NSMutableSet *props=[NSMutableSet setWithObjects:CMIOExtensionPropertyStreamActiveFormatIndex,CMIOExtensionPropertyStreamFrameDuration,nil];
    if(self.isSink) [props addObjectsFromArray:@[CMIOExtensionPropertyStreamSinkBufferQueueSize,CMIOExtensionPropertyStreamSinkBuffersRequiredForStartup]];
    return props;
}
- (CMIOExtensionStreamProperties *)streamPropertiesForProperties:(NSSet *)properties error:(NSError **)error {
    CMIOExtensionStreamProperties *p=[CMIOExtensionStreamProperties streamPropertiesWithDictionary:@{}];
    p.activeFormatIndex=@0;
    p.frameDuration=CFBridgingRelease(CMTimeCopyAsDictionary(CMTimeMake(1,30),NULL));
    if(_isSink){p.sinkBufferQueueSize=@3;p.sinkBuffersRequiredForStartup=@1;}
    return p;
}
- (BOOL)setStreamProperties:(CMIOExtensionStreamProperties *)props error:(NSError **)error {return props.activeFormatIndex.intValue==0;}
- (BOOL)authorizedToStartStreamForClient:(CMIOExtensionClient *)client {
    if(!_isSink) return YES;
    if(![client.signingID isEqualToString:@"com.luke.LiveTranslator"] || _count>0) return NO;
    _sender=client;
    return YES;
}
- (BOOL)startStreamAndReturnError:(NSError **)error { _count++; self.changed();return YES; }
- (BOOL)stopStreamAndReturnError:(NSError **)error { _count=MAX(0,_count-1);if(!_count)_sender=nil;self.changed();return YES; }
@end

@interface Device:NSObject<CMIOExtensionDeviceSource>
@property(nonatomic,strong) CMIOExtensionDevice *device;
@property(nonatomic,strong) Port *input,*output;
@property(nonatomic,strong) dispatch_source_t timer;
@property(nonatomic) BOOL busy;
@property(nonatomic) uint64_t last;
@property(nonatomic) CVPixelBufferRef black;
@end
@implementation Device
- (instancetype)init {
    if((self=[super init])){
        _device=[[CMIOExtensionDevice alloc] initWithLocalizedName:@"MeowCam" deviceID:[[NSUUID alloc]initWithUUIDString:@"B27ED5C3-B3EF-4C29-BE10-B7BACAA5CD41"] legacyDeviceID:@"com.luke.LiveTranslator.Camera.device" source:self];
        CMVideoFormatDescriptionRef desc=NULL;
        CMVideoFormatDescriptionCreate(NULL,kCVPixelFormatType_32BGRA,1280,720,NULL,&desc);
        CMIOExtensionStreamFormat *format=[[CMIOExtensionStreamFormat alloc]initWithFormatDescription:desc maxFrameDuration:CMTimeMake(1,30) minFrameDuration:CMTimeMake(1,30) validFrameDurations:nil];
        CFRelease(desc);
        _output=[[Port alloc]initAsSink:NO format:format];
        _input=[[Port alloc]initAsSink:YES format:format];
        __weak Device *weakSelf=self;
        _input.changed=_output.changed=^{[weakSelf update];};
        NSError *e=nil;
        if(![_device addStream:_output.stream error:&e] || ![_device addStream:_input.stream error:&e]) {NSLog(@"MeowCam stream: %@",e);return nil;}
        NSDictionary *attrs=@{(id)kCVPixelBufferIOSurfacePropertiesKey:@{}};
        if(CVPixelBufferCreate(NULL,1280,720,kCVPixelFormatType_32BGRA,(__bridge CFDictionaryRef)attrs,&_black)==0){
            CVPixelBufferLockBaseAddress(_black,0);
            uint32_t *pixels=CVPixelBufferGetBaseAddress(_black);
            for(size_t i=0;i<CVPixelBufferGetBytesPerRow(_black)*720/4;i++)pixels[i]=0xff101118;
            CVPixelBufferUnlockBaseAddress(_black,0);
        }
    }
    return self;
}
- (void)dealloc { if(_black)CVPixelBufferRelease(_black); }
- (NSSet *)availableProperties {return [NSSet setWithObjects:CMIOExtensionPropertyDeviceTransportType,CMIOExtensionPropertyDeviceModel,nil];}
- (CMIOExtensionDeviceProperties *)devicePropertiesForProperties:(NSSet *)p error:(NSError **)error {
    CMIOExtensionDeviceProperties *props=[CMIOExtensionDeviceProperties devicePropertiesWithDictionary:@{}];
    props.transportType=@(kAudioDeviceTransportTypeVirtual);props.model=@"MeowCam";return props;
}
- (BOOL)setDeviceProperties:(CMIOExtensionDeviceProperties *)p error:(NSError **)error {return YES;}
- (void)update {
    if(!_input.count && !_output.count){
        if(_timer) dispatch_source_cancel(_timer);
        _timer=nil; _busy=NO;return;
    }
    if(_timer)return;
    _timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_main_queue());
    dispatch_source_set_timer(_timer,DISPATCH_TIME_NOW,NSEC_PER_SEC/60,1000000);
    __weak Device *weakSelf=self;
    dispatch_source_set_event_handler(_timer,^{ [weakSelf tick]; });
    dispatch_resume(_timer);
}
- (void)emit:(CVPixelBufferRef)image at:(uint64_t)now {
    if(!image || !_output.count)return;
    CMSampleTimingInfo info={CMTimeMake(1,30),CMTimeMake(now,1000000000),kCMTimeInvalid};
    CMVideoFormatDescriptionRef desc=NULL; CMSampleBufferRef sample=NULL;
    if(CMVideoFormatDescriptionCreateForImageBuffer(NULL,image,&desc)!=0)return;
    if(CMSampleBufferCreateReadyWithImageBuffer(NULL,image,desc,&info,&sample)==0){
        [_output.stream sendSampleBuffer:sample discontinuity:0 hostTimeInNanoseconds:now];
        _last=now; CFRelease(sample);
    }
    CFRelease(desc);
}
- (void)tick {
    uint64_t t=nanotime();
    if(_output.count && t-_last > (_input.count ? 180000000 : 32000000)) [self emit:_black at:t];
    CMIOExtensionClient *sender=_input.sender;
    if(!sender || !_input.count || _busy)return;
    _busy=YES;
    [_input.stream consumeSampleBufferFromClient:sender completionHandler:^(CMSampleBufferRef sample,uint64_t seq, CMIOExtensionStreamDiscontinuityFlags flags, BOOL more,NSError *err){
        if(sample) CFRetain(sample);
        dispatch_async(dispatch_get_main_queue(),^{
            self.busy=NO;
            if(!sample)return;
            if(self.input.sender==sender && self.input.count){
                uint64_t now=nanotime();
                CVPixelBufferRef image=CMSampleBufferGetImageBuffer(sample);
                if(image && CVPixelBufferGetPixelFormatType(image)==kCVPixelFormatType_32BGRA && CVPixelBufferGetWidth(image)==1280 && CVPixelBufferGetHeight(image)==720) [self emit:image at:now];
                [self.input.stream notifyScheduledOutputChanged:[CMIOExtensionScheduledOutput scheduledOutputWithSequenceNumber:seq hostTimeInNanoseconds:now]];
            }
            CFRelease(sample);
        });
    }];
}
@end
@interface Provider:NSObject<CMIOExtensionProviderSource>
@property(nonatomic,strong) CMIOExtensionProvider *provider;
@property(nonatomic,strong) Device *camera;
@end
@implementation Provider
- (instancetype)init {
    if((self=[super init])){
        _provider=[[CMIOExtensionProvider alloc]initWithSource:self clientQueue:dispatch_get_main_queue()];
        _camera=[Device new];
        if(!_camera || ![_provider addDevice:_camera.device error:nil])return nil;
    }
    return self;
}
- (BOOL)connectClient:(CMIOExtensionClient *)client error:(NSError **)error {return YES;}
- (void)disconnectClient:(CMIOExtensionClient *)client {}
- (NSSet *)availableProperties {return [NSSet setWithObject:CMIOExtensionPropertyProviderManufacturer];}
- (CMIOExtensionProviderProperties *)providerPropertiesForProperties:(NSSet *)p error:(NSError **)e {
    CMIOExtensionProviderProperties *v=[CMIOExtensionProviderProperties providerPropertiesWithDictionary:@{}];v.manufacturer=@"MeowLingo";return v;
}
- (BOOL)setProviderProperties:(CMIOExtensionProviderProperties *)p error:(NSError **)e {return YES;}
@end
int main(void){
    @autoreleasepool {
        static Provider *root;
        root=[Provider new];
        if(!root)return 1;
        [CMIOExtensionProvider startServiceWithProvider:root.provider];
        dispatch_main();
    }
}
