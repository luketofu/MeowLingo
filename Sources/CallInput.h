#import <AVFoundation/AVFoundation.h>
#import <CoreAudio/CoreAudio.h>

NS_ASSUME_NONNULL_BEGIN
// The owner serializes start, stop and delivery on the supplied queue.
@interface MLCallInput : NSObject
- (instancetype)initWithDevice:(AudioObjectID)device
                        format:(AVAudioFormat *)format
                         queue:(dispatch_queue_t)queue
                       receive:(void (^)(AVAudioPCMBuffer * _Nullable))receive;
- (OSStatus)start;
- (void)stop;
@end

FOUNDATION_EXPORT NSString * _Nullable MLProcessPath(pid_t pid);
NS_ASSUME_NONNULL_END
