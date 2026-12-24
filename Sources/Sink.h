#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
@interface LukeSink:NSObject
- (BOOL)connect;
- (BOOL)push:(CMSampleBufferRef _Nonnull)sample;
- (void)disconnect;
@end
