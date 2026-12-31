#import "WMFileSchemeHandler.h"
#import <sys/stat.h>

@interface WMFileSchemeHandler ()
@property (nonatomic, strong) NSOperationQueue *reads;
@property (nonatomic, strong) NSMapTable<id<WKURLSchemeTask>, NSBlockOperation *> *tasks;
@end

@implementation WMFileSchemeHandler
+ (NSString *)mimeTypeForPath:(NSString *)path {
    NSString *ext = path.pathExtension.lowercaseString;
    if ([ext isEqualToString:@"html"] || [ext isEqualToString:@"htm"]) return @"text/html";
    if ([ext isEqualToString:@"js"] || [ext isEqualToString:@"mjs"]) return @"application/javascript";
    if ([ext isEqualToString:@"css"]) return @"text/css";
    if ([ext isEqualToString:@"json"]) return @"application/json";
    if ([ext isEqualToString:@"png"]) return @"image/png";
    if ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"]) return @"image/jpeg";
    if ([ext isEqualToString:@"gif"]) return @"image/gif";
    if ([ext isEqualToString:@"webp"]) return @"image/webp";
    if ([ext isEqualToString:@"svg"]) return @"image/svg+xml";
    if ([ext isEqualToString:@"mp4"]) return @"video/mp4";
    if ([ext isEqualToString:@"webm"]) return @"video/webm";
    if ([ext isEqualToString:@"mp3"]) return @"audio/mpeg";
    if ([ext isEqualToString:@"ogg"]) return @"audio/ogg";
    if ([ext isEqualToString:@"woff2"]) return @"font/woff2";
    if ([ext isEqualToString:@"woff"]) return @"font/woff";
    if ([ext isEqualToString:@"ttf"]) return @"font/ttf";
    return @"application/octet-stream";
}
// WebKit calls start/stop on the main thread. Workers never use the task
// directly. One outstanding chunk per worker bounds pending data even when
// the page is busy. No main-thread path waits for a worker.
- (instancetype)init {
    if ((self = [super init])) {
        _reads = [NSOperationQueue new];
        _reads.maxConcurrentOperationCount = 2;
        _reads.qualityOfService = NSQualityOfServiceUserInitiated;
        _tasks = [NSMapTable strongToStrongObjectsMapTable];
    }
    return self;
}

static BOOL WMDecimal(NSString *s, uint64_t *out) {
    uint64_t n = 0;
    if (!s.length) return NO;
    for (NSUInteger i = 0; i < s.length; ++i) {
        unsigned digit = [s characterAtIndex:i] - '0';
        if (digit > 9 || n > (UINT64_MAX - digit) / 10) return NO;
        n = n * 10 + digit;
    }
    *out = n;
    return YES;
}

// Single HTTP byte range. Ignore unknown units and multi-range requests
// (serve 200). Never allocate from a client-supplied length.
static NSInteger WMFileRange(NSString *range, uint64_t size, uint64_t *start, uint64_t *length) {
    *start = 0;
    *length = size;
    if (![range.lowercaseString hasPrefix:@"bytes="] || [range containsString:@","]) return 200;
    NSArray<NSString *> *parts = [[range substringFromIndex:6] componentsSeparatedByString:@"-"];
    uint64_t a = 0, b = 0;
    *length = 0;
    if (!size || parts.count != 2) return 416;
    if (!parts[0].length) {
        if (!WMDecimal(parts[1], &b) || !b) return 416;
        *length = MIN(b, size);
        *start = size - *length;
    } else {
        if (!WMDecimal(parts[0], &a) || a >= size) return 416;
        b = size - 1;
        if (parts[1].length && (!WMDecimal(parts[1], &b) || b < a)) return 416;
        *start = a;
        *length = MIN(b, size - 1) - a + 1;
    }
    return 206;
}

- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)task {
    (void)webView;
    NSURLRequest *request = task.request;
    NSString *base = self.baseDir;
    NSBlockOperation *op = [NSBlockOperation new];
    [self.tasks setObject:op forKey:task];
    __weak NSBlockOperation *weakOp = op;
    [op addExecutionBlock:^{
        NSBlockOperation *read = weakOp;
        if (!read || read.cancelled) return;
        void (^fail)(NSInteger) = ^(NSInteger code) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([self.tasks objectForKey:task] != read) return;
                [self.tasks removeObjectForKey:task];
                [task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:code userInfo:nil]];
            });
        };
        NSURL *url = request.URL;
        NSString *rel = url.path;
        while ([rel hasPrefix:@"/"]) rel = [rel substringFromIndex:1];
        if (!rel.length) rel = @"index.html";
        NSString *root = base.stringByResolvingSymlinksInPath;
        NSString *path = [root stringByAppendingPathComponent:rel].stringByResolvingSymlinksInPath;
        if (!root.length || ![path hasPrefix:[root stringByAppendingString:@"/"]]) {
            fail(NSURLErrorNoPermissionsToReadFile);
            return;
        }
        NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:path];
        struct stat st;
        if (!file || fstat(file.fileDescriptor, &st) || !S_ISREG(st.st_mode) || st.st_size < 0) {
            fail(NSURLErrorFileDoesNotExist);
            return;
        }
        uint64_t size = st.st_size, start, left;
        NSInteger status = WMFileRange([request valueForHTTPHeaderField:@"Range"], size, &start, &left);
        NSString *mime = [WMFileSchemeHandler mimeTypeForPath:path];
        BOOL text = [mime hasPrefix:@"text/"] || [mime isEqualToString:@"application/javascript"] || [mime isEqualToString:@"application/json"];
        NSMutableDictionary *headers = [@{
            @"Content-Type": text ? [mime stringByAppendingString:@"; charset=utf-8"] : mime,
            @"Content-Length": @(left).stringValue,
            @"Accept-Ranges": @"bytes", @"Access-Control-Allow-Origin": @"*"
        } mutableCopy];
        if (status == 206)
            headers[@"Content-Range"] = [NSString stringWithFormat:@"bytes %@-%@/%@", @(start), @(start + left - 1), @(size)];
        if (status == 416)
            headers[@"Content-Range"] = [NSString stringWithFormat:@"bytes */%@", @(size)];
        if (start && ![file seekToOffset:start error:NULL]) { fail(NSURLErrorCannotOpenFile); return; }
        NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
        dispatch_sync(dispatch_get_main_queue(), ^{
            if (!read.cancelled) [task didReceiveResponse:response];
        });
        if ([request.HTTPMethod isEqualToString:@"HEAD"]) left = 0;
        while (left && !read.cancelled) {
            @autoreleasepool {
                NSData *data = [file readDataUpToLength:(NSUInteger)MIN(left, 256ULL * 1024) error:NULL];
                if (!data.length) { fail(NSURLErrorCannotDecodeRawData); return; }
                left -= data.length;
                dispatch_sync(dispatch_get_main_queue(), ^{
                    if (!read.cancelled) [task didReceiveData:data];
                });
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.tasks objectForKey:task] != read) return;
            [self.tasks removeObjectForKey:task];
            [task didFinish];
        });
    }];
    [self.reads addOperation:op];
}
- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)task {
    (void)webView;
    [[self.tasks objectForKey:task] cancel];
    [self.tasks removeObjectForKey:task];
}
@end
