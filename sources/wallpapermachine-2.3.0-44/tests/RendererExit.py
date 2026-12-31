"""Validate the nonblocking observer against a normal local child exit."""
from pathlib import Path
import subprocess,tempfile
inc=(Path(__file__).resolve().parents[1]/'tweak/WMRendererExit.inc').read_text()
with tempfile.TemporaryDirectory() as tmp:
    temp=Path(tmp)
    daemon=temp/'usr/libexec/wallpapermachined'
    daemon.parent.mkdir(parents=True)
    proc=temp/'child.c'
    proc.write_text('#include <unistd.h>\nint main(void){usleep(400000);return 3;}')
    subprocess.run(['clang',proc,'-o',daemon],check=True)
    fn=temp/'summary.plist'
    code='''#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <unistd.h>
#import <spawn.h>
#import <sys/wait.h>
extern char **environ;
''' + inc.replace('/tmp/wm_renderer_exit.plist',str(fn)) + '''
static pid_t child(char *exec) {
    pid_t pid=0;
    char *args[]={exec,NULL};
    assert(!posix_spawn(&pid,exec,NULL,NULL,args,environ));
    usleep(50000);
    WMObserveRenderer(pid);
    int status=0;
    assert(waitpid(pid,&status,0)==pid && WEXITSTATUS(status)==3);
    WMObserveRenderer(0);
    return pid;
}
int main(int argc,char **argv) {
    @autoreleasepool {
        WMObserveRenderer(getpid());
        assert(![[NSFileManager defaultManager] fileExistsAtPath:@(argv[2])]);
        child(argv[1]);child(argv[1]);
        NSDictionary *result=[NSDictionary dictionaryWithContentsOfFile:@(argv[2])];
        NSLog(@"%@",result);
        assert([result[@"exits"] intValue]==1 && ![result[@"watchError"] intValue]);
        int status=[result[@"status"] intValue];assert(WEXITSTATUS(status)==3);
        puts("PASS verified renderer-only exit, zero-time polling, reattach");
    }
}
'''
    f=temp/'observer.m'
    f.write_text(code)
    test=temp/'observer'
    subprocess.run(['clang','-Wall','-fobjc-arc','-framework','Foundation','-framework','QuartzCore',f,'-o',test],check=True)
    subprocess.run([test,daemon,fn],check=True)
