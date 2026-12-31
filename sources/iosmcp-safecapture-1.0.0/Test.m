#import "CaptureGate.h"
#import "SoftwareJPEG.h"
#import <ImageIO/ImageIO.h>
#import <unistd.h>
#include <assert.h>

static void testJPEG(void) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef bitmap = CGBitmapContextCreate(NULL, 2048, 2732, 8, 0, cs, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(cs);
    CGContextSetRGBFillColor(bitmap, 1, 0, 0, 1);
    CGContextFillRect(bitmap, CGRectMake(0, 1366, 2048, 1366));
    CGContextSetRGBFillColor(bitmap, 0, 0, 1, 1);
    CGContextFillRect(bitmap, CGRectMake(0, 0, 2048, 1366));
    CGImageRef src = CGBitmapContextCreateImage(bitmap);
    CGContextRelease(bitmap);
    CGImageRef small;
    NSData *jpg = SCJPEG(src, CGSizeMake(1024,1366), &small);
    CGImageRelease(src);
    assert(small && jpg.length);
    CGImageRelease(small);
    CGImageSourceRef decoder = CGImageSourceCreateWithData((__bridge CFDataRef)jpg, NULL);
    CGImageRef decoded = CGImageSourceCreateImageAtIndex(decoder, 0, NULL);
    assert(decoded && CGImageGetWidth(decoded)==1024 && CGImageGetHeight(decoded)==1366);
    unsigned char colors[8];
    cs = CGColorSpaceCreateDeviceRGB();
    bitmap = CGBitmapContextCreate(colors,1,2,8,4,cs,(CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGContextDrawImage(bitmap, CGRectMake(0,0,1,2), decoded);
    assert(colors[0]>200 && colors[2]<40 && colors[4]<40 && colors[6]>200);
    CGContextRelease(bitmap);
    CGColorSpaceRelease(cs);
    CGImageRelease(decoded);
    CFRelease(decoder);
    puts("PASS JPEG dimensions, decode, colors and orientation");
}

int main(void) {
    @autoreleasepool {
        testJPEG();
        id (^capture)(void) = ^id{ assert(NSThread.isMainThread); return @1; };
        id (^encode)(id) = ^id(id v){ assert(!NSThread.isMainThread); return v; };
        assert(!SCRequest(1,capture,encode));
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT,0), ^{
            dispatch_semaphore_t heartbeat = dispatch_semaphore_create(0);
            dispatch_semaphore_t stalled = dispatch_semaphore_create(0);
            assert(!SCRequest(0.15, capture, ^id(id v){
                assert(!NSThread.isMainThread);
                dispatch_async(dispatch_get_main_queue(), ^{dispatch_semaphore_signal(heartbeat);});
                dispatch_semaphore_wait(stalled, DISPATCH_TIME_FOREVER);
                return v;
            }));
            assert(atomic_load(&scTimeouts)==1 && atomic_load(&scBusy));
            assert(!dispatch_semaphore_wait(heartbeat, DISPATCH_TIME_NOW));
            assert(!SCRequest(1,capture,encode));
            assert(atomic_load(&scRejected)==2);
            dispatch_semaphore_signal(stalled);
            while (atomic_load(&scBusy)) usleep(1000);
            assert(!SCRequest(1, ^id{ return nil; }, encode));
            assert(!SCRequest(1,capture,^id(id __unused v){ @throw [NSException exceptionWithName:@"test" reason:nil userInfo:nil]; }));
            assert([SCRequest(1,capture,encode) isEqual:@1]);
            // An expired main-queue request must never capture a later screen.
            dispatch_semaphore_t paused = dispatch_semaphore_create(0);
            dispatch_semaphore_t resume = dispatch_semaphore_create(0);
            dispatch_async(dispatch_get_main_queue(), ^{
                dispatch_semaphore_signal(paused);
                dispatch_semaphore_wait(resume, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
            });
            dispatch_semaphore_wait(paused, DISPATCH_TIME_FOREVER);
            assert(!SCRequest(0.05, ^id{ abort(); }, encode));
            assert(atomic_load(&scTimeouts)==2);
            dispatch_semaphore_signal(resume);
            while (atomic_load(&scBusy)) usleep(1000);
            assert([SCRequest(1,capture,encode) isEqual:@1]);
            puts("PASS expired main-queue request discarded before capture");
            puts("PASS stalled encoder, main heartbeat, busy refusal, timeout, exception and recovery");
            exit(0);
        });
        alarm(8);
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 7, false);
        return 1;
    }
}
