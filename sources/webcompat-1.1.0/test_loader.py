"""Exercise the actual initializer and scripts in a local blank macOS WKWebView."""
from pathlib import Path
import tempfile,subprocess
root=Path(__file__).resolve().parent
with tempfile.TemporaryDirectory() as d:
    tmp=Path(d)
    src=(root/'Loader.m').read_text().replace('os.majorVersion < 16 || os.majorVersion > 17','NO')
    src=src.replace('__attribute__((constructor)) static void TWStart', 'static void TWStart')
    src=src[:src.index('        NSString *bundle=')]+src[src.index('        Attach(@selector'):]
    src=src.replace('static dispatch_once_t once;', 'static dispatch_once_t once;')
    src=src.replace('for (uint32_t i=0, count=', 'if (getenv("TW_EXISTING")) return;\n        for (uint32_t i=0, count=')
    for key,fn in [('TWEarly','A_1_SharedWorker161.js'),('TWCompat','A_2_WebCompat16.js')]:
        data=(root/'scripts'/fn).read_bytes()
        with (tmp/'Embedded.h').open('a') as h:
            h.write(f'static const unsigned char {key}Data[] = {{'+','.join(map(str,data))+'};\\n'.replace('\\n','\n'))
            h.write(f'#define {key} [[NSString alloc] initWithBytes:{key}Data length:sizeof({key}Data) encoding:NSUTF8StringEncoding]\n')
    src+="""
#import <AppKit/AppKit.h>
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        TWStart();
        WKWebViewConfiguration *c=[WKWebViewConfiguration new];
        c.websiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;
        WKUserScript *before=[[WKUserScript alloc] initWithSource:@"window.before=true;Promise.withResolvers=undefined;Object.groupBy=undefined;" injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO];
        [c.userContentController addUserScript:before];
        WKWebView *w=[[WKWebView alloc] initWithFrame:CGRectMake(0,0,300,200) configuration:c];
        WKWebView *other=[[WKWebView alloc] initWithFrame:CGRectZero configuration:c];
        int expected=getenv("TW_EXISTING")?1:2;
        if (!other || c.userContentController.userScripts.count!=expected || w.configuration.userContentController.userScripts.count!=expected) return 2;
        [w loadHTMLString:@"<html><script>window.test=!!window.before && window.__tonyWebCompatInstalled && typeof Promise.withResolvers=='function' && Object.groupBy([1,2],x=>x)[1][0]==1;</script></html>" baseURL:nil];
        NSDate *until=[NSDate dateWithTimeIntervalSinceNow:12];
        while (w.loading && until.timeIntervalSinceNow>0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        [w evaluateJavaScript:@"[!!window.test, !!window.before]" completionHandler:^(id val,NSError *err) {
            if (err || !val || ![val[1] boolValue] || [val[0] boolValue]!=(expected==2)) exit(3);
            puts(expected==1?"PASS external loader deferral":"PASS embedded WKWebView document start, shared controller and API shims");
            exit(0);
        }];
        [NSRunLoop.currentRunLoop runUntilDate:until];
        return 4;
    }
}
"""
    (tmp/'main.m').write_text(src)
    subprocess.run(['xcrun','clang','-framework','Foundation','-framework','AppKit','-framework','WebKit','-fobjc-arc',tmp/'main.m','-o',tmp/'test'],check=True)
    import os
    for env in [dict(os.environ,TW_EXISTING='yes'),os.environ]:
        subprocess.run([tmp/'test'],env=env,check=True,timeout=20)
