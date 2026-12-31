#import <Foundation/Foundation.h>
#import <stdatomic.h>

// One slot covers capture AND encoding, including work still alive after timeout.
// Only an RPC worker may wait. Never queue a backlog of full-screen images.
static atomic_bool scBusy;
static atomic_uint scTimeouts, scRejected;
static id SCRequest(NSTimeInterval seconds, id (^capture)(void), id (^encode)(id)) {
    if (NSThread.isMainThread || atomic_exchange(&scBusy, true)) {
        atomic_fetch_add(&scRejected, 1);
        return nil;
    }
    static dispatch_queue_t worker;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        worker = dispatch_queue_create("com.tony.iosmcp.safecapture", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC));
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block id result = nil;
    void (^finish)(id) = ^(id value) {
        result = value;
        atomic_store(&scBusy, false);
        dispatch_semaphore_signal(done);
    };
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            id frame = nil;
            @try {
                if (dispatch_time(DISPATCH_TIME_NOW, 0) < deadline) frame = capture();
            } @catch (NSException *exception) { frame = nil; }
            if (!frame) { finish(nil); return; }
            dispatch_async(worker, ^{
                @autoreleasepool {
                    id payload = nil;
                    @try {
                        if (dispatch_time(DISPATCH_TIME_NOW, 0) < deadline) payload = encode(frame);
                    } @catch (NSException *exception) { payload = nil; }
                    finish(payload);
                }
            });
        }
    });
    if (dispatch_semaphore_wait(done, deadline)) {
        atomic_fetch_add(&scTimeouts, 1);
        return nil;
    }
    return result;
}
