from pathlib import Path
import plistlib,tempfile,subprocess
root=Path('.') if Path('app/Madeira').is_dir() else Path('Madeira')
a=root/'app/Madeira'
app=(a/'MadeiraApp.swift').read_text()
d=(root/'build/win32u-unix/driver_ios.c').read_text()
s=(a/'IOSDisplayShim.m').read_text()
w=(a/'Winios/Winios.m').read_text()
p=plistlib.loads((a/'Info.plist').read_bytes())
assert p['UIApplicationSceneManifest']['UIApplicationSupportsMultipleScenes'] is True
assert len(set(p['UISupportedInterfaceOrientations~ipad']))==4
assert 'WinPadSkySceneDelegate.self' in app and 'cfg.delegateClass' in app
assert 'ContentView()' not in app[app.index('final class WinPadSkySceneDelegate'):]
assert 'WinPadSkyPane.current?.embed()' in app
assert 'dialogs.setAffineTransform(surface.transform)' in app and 'touch.location(in: surface)' in app
assert 'winpad_stage_commit(hwnd)' in s and 'stagePlace(key,l);' in w
assert 'winpad_scene_focus(2)' in app and 'releaseTouches()' in app
src=r'''
#include <assert.h>
#include <stdbool.h>
#include <stdlib.h>
typedef unsigned long HWND;
typedef int BOOL;
typedef unsigned DWORD;
static unsigned ios_sky_pid=20;
static HWND foreground,mockPopup;
static int minimized,restore;
#define GWL_STYLE 0
#define WS_MINIMIZE 1
#define SW_SHOWNOACTIVATE 4
#define SW_RESTORE 9
#define tony_class_is(hwnd,name,len) ((hwnd)==((len)==13?2:1))
#define winios_is_sky_process() 1
static int get_window_thread(HWND hwnd,DWORD*pid){if(pid)*pid=hwnd==1?10:20;return hwnd>0 && hwnd<4;}
#define get_window_long(hwnd,k) ((hwnd)==1&&minimized)
#define NtUserShowWindowAsync(h,cmd) (restore=(cmd))
#define NtUserGetForegroundWindow() foreground
#define is_window_visible(h) 1
#define NtUserGetLastActivePopup(h) mockPopup
#define NtUserSetForegroundWindow(h) (foreground=(h))
''' +d[d.index('static HWND stage_game'):d.index('void winios_drv_sky_touch(')]+r'''
int main(void){
 unsetenv("MADEIRA_FEVER_SMALL_MAP");unsetenv("TONY_STAGE_SKY");
 assert(!winpad_sky_candidate(2));
 setenv("MADEIRA_FEVER_SMALL_MAP","1",1);
 assert(winpad_sky_candidate(2)&&!winpad_sky_candidate(1));
 setenv("TONY_STAGE_SKY","0",1);assert(!winpad_sky_candidate(2));
 stage_fever=1;winpad_stage_commit(2);foreground=2;
 assert(!winpad_stage_owned(1)&&winpad_stage_owned(2)&&winpad_stage_owned(3));
 minimized=1;winpad_drv_focus(2);assert(restore==4&&foreground==2);
 minimized=0;winpad_drv_focus(0);assert(foreground==1);
 mockPopup=3;winpad_drv_focus(1);assert(foreground==3);
 mockPopup=0;winpad_drv_focus(1);assert(foreground==3);
 foreground=1;winpad_drv_focus(1);assert(foreground==2);
}
'''
with tempfile.TemporaryDirectory() as tmp:
 f=Path(tmp)/'focus.c';f.write_text(src)
 subprocess.run(['cc',str(f),'-fsanitize=address,undefined','-o',tmp+'/focus'],check=True)
 subprocess.run([tmp+'/focus'],check=True)
print('PASS manifest, stage routing, modal focus, launcher restoration, fallback flag')
