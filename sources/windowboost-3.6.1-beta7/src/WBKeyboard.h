// The Stage Manager keyboard is hosted in fixed portrait coordinates. Only
// correct the full-screen presentation attached to a mixed portrait client.
// Leave the grabber, the client scene and all input content to UIKit.
static __weak UIView *WBKeyboardHost;
static CGAffineTransform WBKeyboardMatrix;
static NSUInteger WBKeyboardSequence;

static void WBRestoreKeyboard(void) {
    UIView *v = WBKeyboardHost;
    if (v && CGAffineTransformEqualToTransform(v.transform, WBKeyboardMatrix))
        v.transform = CGAffineTransformIdentity;
    WBKeyboardHost = nil;
}

static void WBLayoutKeyboard(CGRect frame) {
    UIScreen *screen = UIScreen.mainScreen;
    CGFloat w = screen.bounds.size.width, h = screen.bounds.size.height;
    id front = WBGetObject(UIApplication.sharedApplication, "_accessibilityFrontMostApplication");
    NSNumber *pose = front ? objc_getAssociatedObject(front, &WBKeyboardPose) : nil;
    NSInteger device = pose.integerValue;
    if (WBAdaptive(front,NO) && (device == 3 || device == 4) && w > h &&
        fabs(frame.origin.x) < 1 && fabs(frame.size.width-w) < 1 &&
        fabs(CGRectGetMaxY(frame)-h) < 1 && frame.size.height >= 160 &&
        frame.size.height*w/h < h) {
        for (UIWindowScene *s in UIApplication.sharedApplication.connectedScenes) {
            if (![s isKindOfClass:UIWindowScene.class] || s.screen != screen ||
                s.interfaceOrientation != device) continue;
            for (UIWindow *win in s.windows) {
                if (win.hidden || win.alpha < 0.01 ||
                    ![NSStringFromClass(win.class) isEqual:@"SBMedusaHostedKeyboardWindow"]) continue;
                for (UIView *root in win.subviews) for (UIView *v in root.subviews) {
                    if (![NSStringFromClass(v.class) isEqual:@"_UIScenePresentationView"] || v.hidden ||
                        fabs(v.bounds.size.width-h) > 1 || fabs(v.bounds.size.height-w) > 1 ||
                        fabs(v.center.x-h/2) > 1 || fabs(v.center.y-w/2) > 1) continue;
                    if (!CGAffineTransformIsIdentity(v.transform) &&
                        !(v == WBKeyboardHost && CGAffineTransformEqualToTransform(v.transform,WBKeyboardMatrix))) continue;
                    if (v != WBKeyboardHost) WBRestoreKeyboard();
                    CGFloat sign = device == 3 ? 1 : -1;
                    CGFloat scale = w/h;
                    WBKeyboardMatrix = CGAffineTransformMake(0,sign*scale,-sign*scale,0,sign*(w*scale-h)/2,0);
                    WBKeyboardHost = v;
                    v.transform = WBKeyboardMatrix;
                    return;
                }
            }
        }
    }
    WBRestoreKeyboard();
}

static void WBObserveKeyboard(void) {
    for (NSString *key in @[UIKeyboardDidChangeFrameNotification, UIKeyboardDidShowNotification,
                             UIKeyboardDidHideNotification, UIApplicationWillResignActiveNotification,
                             UIDeviceOrientationDidChangeNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:key object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
                if ([key isEqual:UIDeviceOrientationDidChangeNotification]) {
                    UIDeviceOrientation o = UIDevice.currentDevice.orientation;
                    if (!UIDeviceOrientationIsValidInterfaceOrientation(o) ||
                        (WBKeyboardHost && WBKeyboardHost.window.windowScene.interfaceOrientation ==
                         (UIInterfaceOrientation)(o == UIDeviceOrientationLandscapeLeft ? 3 :
                                                  o == UIDeviceOrientationLandscapeRight ? 4 : o))) return;
                }
                NSUInteger tag = ++WBKeyboardSequence;
                if (![key isEqual:UIKeyboardDidShowNotification] && ![key isEqual:UIKeyboardDidChangeFrameNotification]) {
                    WBRestoreKeyboard();
                    return;
                }
                CGRect frame = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
                WBLayoutKeyboard(frame);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,125*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
                    if (tag == WBKeyboardSequence) WBLayoutKeyboard(frame);
                });
            }];
    }
}
