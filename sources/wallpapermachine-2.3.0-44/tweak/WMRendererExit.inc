// Only watch the installed renderer. One nonblocking kqueue, polled by the
// existing reconciliation timer. No screen data, touches or app history.
#import <sys/event.h>
#import <dlfcn.h>
static void WMObserveRenderer(pid_t candidate) {
    static int fd=-1;
    static pid_t watched;
    static CFTimeInterval start;
    static NSUInteger exits;
    static int lastError;
    static uint32_t flags;
    static int64_t status;
    static double lastDuration;
    if (fd>=0) {
        struct kevent ev;
        struct timespec zero={0,0};
        int count=kevent(fd,NULL,0,&ev,1,&zero);
        if (count>0 && ev.ident==(uintptr_t)watched && (ev.fflags&NOTE_EXIT)) {
            flags=ev.fflags;
            status=ev.data;
            lastDuration=CACurrentMediaTime()-start;
            exits++;
            close(fd);fd=-1;
        } else if (!candidate || watched==candidate) return;
        else {close(fd);fd=-1;}
    }
    if (candidate<=1 || candidate==watched) return;
    typedef int (*PathForPID)(int,void *,uint32_t);
    PathForPID getPath=(PathForPID)dlsym(RTLD_DEFAULT,"proc_pidpath");
    char path[4096]={0};
    if (!getPath || getPath(candidate,path,sizeof(path))<=0 ||
        ![[NSString stringWithUTF8String:path] hasSuffix:@"/usr/libexec/wallpapermachined"]) return;
    watched=candidate;
    start=CACurrentMediaTime();
    fd=kqueue();
    lastError=fd<0 ? errno : 0;
    if (fd>=0) {
        struct kevent change;
        EV_SET(&change,candidate,EVFILT_PROC,EV_ADD|EV_ENABLE|EV_ONESHOT,
               NOTE_EXIT|NOTE_EXIT_DETAIL|NOTE_EXITSTATUS,0,NULL);
        if (kevent(fd,&change,1,NULL,0,NULL)<0) {
            lastError=errno;
            close(fd);fd=-1;
        }
    }
    NSDictionary *summary=@{@"exits":@(exits),@"flags":@(flags),@"status":@(status),
        @"observedSeconds":@(lastDuration),@"watchError":@(lastError),@"pid":@(candidate)};
    [summary writeToFile:@"/tmp/wm_renderer_exit.plist" atomically:YES];
}
