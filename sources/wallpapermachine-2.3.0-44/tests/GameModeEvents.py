"""Check the wallpaper listener lifecycle with local fake notifications."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

tweak = (Path(__file__).resolve().parents[1]/'tweak/WallpaperMachine.m').read_text()
listen = tweak[tweak.index('static int wmGameToken'):tweak.index('static BOOL WMIsStageManagerEnabled(void) {')]
assert 'BOOL gm = !locked && gPrefs.pauseDuringGameMode && WMIsGameModeEngaged();' in tweak
program = r'''
#import <Foundation/Foundation.h>
#import <assert.h>
#define NOTIFY_STATUS_OK 0
static int registrations, cancels, checks;
static BOOL gScreenOn=YES, failRead=NO;
static struct {BOOL pauseDuringGameMode;} gPrefs = {YES};
static void WMReconcilePlayback(void) {checks++;}
static uint64_t state;
static void (^event)(int);
static int notify_register_dispatch(const char *name,int *token,dispatch_queue_t q,void (^block)(int)) {
    assert(strcmp(name,"com.tony.gamemode.daemon.state")==0 && q==dispatch_get_main_queue());
    *token=++registrations;
    event=block;
    return 0;
}
static int notify_cancel(int token){assert(token==registrations);cancels++;return 0;}
static int notify_get_state(int token,uint64_t *out){assert(token==registrations);*out=state;return failRead;}
''' + listen + '''
int main(){ @autoreleasepool {
    for (int n=0;n<1000;n++){
        state=n%4;
        assert(WMIsGameModeEngaged()==!!(state&2));
    }
    assert(registrations==1 && !cancels && !checks);
    event(1);assert(checks==1);
    gScreenOn=NO;event(1);
    gScreenOn=YES;gPrefs.pauseDuringGameMode=NO;event(1);
    assert(checks==1);
    gPrefs.pauseDuringGameMode=YES;
    failRead=YES;assert(!WMIsGameModeEngaged() && cancels==1);
    failRead=NO;state=2;assert(WMIsGameModeEngaged() && registrations==2);
    event(1);assert(checks==1);
    event(2);assert(checks==2);
    puts("PASS wallpaper game state subscription, 1000 reads, toggle, screen off, invalidation, stale callbacks");
}}
'''
with TemporaryDirectory() as temp:
    p=Path(temp)/'notify.m'
    p.write_text(program)
    subprocess.run(['clang','-fobjc-arc','-framework','Foundation',p,'-o',p.with_suffix('')],check=True)
    subprocess.run([p.with_suffix('')],check=True)
