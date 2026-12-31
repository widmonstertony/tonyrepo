"""Run production preferences code with isolated storage and no device notifications."""
from pathlib import Path
import subprocess, tempfile

root=Path(__file__).resolve().parents[1]
settings=(root/'prefs/WMSettingsBundle.m').read_text()
tweak=(root/'tweak/WallpaperMachine.m').read_text()
app=(root/'app/Sources/Library/WallpaperLibraryStore.swift').read_text()
for key in ('pauseDuringVirtualMac','pauseDuringGameMode'):
    assert f'if (d[@"{key}"]) p.{key} = [d[@"{key}"] boolValue];' in tweak
    assert f'dict["{key}"] = settings.{key}' in app and f's.{key} = v' in app
toggles=settings[settings.index('    NSArray *toggles'):settings.index('    for (NSArray *row in toggles)')]
policy=tweak[tweak.index('    BOOL globalPause ='):tweak.index('    gStageCovered = !globalPause')]
test=r'''
#import <Foundation/Foundation.h>
#include <assert.h>
static NSString *kWMPrefsPath;
static int changes, reloads;
static const char *kWMNotifChanged="changed", *kWMNotifReload="reload";
static void notify_post(const char *name) {
    if (name==kWMNotifChanged) changes++;
    if (name==kWMNotifReload) reloads++;
}
''' + settings[settings.index('static NSMutableDictionary *WMLoadPrefs'):settings.index('static id wm_readPref')] + '''
static BOOL paused(BOOL vm, BOOL game, BOOL isVM, BOOL gm, BOOL locked) {
    struct {BOOL enabled,pauseDuringVirtualMac,pauseDuringGameMode,pauseInLowPowerMode;} gPrefs={YES,vm,game,NO};
    BOOL wmBlank=NO, gScreenOn=YES,lpm=NO;
''' + policy + '''
    return globalPause;
}
int main(int argc,char **argv) {@autoreleasepool {
    kWMPrefsPath=@(argv[1]);
''' + toggles + '''
    NSString *vm=nil,*gm=nil;
    for(NSArray *t in toggles){
        if([t[0] isEqual:@"运行 VirtualMac 时暂停"]) {assert(!vm && [t[2] boolValue]);vm=t[1];}
        if([t[0] isEqual:@"游戏模式下暂停"]) {assert(!gm && [t[2] boolValue]);gm=t[1];}
    }
    assert([vm isEqual:@"pauseDuringVirtualMac"] && [gm isEqual:@"pauseDuringGameMode"]);
    NSDictionary *old=@{vm:@NO,@"activeWallpaperName":@"original"};
    assert([old writeToFile:kWMPrefsPath atomically:YES]);
    WMSavePref(gm,@YES);
    assert(![WMLoadPrefs()[vm] boolValue] && [WMLoadPrefs()[gm] boolValue]);
    WMSavePref(vm,@YES);WMSavePref(gm,@NO);
    assert([WMLoadPrefs()[vm] boolValue] && ![WMLoadPrefs()[gm] boolValue]);
    for(int a=0;a<4;a++) {
        WMSavePref(vm,@(!!(a&1)));WMSavePref(gm,@(!!(a&2)));
        NSDictionary *d=WMLoadPrefs();
        assert([d[@"activeWallpaperName"] isEqual:@"original"]);
        for(int ctx=0;ctx<8;ctx++) {
            BOOL pause=paused([d[vm] boolValue],[d[gm] boolValue],!!(ctx&1),!!(ctx&2),!!(ctx&4));
            assert(pause==(!(ctx&4) && (ctx&a)!=0));
        }
    }
    assert(changes==11 && reloads==0);
    WMSavePref(@"enabled",@NO);assert(changes==11 && reloads==1);
    puts("PASS independent wallpaper switches, legacy preferences, 32 pause cases, one notification per write");
}}
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'switches.m'
    p.write_text(test)
    subprocess.run(['clang','-fobjc-arc','-framework','Foundation',p,'-o',p.with_suffix('')],check=True)
    subprocess.run([p.with_suffix(''),p.with_suffix('.plist')],check=True)
