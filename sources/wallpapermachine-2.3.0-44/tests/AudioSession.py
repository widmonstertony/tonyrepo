"""Exercise the daemon's deferred release with a fake audio device and queue."""
from pathlib import Path
import subprocess
import tempfile

source = (Path(__file__).resolve().parents[1]/'daemon/wallpapermachined.m').read_text()
release = source[source.index('- (void)releasePausedAudio:'):source.index('- (void)setScenePaused:(BOOL)paused {')]
configure = source[source.index('- (void)configureAudioSessionMuted:(BOOL)muted {'):source.index('// The two CAContext endpoints')]
stub = r'''
#import <Foundation/Foundation.h>
static unsigned outputs, activated, deactivated;
static uint64_t owe_ios_audio_activity(unsigned field) { assert(field==3); return outputs; }
static dispatch_block_t pending;
#define dispatch_after(t,q,b) do { assert(!pending); pending=[b copy]; } while (0)
static void tick(void) {
    assert(pending);
    dispatch_block_t run=pending;
    pending=nil;
    run();
}
#define AVAudioSession WMTestAudioSession
#define AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation 1
#define AVAudioSessionCategoryPlayback @"playback"
#define AVAudioSessionCategoryOptionMixWithOthers 1
@interface AVAudioSession : NSObject
@end
@implementation AVAudioSession
+ (instancetype)sharedInstance { return [self new]; }
- (BOOL)setActive:(BOOL)value withOptions:(NSUInteger)options error:(NSError **)error {
    assert(!outputs && !value); ++deactivated; return YES;
}
- (BOOL)setCategory:(NSString *)category withOptions:(NSUInteger)options error:(NSError **)error { return YES; }
- (BOOL)setActive:(BOOL)value error:(NSError **)error { assert(value); ++activated; return YES; }
@end
@interface WMSceneDaemonController : NSObject
@property(nonatomic) BOOL paused, audioSessionReady;
@property(nonatomic) NSUInteger audioReleaseGeneration;
@property(nonatomic) NSInteger audioSessionError;
- (void)configureAudioSessionMuted:(BOOL)muted;
@end
@implementation WMSceneDaemonController
'''
cases = r'''
@end
int main(void) {
    @autoreleasepool {
        WMSceneDaemonController *s=[WMSceneDaemonController new];
        [s configureAudioSessionMuted:NO];
        s.paused=YES;
        outputs=1;
        [s releasePausedAudio:s.audioReleaseGeneration afterMS:120];
        for (int i=0;i<6;i++) tick();
        assert(!deactivated && s.audioSessionReady);
        outputs=0;
        tick();
        assert(!pending && deactivated==1 && !s.audioSessionReady);
        [s configureAudioSessionMuted:NO];
        [s releasePausedAudio:s.audioReleaseGeneration afterMS:120];
        s.paused=NO;
        [s configureAudioSessionMuted:NO];
        // A second pause may have already arrived when the first fires.
        s.paused=YES;
        tick();
        assert(!pending && activated==2 && deactivated==1 && s.audioSessionReady);
        [s releasePausedAudio:s.audioReleaseGeneration afterMS:120];
        [s configureAudioSessionMuted:YES];
        [s configureAudioSessionMuted:NO];
        tick();
        assert(!pending && activated==3 && deactivated==2 && s.audioSessionReady);
        puts("PASS delayed stop, rapid resume and stale release after scene reload");
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    test=Path(tmp)/'test.m'
    test.write_text(stub+release+configure+cases)
    exe=Path(tmp)/'test'
    subprocess.run(['clang','-Wall','-Werror','-fobjc-arc','-framework','Foundation',test,'-o',exe],check=True)
    subprocess.run([exe],check=True)
