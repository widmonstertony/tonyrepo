"""Exercise the shared preference reader without changing device preferences."""
from pathlib import Path
import subprocess, tempfile
with tempfile.TemporaryDirectory() as work:
    root = Path(work)
    source = Path(__file__).with_name("src") / "WBPreferenceRead.h"
    (root / "WBPreferenceRead.h").write_bytes(source.read_bytes())
    (root / "Release.h").write_text('''#import <Foundation/Foundation.h>
#define WB_PREFS_PATH "canonical.plist"
#define WB_PREFS_JB_PATH "mirror.plist"
#define WB_DOMAIN CFSTR("com.tony.windowboost.test-only")
''')
    (root / "test.m").write_text('''#import "WBPreferenceRead.h"
int main(void) { @autoreleasepool {
    NSString *key=@"FreeResizeGrid";
    assert(WBPrefValue(WBPrefsSnapshot(),key)==nil);
    [@{key:@YES} writeToFile:@WB_PREFS_PATH atomically:YES];
    [@{key:@NO,@"KeepLeftStrip":@YES} writeToFile:@WB_PREFS_JB_PATH atomically:YES];
    NSDictionary *d=WBPrefsSnapshot();
    assert([WBPrefValue(d,key) boolValue]);
    assert([WBPrefValue(d,@"KeepLeftStrip") boolValue]);
    [@{key:@NO} writeToFile:@WB_PREFS_PATH atomically:YES];
    [@{key:@YES} writeToFile:@WB_PREFS_JB_PATH atomically:YES];
    assert([WBPrefValue(WBPrefsSnapshot(),key) isEqual:@NO]);
    [NSFileManager.defaultManager removeItemAtPath:@WB_PREFS_PATH error:NULL];
    assert([WBPrefValue(WBPrefsSnapshot(),key) isEqual:@YES]);
} return 0; }
''')
    subprocess.run(["clang", "-fobjc-arc", "-framework", "Foundation", "test.m", "-o", "test"], cwd=root, check=True)
    subprocess.run(["./test"], cwd=root, check=True)
    print("PASS canonical overrides, mirror fallback, explicit off and absent values")
