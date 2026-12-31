"""Compile the real GameMode foreground lookup and state publisher with test doubles."""
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

src=Path(__file__).resolve().parent/'src'
daemon=(src/'gamemoded.m').read_text()
functions=daemon[daemon.index('static void GMPublishState(void)'):daemon.index('static void GMRestoreAllPriorities(void)')]
test=r'''
#import <Foundation/Foundation.h>
#import "GMInstalledGames.h"
static NSArray<NSDictionary *> *GMExtraGames;
@interface TestApp : NSObject
@property(nonatomic,copy) NSString *bundleIdentifier;
@property(nonatomic,strong) NSNumber *genreID;
@property(nonatomic,copy) NSURL *bundleURL;
@end
@implementation TestApp
- (NSString *)applicationType {return @"User";}
@end
#import <unistd.h>
enum { BKSAppStateForegroundRunning=8, NOTIFY_STATUS_OK=0 };
static struct { GMMode mode; bool game_enabled[GM_KNOWN_GAME_COUNT]; } GMCurrentConfig;
static NSString *front;
@interface TestMonitor : NSObject
@end
@implementation TestMonitor
- (unsigned)applicationStateForApplication:(NSString *)bid {
    return [bid isEqualToString:front] ? 8 : 0;
}
- (NSDictionary *)applicationInfoForApplication:(NSString *)bid {
    assert([bid isEqualToString:front]);
    return @{@"SBApplicationStateProcessIDKey": @456};
}
@end
static id GMStateMonitor;
static int GMStateToken=1,GMCountToken=-1,GMPidToken=-1,GMBoostedGamePID;
static NSDictionary *GMThrottledOrigPrios;
static bool GMEngaged;
static unsigned posts;
static uint64_t state;
static void GMWriteStatusPlist(void){}
static int notify_set_state(int token, uint64_t s){assert(token==GMStateToken); state=s; return 0;}
static int notify_post(const char *name){
    assert(!strcmp(name,GM_STATE));
    assert(!!(state&GM_STATE_ENGAGED)==GMEngaged);
    ++posts;
    return 0;
}
''' +functions+ r'''
int main(void) { @autoreleasepool {
    GMStateMonitor=[TestMonitor new];
    GMCurrentConfig.mode=GM_MODE_AUTO;
    for(int i=0;i<GM_KNOWN_GAME_COUNT;i++)
        GMCurrentConfig.game_enabled[i]=!strcmp(kGMKnownGames[i].pref_key,"Game_HSR");
    for(NSString *game in @[@"com.miHoYo.hkrpg",@"com.HoYoverse.hkrpgoversea"]) {
        front=game;
        NSString *title=nil;
        pid_t pid=0;
        assert(GMFindForegroundGame(&title,&pid) && pid==456);
        assert([title isEqualToString:@"崩坏：星穹铁道"]);
    }
    front=@"com.miHoYo.hkrpg.extension";
    assert(!GMFindForegroundGame(NULL,NULL));
    memset(GMCurrentConfig.game_enabled,0,sizeof(GMCurrentConfig.game_enabled));
    front=@"com.miHoYo.hkrpg";
    assert(!GMFindForegroundGame(NULL,NULL));
    TestApp *app=[TestApp new];
    app.genreID=@6014;
    for (NSString *bid in @[@"com.miHoYo.hkrpg",@"com.miHoYo.Nap",@"com.kurogame.mingchao",
        @"com.supercell.magic.china",@"com.miHoYo.Yuanshen",@"com.tencent.smoba",@"com.tencent.tmgp.pubgmhd"]) {
        app.bundleIdentifier=bid;
        front=bid;
        assert(!GMCandidate(app,@{}));
        memset(GMCurrentConfig.game_enabled,1,sizeof(GMCurrentConfig.game_enabled));
        assert(GMFindForegroundGame(NULL,NULL));
        memset(GMCurrentConfig.game_enabled,0,sizeof(GMCurrentConfig.game_enabled));
        assert(!GMFindForegroundGame(NULL,NULL));
    }
    app.bundleIdentifier=@"com.apple.Preferences";assert(!GMCandidate(app,@{}));
    app.bundleIdentifier=@"org.example.game.cn";
    front=app.bundleIdentifier;
    NSDictionary *row=GMCandidate(app,@{});
    assert([row[@"on"] boolValue]);
    GMExtraGames=@[row];
    assert(GMFindForegroundGame(NULL,NULL));
    assert(![GMCandidate(app,@{row[@"key"]:@NO})[@"on"] boolValue]);
    app.genreID=@6016;
    assert(![GMCandidate(app,@{})[@"on"] boolValue]);
    app.genreID=nil;
    assert([GMCandidate(app,@{row[@"key"]:@YES})[@"on"] boolValue]);
    // Local metadata still identifies games that don't enable Game Center.
    NSURL *base=[NSURL fileURLWithPath:[NSFileManager.defaultManager currentDirectoryPath]];
    app.bundleURL=[base URLByAppendingPathComponent:@"Game.app"];
    NSURL *meta=[base URLByAppendingPathComponent:@"iTunesMetadata.plist"];
    assert(([@{@"softwareVersionBundleId":front,@"genreId":@"6014",@"gameCenterEnabled":@NO}
            writeToURL:meta atomically:YES]));
    assert([GMCandidate(app,@{})[@"on"] boolValue]);
    assert(![GMCandidate(app,@{row[@"key"]:@NO})[@"on"] boolValue]);
    app.bundleIdentifier=@"org.other.channel";
    assert(![GMCandidate(app,@{})[@"on"] boolValue]);
    for (int i=0;i<100;i++) {
        GMEngaged=(i>=10 && i<90);
        GMPublishState();
    }
    assert(posts==3);
    puts("PASS regional game lookup, PID, disabled toggle, exact matching and notification transitions");
}}
'''
with TemporaryDirectory() as tmp:
    f=Path(tmp)/'check.m'
    f.write_text(test)
    subprocess.run(['clang','-Wall','-Werror','-fobjc-arc','-framework','Foundation','-I',src,f,'-o',f.with_suffix('')],check=True)
    subprocess.run([f.with_suffix('')],cwd=tmp,check=True)
