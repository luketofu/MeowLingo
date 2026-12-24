// MeowLingo. Preserve the supplied 412 x 612 photograph at its original aspect.
// The face sits high in the portrait. Coordinates here are measured from the top.
#import <Cocoa/Cocoa.h>
int main(int argc,char **argv){
    @autoreleasepool {
        if(argc!=5) return 64;
        NSImage *photo=[[NSImage alloc] initWithContentsOfFile:@(argv[1])];
        NSString *variant=@(argv[2]);
        NSInteger width=atoi(argv[3]);
        BOOL wide=[variant isEqual:@"wide"],icon=[variant isEqual:@"icns"],mark=[variant isEqual:@"mark"];
        if(!photo || width<16 || width>4096 || (!wide && !icon && !mark && ![variant isEqual:@"square"]))return 1;
        photo.size=NSMakeSize(412,612);
        NSInteger height=wide ? width*3/4:width;
        NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        NSGraphicsContext *gc=[NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        if(!gc)return 2;
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:gc];
        gc.imageInterpolation=NSImageInterpolationHigh;
        gc.shouldAntialias=YES;
        NSRect frame=NSMakeRect(0,0,width,height);
        NSRectFillUsingOperation(frame,NSCompositingOperationClear);
        CGFloat margin=icon ? round(width*0.08):0;
        NSRect tile=NSInsetRect(frame,margin,margin);
        if(icon || mark){
            CGFloat radius=tile.size.width*0.225;
            [[NSBezierPath bezierPathWithRoundedRect:tile xRadius:radius yRadius:radius] addClip];
        }
        const NSRect crop=wide ? NSMakeRect(0,612-116-309,412,309):NSMakeRect(0,612-58-412,412,412);
        [photo drawInRect:tile fromRect:crop operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:NO hints:@{NSImageHintInterpolation:@(NSImageInterpolationHigh)}];
        [NSGraphicsContext restoreGraphicsState];
        NSData *result=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        return [result writeToFile:@(argv[4]) atomically:YES] ? 0:3;
    }
}
