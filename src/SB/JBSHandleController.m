#import "JBSHandle.h"
#import "JBSPanel.h"
#import "JBSSession.h"

/* 短柄窗口：高于普通 window，但低于 alert，避免抢系统边缘手势 */
static const UIWindowLevel kJBSHandleLevel = 10000001.0;

@interface JBSHandleView : UIView
@end

@implementation JBSHandleView {
    UIView *_bar;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;

    _bar = [UIView new];
    _bar.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.30];
    _bar.layer.cornerRadius = 3;
    _bar.layer.borderWidth = 1;
    _bar.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.55].CGColor;
    _bar.userInteractionEnabled = NO;
    [self addSubview:_bar];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    _bar.frame = CGRectMake(w * 0.28, h * 0.18, w * 0.44, h * 0.64);
}

@end

@implementation JBSHandleWindow
- (BOOL)_isWindowServerHostingManaged { return NO; }
@end

@interface JBSHandleController () <UIGestureRecognizerDelegate>
@end

@implementation JBSHandleController {
    JBSHandleWindow *_win;
    JBSHandleView *_handle;
    JBSPanelController *_panel;
    BOOL _didOpen;
    CGPoint _startPoint;
}

+ (instancetype)shared {
    static JBSHandleController *c = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [JBSHandleController new]; });
    return c;
}

- (UIWindowScene *)activeScene {
    UIWindowScene *fallback = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
        if (!fallback) fallback = ws;
    }
    return fallback;
}

- (void)attach {
    if (!JBSPrefBool(kJBShandleEnabled, YES)) {
        JBSLOG(@"短柄开关关闭，不挂");
        return;
    }
    UIWindowScene *scene = [self activeScene];
    if (!scene) {
        JBSLOG(@"无可用 scene，0.6s 后重试");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [self attach]; });
        return;
    }

    if (!_win) {
        _win = [[JBSHandleWindow alloc] initWithWindowScene:scene];
        _win.windowLevel = kJBSHandleLevel;
        _win.backgroundColor = UIColor.clearColor;
        _win.rootViewController = [UIViewController new];
        _win.hidden = NO;

        _handle = [[JBSHandleView alloc] initWithFrame:CGRectZero];
        [_win.rootViewController.view addSubview:_handle];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        tap.delegate = self;
        [_handle addGestureRecognizer:tap];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        pan.delegate = self;
        [_handle addGestureRecognizer:pan];

        JBSLOG(@"短柄已挂上 scene=%@", scene);
    }
    [self layout];
    [self observeSceneChanges];
}

- (void)observeSceneChanges {
    static BOOL observed = NO;
    if (observed) return;
    observed = YES;
    for (NSString *name in @[UISceneDidActivateNotification,
                              UISceneWillDeactivateNotification,
                              UIApplicationDidBecomeActiveNotification,
                              UIDeviceOrientationDidChangeNotification,
                              UIApplicationDidChangeStatusBarOrientationNotification]) {
        [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil
                                                          queue:[NSOperationQueue mainQueue]
                                                     usingBlock:^(NSNotification *n) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [self rebindSceneIfNeeded];
                [self layout];
            });
        }];
    }
}

- (void)rebindSceneIfNeeded {
    UIWindowScene *scene = [self activeScene];
    if (!scene || !_win) return;
    if (_win.windowScene == scene) return;
    [_win setWindowScene:scene];
    JBSLOG(@"短柄重挂 scene=%@", scene);
}

- (void)layout {
    if (!_win || !_handle) return;
    CGRect screen = _win.bounds;
    if (screen.size.width <= 0) screen = [UIScreen mainScreen].bounds;

    double len = JBSPrefDouble(kJBShandleLength, 140.0);
    len = MAX(90, MIN(len, 260));
    double bottomFrac = JBSPrefDouble(kJBShandleBottom, 0.62);

    CGFloat top = screen.size.height - (screen.size.height * bottomFrac) - len;
    top = MAX(60, MIN(top, screen.size.height - len - 60));

    CGFloat w = 18.0;
    CGFloat x = (_win.frame.size.width - w);
    int edge = JBSPrefInt(kJBShandleEdge, 0);
    if (edge == 1) x = 0;

    _handle.frame = CGRectMake(x, top, w, len);
    _handle.alpha = JBSPrefDouble(kJBShandleOpacity, 0.9);

    /* 顺手把角的触摸热区放大一点，缩成 18pt 不好捏 */
    _handle.layer.zPosition = 1;
}

#pragma mark - 手势

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
    return YES;
}

- (void)handleTap:(UITapGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateEnded) {
        JBSLOG(@"短柄轻点 -> 开面板");
        [self openPanel];
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)g {
    CGPoint p = [g translationInView:_win];
    CGRect screen = _win.bounds;

    switch (g.state) {
    case UIGestureRecognizerStateBegan:
        _didOpen = NO;
        _startPoint = _handle.frame.origin;
        break;

    case UIGestureRecognizerStateChanged: {
        /* 横向拖 = 开面板（右边缘往左拉；左边缘往右拉） */
        int edge = JBSPrefInt(kJBShandleEdge, 0);
        CGFloat horiz = (edge == 1) ? p.x : -p.x;
        if (horiz > 34 && fabs(p.y) < 60 && !_didOpen) {
            _didOpen = YES;
            JBSLOG(@"横拖 -> 开面板");
            [self openPanel];
            break;
        }
        CGFloat len = _handle.frame.size.height;
        CGFloat top = _startPoint.y + p.y;
        top = MAX(50, MIN(top, screen.size.height - len - 50));
        _handle.frame = CGRectMake(_handle.frame.origin.x, top,
                                   _handle.frame.size.width, _handle.frame.size.height);
        break;
    }

    case UIGestureRecognizerStateEnded:
    case UIGestureRecognizerStateCancelled: {
        if (_didOpen) break;
        CGFloat len = _handle.frame.size.height;
        if (screen.size.height <= 0) screen.size.height = 844;
        double frac = 1.0 - ((_handle.frame.origin.y + len) / screen.size.height);
        frac = MAX(0.15, MIN(frac, 0.92));
        CFNumberRef n = CFNumberCreate(NULL, kCFNumberDoubleType, &frac);
        JBSPrefSet(kJBShandleBottom, n);
        CFRelease(n);
        JBSLOG(@"拖拽结束 bottom=%.2f", frac);
        break;
    }
    default: break;
    }
}

- (UIWindow *)panelHost {
    if (_win) return _win;
    UIWindowScene *scene = [self activeScene];
    if (!scene) return nil;
    _win = [[JBSHandleWindow alloc] initWithWindowScene:scene];
    _win.windowLevel = kJBSHandleLevel;
    _win.backgroundColor = UIColor.clearColor;
    _win.rootViewController = [UIViewController new];
    _win.hidden = NO;
    return _win;
}

- (void)openPanel {
    if (_panel && _panel.parentViewController) {
        JBSLOG(@"面板已开，忽略");
        return;
    }
    UIWindow *host = [self panelHost];
    if (!host) { JBSLOG(@"开面板失败：无宿主窗口"); return; }

    JBSPanelController *panel = [JBSPanelController new];
    _panel = panel;
    panel.launchHandler = ^(JBSAppItem *item, JBSMode mode) {
        JBSLOG(@"面板触发 launch %@ mode=%d", item.bundleID, (int)mode);
        [[JBSSession shared] launchBundle:item.bundleID mode:mode];
    };
    [panel presentFromWindow:host];
    JBSLOG(@"面板已呈现");
}

@end