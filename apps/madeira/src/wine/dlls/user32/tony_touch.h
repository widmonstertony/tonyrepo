/* Adapted from Tony's wine11-shared/touch NativeTouch patches (03f00d9).
 * Wine 12 already routes PT_TOUCH. Convert messages for windows that requested
 * WM_TOUCH in user32, where handles, structure size and HWND ownership all
 * belong to the receiving process, without adding a private syscall ABI. */
static const WCHAR touch_prop[] = L"Madeira.NativeTouch.Flags";
static SRWLOCK touch_lock = SRWLOCK_INIT;
static struct { HWND hwnd; TOUCHINPUT contact; } fingers[10];
static struct { UINT token, count; DWORD tid; TOUCHINPUT contacts[10]; } frames[128];
static UINT frame_token;

BOOL WINAPI IsTouchWindow(HWND hwnd, ULONG *flags)
{
    ULONG value = HandleToULong(GetPropW(hwnd,touch_prop));
    if (flags) *flags = value & 3;
    return !!value;
}
BOOL WINAPI RegisterTouchWindow(HWND hwnd, ULONG flags)
{
    if (!IsWindow(hwnd) || (flags & ~3u)) { SetLastError(ERROR_INVALID_PARAMETER); return FALSE; }
    return SetPropW(hwnd,touch_prop,ULongToHandle(4|flags));
}
BOOL WINAPI UnregisterTouchWindow(HWND hwnd)
{
    unsigned i;
    if (!RemovePropW(hwnd,touch_prop)) return FALSE;
    AcquireSRWLockExclusive(&touch_lock);
    for (i=0; i<10; i++) if (fingers[i].hwnd == hwnd) fingers[i].hwnd = 0;
    ReleaseSRWLockExclusive(&touch_lock);
    return TRUE;
}

void madeira_touch_message(MSG *msg, BOOL remove)
{
    unsigned id, i, slot, n=0, flags, index;
    TOUCHINPUT current = {0};
    if (msg->message < WM_POINTERUPDATE || msg->message > WM_POINTERUP) return;
    id=LOWORD(msg->wParam);
    if (id<0x5300 || id>=0x530a || !IsTouchWindow(msg->hwnd,NULL)) return;
    slot=id-0x5300;
    flags=msg->message==WM_POINTERUP ? TOUCHEVENTF_UP :
          TOUCHEVENTF_INRANGE | (msg->message==WM_POINTERDOWN ? TOUCHEVENTF_DOWN : TOUCHEVENTF_MOVE);
    if (HIWORD(msg->wParam)&POINTER_MESSAGE_FLAG_PRIMARY) flags |= TOUCHEVENTF_PRIMARY;
    current.x=(short)LOWORD(msg->lParam)*100;
    current.y=(short)HIWORD(msg->lParam)*100;
    current.hSource=ULongToHandle(1);
    current.dwID=id;
    current.dwFlags=flags;
    current.dwTime=msg->time;
    current.dwMask=TOUCHINPUTMASKF_TIMEFROMSYSTEM;
    current.cxContact=current.cyContact=1;
    AcquireSRWLockExclusive(&touch_lock);
    if (!++frame_token) ++frame_token;
    index=frame_token%128;
    for (i=0; i<10; i++) {
        if (i==slot) frames[index].contacts[n++]=current;
        else if (fingers[i].hwnd==msg->hwnd) frames[index].contacts[n++]=fingers[i].contact;
    }
    if (remove) {
        current.dwFlags=(flags & TOUCHEVENTF_PRIMARY)|TOUCHEVENTF_INRANGE|TOUCHEVENTF_MOVE;
        fingers[slot].contact=current;
        fingers[slot].hwnd=(flags & TOUCHEVENTF_UP) ? NULL : msg->hwnd;
    }
    frames[index].token=frame_token;
    frames[index].tid=GetCurrentThreadId();
    frames[index].count=n;
    msg->message=WM_TOUCH;
    msg->wParam=n;
    msg->lParam=frame_token;
    ReleaseSRWLockExclusive(&touch_lock);
}
static BOOL get_touch_frame(HTOUCHINPUT h, UINT count, TOUCHINPUT *ptr, BOOL close)
{
    UINT token=HandleToULong(h), i=token%128;
    BOOL valid=FALSE;
    AcquireSRWLockExclusive(&touch_lock);
    if (token && frames[i].token==token && frames[i].tid==GetCurrentThreadId()) {
        if (close) frames[i].token=0;
        else if (count<=frames[i].count) memcpy(ptr,frames[i].contacts,count*sizeof(*ptr));
        valid=close || count<=frames[i].count;
    }
    ReleaseSRWLockExclusive(&touch_lock);
    if (!valid) SetLastError(ERROR_INVALID_HANDLE);
    return valid;
}
BOOL WINAPI CloseTouchInputHandle(HTOUCHINPUT h) { return get_touch_frame(h,0,NULL,TRUE); }
BOOL WINAPI GetTouchInputInfo(HTOUCHINPUT h, UINT count, TOUCHINPUT *ptr, int size)
{
    if (!ptr || !count || size!=sizeof(*ptr)) { SetLastError(ERROR_INVALID_PARAMETER); return FALSE; }
    return get_touch_frame(h,count,ptr,FALSE);
}
