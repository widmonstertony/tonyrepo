// A document-start loader for this package's own, compiled-in scripts.
// No navigation delegate, message bridge, downloads or page-data collection.
#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import "Embedded.h"

static NSString *const marker = @"/* com.tony.webcompat v1.2 */";
static void InstallScripts(WKUserContentController *controller) {
    if (!controller || !NSThread.isMainThread) return;
    static NSString *source;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // If the existing Polyfills runtime loaded, use its script directories.
        // Test loaded images, not a file path that a sandbox may hide.
        for (uint32_t i=0, count=_dyld_image_count(); i<count; ++i) {
            const char *path = _dyld_get_image_name(i);
            const char *leaf = path ? strrchr(path, '/') : NULL;
            if (leaf && !strcmp(leaf, "/Polyfills.dylib")) return;
        }
        NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
        if (os.majorVersion < 16 || os.majorVersion > 17) return;
        NSString *early = os.majorVersion == 16 && os.minorVersion < 2 ? TWEarly : @"";
        source = [NSString stringWithFormat:@"%@\n%@\n%@\n", marker, early, TWCompat];
    });
    if (!source) return;
    for (WKUserScript *script in controller.userScripts)
        if ([script.source hasPrefix:marker]) return;
    [controller addUserScript:[[WKUserScript alloc] initWithSource:source
        injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO]];
}

@interface WKWebView (TonyWebCompat)
- (instancetype)tw_initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration __attribute__((objc_method_family(init)));
- (instancetype)tw_initWithCoder:(NSCoder *)coder __attribute__((objc_method_family(init)));
@end
@implementation WKWebView (TonyWebCompat)
- (instancetype)tw_initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
    InstallScripts(configuration.userContentController);
    return [self tw_initWithFrame:frame configuration:configuration];
}
- (instancetype)tw_initWithCoder:(NSCoder *)coder {
    self = [self tw_initWithCoder:coder];
    if (self) InstallScripts(self.configuration.userContentController);
    return self;
}
@end

static void Attach(SEL original, SEL replacement) {
    Class cls = WKWebView.class;
    Method a = class_getInstanceMethod(cls,original), b = class_getInstanceMethod(cls,replacement);
    if (!a || !b || strcmp(method_getTypeEncoding(a),method_getTypeEncoding(b))) return;
    // Never exchange a superclass implementation shared with other UIKit views.
    if (class_addMethod(cls,original,method_getImplementation(b),method_getTypeEncoding(b)))
        method_setImplementation(b,method_getImplementation(a));
    else method_exchangeImplementations(a,b);
}

__attribute__((constructor)) static void TWStart(void) {
    @autoreleasepool {
        NSString *bundle=NSBundle.mainBundle.bundleIdentifier;
        if (!bundle.length || ![NSBundle.mainBundle.bundlePath hasSuffix:@".app"]) return;
        if ([bundle hasPrefix:@"com.apple."] && ![bundle isEqual:@"com.apple.mobilesafari"] &&
            ![bundle isEqual:@"com.apple.SafariViewService"]) return;
        Attach(@selector(initWithFrame:configuration:),@selector(tw_initWithFrame:configuration:));
        Attach(@selector(initWithCoder:),@selector(tw_initWithCoder:));
    }
}
