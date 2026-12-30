/* Wine 12 D3DKMT port transfer. Madeira runs client and server threads in
 * one task. Retain a send right for the receiver, indexed by the Wine thread
 * and request token. Never treat an arbitrary request value as a port. */
#include <pthread.h>
static pthread_mutex_t transfer_lock = PTHREAD_MUTEX_INITIALIZER;
static struct { unsigned tid, token, direction; mach_port_t port; } transfers[256];

int madeira_port_offer(unsigned tid, unsigned token, unsigned direction, mach_port_t port)
{
    unsigned i, slot = 256;
    if (!tid || !MACH_PORT_VALID(port) ||
        mach_port_mod_refs(mach_task_self(),port,MACH_PORT_RIGHT_SEND,1) != KERN_SUCCESS) return 0;
    pthread_mutex_lock(&transfer_lock);
    for (i=0; i<256; i++) {
        if (!transfers[i].tid && slot==256) slot=i;
        if (transfers[i].tid==tid && transfers[i].direction==direction && transfers[i].token==token) {
            slot=i; mach_port_deallocate(mach_task_self(),transfers[i].port); break;
        }
    }
    if (slot<256) transfers[slot]=(typeof(transfers[0])){tid,token,direction,port};
    pthread_mutex_unlock(&transfer_lock);
    if (slot==256) mach_port_deallocate(mach_task_self(),port);
    return slot<256;
}

mach_port_t madeira_port_take(unsigned tid, unsigned token, unsigned direction)
{
    mach_port_t port=MACH_PORT_NULL;
    pthread_mutex_lock(&transfer_lock);
    for (unsigned i=0; tid && i<256; i++)
        if (transfers[i].tid==tid && transfers[i].token==token && transfers[i].direction==direction) {
            port=transfers[i].port; transfers[i].tid=0; break;
        }
    pthread_mutex_unlock(&transfer_lock);
    return port;
}

void thread_clear_mach_ports(struct thread *thread)
{
    pthread_mutex_lock(&transfer_lock);
    for (unsigned i=0; i<256; i++)
        if (transfers[i].tid && transfers[i].tid==thread->id) {
            mach_port_deallocate(mach_task_self(),transfers[i].port); transfers[i].tid=0;
        }
    pthread_mutex_unlock(&transfer_lock);
}

mach_port_t thread_get_inflight_mach_port(struct thread *thread, mach_port_t client)
{
    mach_port_t p=madeira_port_take(thread->id,client,0);
    if (!p) set_error(STATUS_INVALID_HANDLE);
    return p;
}

int send_client_mach_port(struct process *process, mach_port_t port, obj_handle_t handle)
{
    if (current && current->process==process && madeira_port_offer(current->id,handle,1,port)) return 0;
    set_error(STATUS_INSUFFICIENT_RESOURCES);
    return -1;
}
