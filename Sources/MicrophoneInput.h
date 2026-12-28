#import <AVFoundation/AVFoundation.h>
#import <CoreAudio/CoreAudio.h>

NS_ASSUME_NONNULL_BEGIN
// The owner serializes setup, delivery and shutdown on queue. The HAL thread
// only renders into a preallocated ring and signals this queue.
@interface MLMicrophoneInput : NSObject
- (instancetype)initWithDevice:(AudioDeviceID)device queue:(dispatch_queue_t)queue
                       receive:(void (^)(AVAudioPCMBuffer * _Nullable, OSStatus))receive;
- (OSStatus)start;
- (void)stop;
@property(nonatomic,readonly) double sampleRate;
@property(nonatomic,readonly) UInt32 channels;
@property(nonatomic,readonly) NSString *stage;
@end
NS_ASSUME_NONNULL_END
