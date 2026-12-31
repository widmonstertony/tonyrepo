#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <unistd.h>
#import "CaptureGate.h"
#import "SoftwareJPEG.h"

@protocol SCMCP
- (UIImage *)screenshotImageFromIOSurface;
- (UIImage *)screenshotImageFromUICreateScreenUIImage;
- (NSDictionary *)payloadWithData:(NSData *)data mimeType:(NSString *)type image:(UIImage *)image;
@end

static atomic_uint scSuccess, scFailures;
static void SCStatus(NSString *state) {
    NSString *line = [NSString stringWithFormat:
        @"SafeCapture 1.0.0 pid=%d %@ ok=%u failed=%u rejected=%u timeout=%u\n",
        getpid(), state, atomic_load(&scSuccess), atomic_load(&scFailures),
        atomic_load(&scRejected), atomic_load(&scTimeouts)];
    [line writeToFile:@"/tmp/tony-safecapture.log" atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

static id SCPayload(id<SCMCP> manager, SEL __unused selector) {
    __block CGSize size = CGSizeZero;
    id result = SCRequest(2.0, ^id{
        size = UIScreen.mainScreen.fixedCoordinateSpace.bounds.size;
        return [manager screenshotImageFromIOSurface] ?: [manager screenshotImageFromUICreateScreenUIImage];
    }, ^id(UIImage *frame) {
        if (NSThread.isMainThread || frame.imageOrientation != UIImageOrientationUp) return nil;
        CGImageRef thumb = NULL;
        NSData *jpeg = SCJPEG(frame.CGImage, size, &thumb);
        if (!thumb) return nil;
        UIImage *image = [UIImage imageWithCGImage:thumb];
        CGImageRelease(thumb);
        if (!image || !jpeg) return nil;
        NSMutableDictionary *result = [[manager payloadWithData:jpeg mimeType:@"image/jpeg" image:image] mutableCopy];
        result[@"source"] = @"safe_capture_cpu";
        return result;
    });
    if (!NSThread.isMainThread) {
        unsigned n = atomic_fetch_add(result ? &scSuccess : &scFailures, 1) + 1;
        if (n <= 3 || n % 10 == 0) SCStatus(@"active");
    }
    return result;
}

static bool SCMatches(Class cls, SEL selector, const char *signature) {
    Method method = class_getInstanceMethod(cls, selector);
    return method && !strcmp(method_getTypeEncoding(method), signature);
}

static void SCInstall(unsigned retries) {
    Class cls = objc_lookUpClass("ScreenManager");
    if (!cls && retries) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC),
                       dispatch_get_main_queue(), ^{ SCInstall(retries - 1); });
        return;
    }
    SEL take = sel_registerName("takeScreenshotPayload");
    const char *owner = cls ? class_getImageName(cls) : NULL;
    if (!owner || strcmp(strrchr(owner, '/') ?: owner, "/ios-mcp.dylib") ||
        !SCMatches(cls, take, "@16@0:8") ||
        !SCMatches(cls, @selector(screenshotImageFromIOSurface), "@16@0:8") ||
        !SCMatches(cls, @selector(screenshotImageFromUICreateScreenUIImage), "@16@0:8") ||
        !SCMatches(cls, @selector(payloadWithData:mimeType:image:), "@40@0:8@16@24@32")) {
        SCStatus(@"unsupported");
        return;
    }
    method_setImplementation(class_getInstanceMethod(cls, take), (IMP)SCPayload);
    SCStatus(@"ready");
}

__attribute__((constructor)) static void SCStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ SCInstall(60); });
}
