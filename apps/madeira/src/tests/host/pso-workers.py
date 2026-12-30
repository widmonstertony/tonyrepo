"""Exercise the actual prebuild queue under pthreads, with delayed and stale wakes."""
from pathlib import Path
import subprocess,tempfile
src=(Path(__file__).resolve().parents[2]/"madeira-d3d12/src/pe/madeira_d3d12.c").read_text()
with tempfile.TemporaryDirectory() as d:
    c=Path(d)/"stress.c"
    c.write_text(r"""
#include <pthread.h>
#include <assert.h>
#include <stdio.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
typedef pthread_mutex_t SRWLOCK;
#define SRWLOCK_INIT PTHREAD_MUTEX_INITIALIZER
#define AcquireSRWLockExclusive pthread_mutex_lock
#define ReleaseSRWLockExclusive pthread_mutex_unlock
typedef int LONG;
typedef int HANDLE;
#define InterlockedDecrement(p) __sync_sub_and_fetch(p,1)
#define SetEvent(e) ((void)(e))
struct mad_pso { int is_compute, visits; };
static void compile(struct mad_pso *p){
    if (((unsigned long)p & 127)==0) usleep(12);
    assert(__sync_fetch_and_add(&p->visits,1)==0);
}
#define mad_cpso_realize compile
#define mad_pso_realize compile
""" + src[src.index("static SRWLOCK g_pb_lock"):src.index("static DWORD WINAPI mad_prebuild_worker")] + r"""
static int done;
static void *wake(void *arg) {
    while (!__atomic_load_n(&done,__ATOMIC_ACQUIRE)) {
        mad_prebuild_run((int)(long)arg);
        usleep(5);
    }
    return 0;
}
int main(void){
    pthread_t threads[3]; unsigned masks=0; int total=0;
    for(long t=0;t<3;++t) assert(!pthread_create(&threads[t],0,wake,(void*)(t+1)));
    for(int b=0;b<1400;++b){
        int n=2+(b*23)%255;
        struct mad_pso *p=calloc(n,sizeof(*p));
        pthread_mutex_lock(&g_pb_lock);
        for(int i=0;i<n;++i){p[i].is_compute=i%2; g_pb_jobs[i]=p+i;}
        g_pb_next=0;g_pb_count=n;g_pb_mask=0;
        __atomic_store_n(&g_pb_remaining,n,__ATOMIC_RELEASE);
        pthread_mutex_unlock(&g_pb_lock);
        mad_prebuild_run(0);
        while(__atomic_load_n(&g_pb_remaining,__ATOMIC_ACQUIRE)) usleep(5);
        pthread_mutex_lock(&g_pb_lock);
        assert(g_pb_next==n);g_pb_count=0;masks|=g_pb_mask;
        pthread_mutex_unlock(&g_pb_lock);
        for(int i=0;i<n;++i) assert(p[i].visits==1);
        total+=n; free(p);
    }
    __atomic_store_n(&done,1,__ATOMIC_RELEASE);
    for(int i=0;i<3;++i)pthread_join(threads[i],0);
    assert(masks==15);printf("PASS 1400 batches, %d jobs, mask=%x\n",total,masks);
}
""")
    subprocess.run(["cc","-pthread","-O2",str(c),"-o",str(c.with_suffix(""))],check=True)
    subprocess.run([str(c.with_suffix(""))],check=True,timeout=30)
