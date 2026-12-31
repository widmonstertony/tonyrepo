"""Replay native UIKit pointer messages with a stale shared desktop cursor."""
from pathlib import Path
import subprocess,tempfile
root=Path('.') if Path('app/Madeira').is_dir() else Path('Madeira')
q=(root/'build/wineserver/queue_ios.c').read_text()
m=(root/'build/win32u-unix/message_ios.c').read_text()
d=(root/'build/win32u-unix/driver_ios.c').read_text()
w=(root/'app/Madeira/Winios/Winios.m').read_text()
def between(s,a,b):
 start=s.index(a)
 return s[start:s.index(b,start)]
assert 'native[slot]' in d and 'tony_class_is(hwnd,u"TgcMainWindow",13)' in d
assert '!skySurface && tonyFeverOwner' in w
assert 'setenv("SKY_NATIVE_RES"' in (root/'app/Madeira/Library.swift').read_text()
src=r'''
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#define LOWORD(v) ((v)&65535u)
#define HIWORD(v) (((v)>>16)&65535u)
#define MAKELONG(x,y) ((unsigned)(x)|((unsigned)(y)<<16))
enum {WM_POINTERUPDATE=0x245,WM_POINTERDOWN,WM_POINTERUP,WM_POINTERENTER=0x249,WM_POINTERLEAVE,
WM_MOUSEMOVE=512,WM_LBUTTONDOWN,WM_LBUTTONUP,IMDT_UNAVAILABLE=0,IMDT_TOUCH=4,IMO_HARDWARE=1,
POINTER_MESSAGE_FLAG_PRIMARY=8192,POINTER_MESSAGE_FLAG_NEW=1, WH_MOUSE_LL=14};
typedef int BOOL,timeout_t,user_handle_t;
struct hw_msg_source {int a,b;};
typedef struct {struct {int x,y;} cursor;} desktop_shm_t;
struct desktop {desktop_shm_t *shared;};
struct rectangle {int left,top,right,bottom;};
union hw_input {struct {unsigned msg,wparam,lparam;}hw;};
struct pointer {struct desktop*desktop;union hw_input input;int win,primary,entry;void*timeout;};
struct message {int win,msg;unsigned wparam,lparam;int x,y;} pool[64],out[64];
static int n,used;
#define get_tick_count() 1
#define get_user_full_handle(v) (v)
#define alloc_hardware_message(...) (&pool[used++])
#define send_hook_ll_message(...) 0
#define add_timeout_user(...) ((void*)1)
#define list_remove(x) ((void)0)
static void get_virtual_screen_rect(struct desktop *d,struct rectangle *r,int raw){*r=(struct rectangle){0,0,1440,900};}
static void queue_hardware_message(struct desktop*d,struct message*m,int always){
 if(m->msg>=512&&m->msg<=514){d->shared->cursor.x=m->x;d->shared->cursor.y=m->y;}
 m->x=d->shared->cursor.x;m->y=d->shared->cursor.y;out[n++]=*m;
}
''' + between(q,'static void queue_pointer_message( struct pointer *pointer, int repeated )\n{','static struct pointer *find_pointer_from_id')+r'''
struct MSG {unsigned wParam,lParam,message;void *hwnd;struct {int x,y;}pt;};
#define process_pointer_message(a,b,c) 1
static void receive(int idx,int x,int y,int touch){
 struct message e=out[idx];
 struct MSG record={e.wparam,e.lparam,e.msg,NULL,{e.x,e.y}},*msg=&record;
 struct client {struct{int deviceType,originId;}msg_source;} c={0};
 struct thread {struct client*client_info;} t={&c},*thread_info=&t;
 int ret=0,remove=1;
''' + between(m,'        /* The server records the shared mouse','    }\n    else if (msg->message == WM_WINE_CLIPCURSOR)')+r'''
 assert(ret && msg->pt.x==x && msg->pt.y==y);
 assert(c.msg_source.deviceType==(touch?IMDT_TOUCH:0));
 assert(c.msg_source.originId==(touch?IMO_HARDWARE:0));
}
static void send(struct pointer*p,int id,int event,int x,int y){
 p->input.hw.msg=event;p->input.hw.wparam=id;
 p->input.hw.lparam=MAKELONG((x*65535+1439)/1440,(y*65535+899)/900);
 queue_pointer_message(p,0);
}
int main(){
 desktop_shm_t sh={{1210,760}};struct desktop desktop={&sh};
 struct pointer*a=calloc(1,sizeof *a),*b=calloc(1,sizeof *b);
 a->desktop=b->desktop=&desktop;a->primary=1;
 send(a,0x5300,WM_POINTERDOWN,1400,28);
 assert(n==4 && out[0].msg==WM_MOUSEMOVE && out[0].x==1400 && out[0].y==28);
 assert(out[1].msg==WM_POINTERENTER && out[2].msg==WM_POINTERDOWN && out[3].msg==WM_LBUTTONDOWN);
 receive(2,1400,28,1);
 send(b,0x5301,WM_POINTERDOWN,32,846);
 assert(n==6 && sh.cursor.x==1400 && sh.cursor.y==28);receive(5,32,846,1);
 send(b,0x5301,WM_POINTERUPDATE,299,812);assert(n==7);receive(6,299,812,1);
 send(b,0x5301,WM_POINTERUP,300,800);assert(n==9);receive(7,300,800,1);
 send(a,0x5300,WM_POINTERUPDATE,700,500);assert(n==11);receive(9,700,500,1);
 send(a,0x5300,WM_POINTERUP,690,501);assert(n==14 && out[13].msg==WM_LBUTTONUP);receive(11,690,501,1);
 a=calloc(1,sizeof *a);a->desktop=&desktop;a->primary=1;
 send(a,15,WM_POINTERDOWN,330,200);assert(n==17 && out[14].msg==WM_POINTERENTER);
 receive(15,690,501,0);send(a,15,WM_POINTERUP,330,200);
}
'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp)/'pointer.c';p.write_text(src)
 subprocess.run(['cc',str(p),'-fsanitize=address,undefined','-o',tmp+'/pointer'],check=True)
 subprocess.run([tmp+'/pointer'],check=True)
print('PASS gear tap after stale cursor, move before button, secondary isolation, drag, releases and unrelated pointer')
