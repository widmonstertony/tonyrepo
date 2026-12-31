"""Compile the actual wmfile handler; exercise main-queue cancellation and ranges."""
import pathlib, subprocess, tempfile, sys
root = pathlib.Path(__file__).resolve().parents[1]
source = root/'app/Sources/Bridge/WMFileSchemeHandler.m'
handler = '#import "' + str(source) + '"'
program = r'''
#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
#import <sys/stat.h>
#import <assert.h>
''' + handler + r'''
@interface Task : NSObject<WKURLSchemeTask>
@property(nonatomic, copy) NSURLRequest *request;
@property NSHTTPURLResponse *response;
@property NSData *expected;
@property WMFileSchemeHandler *handler;
@property NSUInteger total, count, stopAt;
@property BOOL done, failed;
@end
@implementation Task
- (void)didReceiveResponse:(NSURLResponse*)r {
    assert([NSThread isMainThread] && !_response && !_done);
    _response=(id)r;
    if (_stopAt==1) [_handler webView:(WKWebView *)(id)_handler stopURLSchemeTask:self];
}
- (void)didReceiveData:(NSData*)d {
    assert([NSThread isMainThread] && _response && !_done && _stopAt!=1);
    assert(d.length && d.length<=262144 && _total+d.length<=_expected.length);
    assert(!memcmp(d.bytes,(const char*)_expected.bytes+_total,d.length));
    ++_count;_total+=d.length;
    if (_stopAt==2) {assert(_count==1);[_handler webView:(WKWebView *)(id)_handler stopURLSchemeTask:self];}
}
- (void)didFinish {assert(!_stopAt && !_done && _response);_done=YES;}
- (void)didFailWithError:(NSError*)e {assert(!_stopAt && !_done);_done=YES;_failed=YES;}
@end
static void check(WMFileSchemeHandler *h,NSString *file,NSString *range,int status,NSData *expect,int stop) {
    Task *t=[Task new];t.handler=h;t.stopAt=stop;t.expected=expect;
    NSURL *url=[NSURL URLWithString:[@"wmfile://local/" stringByAppendingString:
        [file stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet]]];
    NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:url];
    if ([range isEqual:@"HEAD"])req.HTTPMethod=range;
    else if (range) [req setValue:range forHTTPHeaderField:@"Range"];
    t.request=req;
    [h webView:(WKWebView *)(id)h startURLSchemeTask:t];
    if(stop==3)[h webView:(WKWebView *)(id)h stopURLSchemeTask:t];
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:10];
    while((h.tasks.count || h.reads.operationCount) && end.timeIntervalSinceNow>0)
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.002]];
    assert(!h.tasks.count && !h.reads.operationCount);
    if(stop){assert(!t.done && (stop!=2 || t.count==1));return;}
    assert(t.done && t.failed==(status==0) && t.response.statusCode==status && t.total==expect.length);
    if(status==206)assert([t.response valueForHTTPHeaderField:@"Content-Range"].length && t.response.expectedContentLength==expect.length);
}
int main(int argc,char **argv) {@autoreleasepool {
    WMFileSchemeHandler *h=[WMFileSchemeHandler new];
    h.baseDir=@(argv[1]);
    NSData *data=[NSData dataWithContentsOfFile:[h.baseDir stringByAppendingPathComponent:@"index.html"]];
    check(h,@"",nil,200,data,0);
    check(h,@"",@"HEAD",200,nil,0);
    check(h,@"",@"bytes=256-524688",206,[data subdataWithRange:NSMakeRange(256,524433)],0);
    check(h,@"",@"bytes=524288-",206,[data subdataWithRange:NSMakeRange(524288,data.length-524288)],0);
    check(h,@"",@"bytes=-33",206,[data subdataWithRange:NSMakeRange(data.length-33,33)],0);
    for (NSString *r in @[@"bytes=9999999-",@"bytes=8-1",@"bytes=-0",@"bytes=18446744073709551616-"])
        check(h,@"",r,416,nil,0);
    check(h,@"",@"bytes=0-2,4-8",200,data,0);
    check(h,@"outside",nil,0,nil,0);
    check(h,@"missing",nil,0,nil,0);
    for(int i=1;i<=3;++i)check(h,@"",nil,200,data,i);
    if(argc==3){
        h.baseDir=@(argv[2]);NSUInteger count=0,bytes=0;
        for(NSString *f in [NSFileManager.defaultManager enumeratorAtPath:h.baseDir])@autoreleasepool {
            NSString *p=[h.baseDir stringByAppendingPathComponent:f];
            BOOL dir=NO;if(![NSFileManager.defaultManager fileExistsAtPath:p isDirectory:&dir] || dir)continue;
            NSData *d=[NSData dataWithContentsOfFile:p options:NSDataReadingMappedAlways error:NULL];
            assert(d); check(h,f,nil,200,d,0);count++;bytes+=d.length;
        }
        printf("Files %lu bytes %lu\n",count,bytes);
    }
    puts("PASS wmfile byte ranges, chunk boundaries, cancellation, symlinks, HEAD");
}}
'''
if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as d:
        p=pathlib.Path(d)
        (p/'test.m').write_text(program)
        (p/'web').mkdir()
        (p/'web/index.html').write_bytes(bytes(range(255))*3000)
        (p/'web/outside').symlink_to(p/'test.m')
        subprocess.run(['clang','-fobjc-arc','-framework','WebKit','-framework','Foundation',p/'test.m','-o',p/'test'],check=True)
        subprocess.run([p/'test',p/'web',*[pathlib.Path(x).resolve() for x in sys.argv[1:]]],check=True)
