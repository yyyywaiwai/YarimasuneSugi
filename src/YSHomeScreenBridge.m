#import "YSHomeScreenBridge.h"
#import "YSLog.h"
#import "YSPrivate.h"

#import <QuartzCore/QuartzCore.h>

static const NSTimeInterval kYSTriggerPressDuration = 10.0;
static const CGFloat kYSTriggerAllowableMovement = 30.0;

@interface YSHomeScreenBridge () <UIGestureRecognizerDelegate>
@end

@implementation YSHomeScreenBridge {
    __weak SBHomeScreenViewController *_homeScreenViewController;
    __weak SBHIconManager *_iconManager;
    __weak id _homeScreenOwner;
    __weak UIView *_gestureHostView;
    UILongPressGestureRecognizer *_triggerGesture;

    __weak UIView *_suppressedIconContentView;
    CGFloat _savedIconContentAlpha;
    BOOL _savedIconContentUserInteraction;

    __weak UIView *_suppressedDockView;
    CGFloat _savedDockAlpha;
    BOOL _savedDockUserInteraction;

    NSMapTable<UIWindow *, NSNumber *> *_suppressedStatusBarAlphas;
    __weak UIView *_activeToastView;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _triggerEnabled = YES;
    }
    return self;
}

- (SBHomeScreenViewController *)homeScreenViewController {
    return _homeScreenViewController;
}

- (SBHIconManager *)iconManager {
    return _iconManager;
}

- (id)homeScreenOwner {
    return _homeScreenOwner;
}

- (void)setTriggerEnabled:(BOOL)triggerEnabled {
    _triggerEnabled = triggerEnabled;
    _triggerGesture.enabled = triggerEnabled;
}

#pragma mark - SpringBoard Resolution

- (SBHIconManager *)resolveIconManagerForHomeVC:(SBHomeScreenViewController *)homeVC owner:(id)owner {
    if (owner && [owner respondsToSelector:@selector(iconManager)]) {
        SBHIconManager *mgr = [owner iconManager];
        if (mgr) {
            return mgr;
        }
    }
    if (homeVC && [homeVC respondsToSelector:@selector(iconManager)]) {
        SBHIconManager *mgr = [homeVC iconManager];
        if (mgr) {
            return mgr;
        }
    }
    if (homeVC && [homeVC respondsToSelector:@selector(iconController)]) {
        SBIconController *iconController = [homeVC iconController];
        if ([iconController respondsToSelector:@selector(iconManager)] && iconController.iconManager) {
            return iconController.iconManager;
        }
    }
    Class iconCtrlClass = NSClassFromString(@"SBIconController");
    if ([iconCtrlClass respondsToSelector:@selector(sharedInstanceIfExists)]) {
        SBIconController *shared = [iconCtrlClass sharedInstanceIfExists];
        if ([shared respondsToSelector:@selector(iconManager)]) {
            return shared.iconManager;
        }
    }
    return nil;
}

- (void)attachFromOwner:(id)owner {
    if (!owner) {
        return;
    }
    SBHomeScreenViewController *homeVC =
        [owner respondsToSelector:@selector(homeScreenViewController)] ? [owner homeScreenViewController] : nil;
    [self attachToHomeScreenViewController:homeVC owner:owner];
}

- (void)attachToHomeScreenViewController:(SBHomeScreenViewController *)homeVC owner:(id)owner {
    if (owner) {
        _homeScreenOwner = owner;
        if (!homeVC && [owner respondsToSelector:@selector(homeScreenViewController)]) {
            homeVC = [owner homeScreenViewController];
        }
    }
    if (homeVC) {
        _homeScreenViewController = homeVC;
    }
    SBHIconManager *resolvedManager =
        [self resolveIconManagerForHomeVC:_homeScreenViewController owner:owner ?: _homeScreenOwner];
    if (resolvedManager) {
        _iconManager = resolvedManager;
    }
    [self ensureTriggerGestureAttached];
}

- (void)ensureTriggerGestureAttached {
    SBHomeScreenViewController *homeVC = _homeScreenViewController;
    if (!homeVC && [_homeScreenOwner respondsToSelector:@selector(homeScreenViewController)]) {
        homeVC = [_homeScreenOwner homeScreenViewController];
        _homeScreenViewController = homeVC;
    }
    if (!_iconManager) {
        _iconManager = [self resolveIconManagerForHomeVC:homeVC owner:_homeScreenOwner];
    }

    UIView *homeView = homeVC.viewIfLoaded ?: homeVC.view;
    if (!homeView) {
        return;
    }

    if (_triggerGesture && _gestureHostView == homeView &&
        [homeView.gestureRecognizers containsObject:_triggerGesture]) {
        _triggerGesture.enabled = _triggerEnabled;
        return;
    }

    if (_triggerGesture.view) {
        [_triggerGesture.view removeGestureRecognizer:_triggerGesture];
    }

    UILongPressGestureRecognizer *lp =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleTriggerLongPress:)];
    lp.minimumPressDuration = kYSTriggerPressDuration;
    lp.allowableMovement = kYSTriggerAllowableMovement;
    lp.cancelsTouchesInView = NO;
    lp.delaysTouchesBegan = NO;
    lp.delaysTouchesEnded = NO;
    lp.enabled = _triggerEnabled;
    lp.delegate = self;

    [homeView addGestureRecognizer:lp];
    _triggerGesture = lp;
    _gestureHostView = homeView;

    os_log(YSLogGeneral(), "Attached 10s non-icon trigger gesture to %{public}@", homeView);
}

#pragma mark - Touch Filtering

+ (NSArray<Class> *)rejectedTouchViewClasses {
    static NSArray<Class> *classes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray<Class> *found = [NSMutableArray arrayWithObject:[UIControl class]];
        NSArray<NSString *> *names = @[
            @"SBIconView",
            @"SBHSearchAffordance",
            @"SBHSearchPillView",
            @"SBFloatingDockPlatterView",
        ];
        for (NSString *name in names) {
            Class cls = NSClassFromString(name);
            if (cls) {
                [found addObject:cls];
            }
        }
        classes = [found copy];
    });
    return classes;
}

- (BOOL)isRejectedTouchView:(UIView *)leafView stopAtView:(UIView *)stopView {
    NSArray<Class> *rejectedClasses = [self.class rejectedTouchViewClasses];
    for (UIView *v = leafView; v && v != stopView; v = v.superview) {
        for (Class cls in rejectedClasses) {
            if ([v isKindOfClass:cls]) {
                return YES;
            }
        }
    }
    return NO;
}

- (BOOL)isHomeScreenIdleWithHomeVC:(SBHomeScreenViewController *)homeVC iconManager:(SBHIconManager *)iconManager {
    if ([homeVC respondsToSelector:@selector(isIconContentHidden)] && [homeVC isIconContentHidden]) {
        return NO;
    }
    return !(([iconManager respondsToSelector:@selector(hasOpenFolder)] && [iconManager hasOpenFolder]) ||
             ([iconManager respondsToSelector:@selector(isOverlayTodayOrLibraryViewVisible)] && [iconManager isOverlayTodayOrLibraryViewVisible]) ||
             ([iconManager respondsToSelector:@selector(isMainDisplayLibraryViewVisible)] && [iconManager isMainDisplayLibraryViewVisible]) ||
             ([iconManager respondsToSelector:@selector(isFolderPageManagementUIVisible)] && [iconManager isFolderPageManagementUIVisible]) ||
             ([iconManager respondsToSelector:@selector(isShowingIconContextMenu)] && [iconManager isShowingIconContextMenu]) ||
             ([iconManager respondsToSelector:@selector(isIconDragging)] && [iconManager isIconDragging]));
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer != _triggerGesture) {
        return YES;
    }
    if (!_triggerEnabled || _playbackActive) {
        return NO;
    }

    SBHomeScreenViewController *homeVC = _homeScreenViewController;
    SBHIconManager *iconManager = _iconManager ?: [self resolveIconManagerForHomeVC:homeVC owner:_homeScreenOwner];
    if (!iconManager || !homeVC || !homeVC.view) {
        return NO;
    }
    _iconManager = iconManager;

    if (![self isHomeScreenIdleWithHomeVC:homeVC iconManager:iconManager]) {
        return NO;
    }

    UIView *homeView = homeVC.view;
    CGPoint ptInHome = [touch locationInView:homeView];
    if (ptInHome.y < homeView.safeAreaInsets.top) {
        return NO;
    }

    // Reject controls (Search pill, PageControl, Edit Done/+ buttons) or SBIconView ancestors first.
    UIView *hitView = [homeView hitTest:ptInHome withEvent:nil];
    if ([self isRejectedTouchView:touch.view stopAtView:homeView] ||
        [self isRejectedTouchView:hitView stopAtView:homeView]) {
        return NO;
    }

    // Also reject if touch lands inside any displayed icon/widget/folder view bounds.
    __block BOOL touchesIcon = NO;
    if ([iconManager respondsToSelector:@selector(enumerateDisplayedIconViewsUsingBlock:)]) {
        [iconManager enumerateDisplayedIconViewsUsingBlock:^(SBIconView *iconView, BOOL *stop) {
            if (!iconView.window || iconView.hidden || iconView.alpha <= 0.01) {
                return;
            }
            if (CGRectContainsPoint(iconView.bounds, [touch locationInView:iconView])) {
                touchesIcon = YES;
                if (stop) {
                    *stop = YES;
                }
            }
        }];
    }
    if (touchesIcon) {
        return NO;
    }

    os_log(YSLogGeneral(),
           "Accepted touch at (%.1f, %.1f) on view %{public}@",
           ptInHome.x,
           ptInHome.y,
           NSStringFromClass([hitView class]));
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return gestureRecognizer == _triggerGesture;
}

- (void)handleTriggerLongPress:(UILongPressGestureRecognizer *)recognizer {
    os_log(YSLogGeneral(), "Trigger gesture state=%ld", (long)recognizer.state);
    if (recognizer.state == UIGestureRecognizerStateBegan && _triggerHandler) {
        _triggerHandler();
    }
}

#pragma mark - Chrome Suppression & Restoration

- (BOOL)prepareForPlayback {
    SBHomeScreenViewController *homeVC = _homeScreenViewController;
    SBHIconManager *iconManager = _iconManager ?: [self resolveIconManagerForHomeVC:homeVC owner:_homeScreenOwner];
    if (!iconManager || !homeVC || !homeVC.view) {
        return NO;
    }
    _iconManager = iconManager;

    // Exit jiggle mode if the 10s hold triggered SpringBoard editing at ~0.5s.
    if ([iconManager respondsToSelector:@selector(isEditing)] &&
        [iconManager respondsToSelector:@selector(setEditing:withFeedbackBehavior:)] &&
        [iconManager isEditing]) {
        [iconManager setEditing:NO withFeedbackBehavior:nil];
    }
    return YES;
}

- (UIView *)resolveDockTargetForHomeVC:(SBHomeScreenViewController *)homeVC
                           iconManager:(SBHIconManager *)iconManager
                       iconContentView:(UIView *)iconContentView {
    if (![iconManager respondsToSelector:@selector(floatingDockViewController)]) {
        return nil;
    }
    UIViewController *dockVC = [iconManager floatingDockViewController];
    if (!dockVC.isViewLoaded || !dockVC.view) {
        return nil;
    }
    UIWindow *dockWindow = dockVC.view.window;
    UIView *dockTarget = (dockWindow && dockWindow != homeVC.view.window) ? (UIView *)dockWindow : dockVC.view;
    if (dockTarget == homeVC.view || dockTarget == iconContentView) {
        return nil;
    }
    return dockTarget;
}

- (void)suppressChromeWithMosaicView:(UIView *)mosaicView
                          completion:(void (^)(BOOL finished))completion {
    [self restoreChromeRemovingMosaicView:nil animated:NO];

    SBHomeScreenViewController *homeVC = _homeScreenViewController;
    SBHIconManager *iconManager = _iconManager;
    UIView *iconContentView = [homeVC respondsToSelector:@selector(iconContentView)] ? homeVC.iconContentView : nil;
    if (iconContentView) {
        _suppressedIconContentView = iconContentView;
        _savedIconContentAlpha = iconContentView.alpha;
        _savedIconContentUserInteraction = iconContentView.userInteractionEnabled;
        iconContentView.userInteractionEnabled = NO;
    }

    UIView *dockTarget = [self resolveDockTargetForHomeVC:homeVC iconManager:iconManager iconContentView:iconContentView];
    if (dockTarget) {
        _suppressedDockView = dockTarget;
        _savedDockAlpha = dockTarget.alpha;
        _savedDockUserInteraction = dockTarget.userInteractionEnabled;
        dockTarget.userInteractionEnabled = NO;
    }

    // SpringBoard draws the status bar in its own window above the Home Screen.
    NSMapTable<UIWindow *, NSNumber *> *statusBarAlphas = [NSMapTable weakToStrongObjectsMapTable];
    Class statusBarWindowClass = NSClassFromString(@"SBStatusBarWindow");
    if (statusBarWindowClass) {
        for (UIWindow *window in homeVC.view.window.windowScene.windows) {
            if ([window isKindOfClass:statusBarWindowClass] && !window.hidden) {
                [statusBarAlphas setObject:@(window.alpha) forKey:window];
            }
        }
    }
    _suppressedStatusBarAlphas = statusBarAlphas;

    NSArray<UIWindow *> *windowsToFade = NSAllMapTableKeys(statusBarAlphas);
    [UIView animateWithDuration:0.28
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        mosaicView.alpha = 1.0;
        iconContentView.alpha = 0.0;
        dockTarget.alpha = 0.0;
        for (UIWindow *window in windowsToFade) {
            window.alpha = 0.0;
        }
    } completion:completion];
}

- (void)restoreChromeRemovingMosaicView:(UIView *)mosaicView animated:(BOOL)animated {
    UIView *iconContentView = _suppressedIconContentView;
    CGFloat iconAlpha = _savedIconContentAlpha;
    BOOL iconInteraction = _savedIconContentUserInteraction;
    _suppressedIconContentView = nil;

    UIView *dockTarget = _suppressedDockView;
    CGFloat dockAlpha = _savedDockAlpha;
    BOOL dockInteraction = _savedDockUserInteraction;
    _suppressedDockView = nil;

    NSMapTable<UIWindow *, NSNumber *> *statusBarAlphas = _suppressedStatusBarAlphas;
    _suppressedStatusBarAlphas = nil;

    if (iconContentView) {
        iconContentView.userInteractionEnabled = iconInteraction;
    }
    if (dockTarget) {
        dockTarget.userInteractionEnabled = dockInteraction;
    }

    NSArray<UIWindow *> *statusBarWindows = statusBarAlphas ? NSAllMapTableKeys(statusBarAlphas) : @[];
    NSMutableArray<NSNumber *> *savedWindowAlphas = [NSMutableArray arrayWithCapacity:statusBarWindows.count];
    for (UIWindow *window in statusBarWindows) {
        [savedWindowAlphas addObject:([statusBarAlphas objectForKey:window] ?: @1.0)];
    }

    void (^restoreBlock)(void) = ^{
        mosaicView.alpha = 0.0;
        if (iconContentView) {
            iconContentView.alpha = iconAlpha;
        }
        if (dockTarget) {
            dockTarget.alpha = dockAlpha;
        }
        for (NSUInteger i = 0; i < statusBarWindows.count; i++) {
            statusBarWindows[i].alpha = savedWindowAlphas[i].doubleValue;
        }
    };

    if (animated && mosaicView) {
        [UIView animateWithDuration:0.3
                              delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:restoreBlock
                         completion:^(BOOL finished) {
            [mosaicView removeFromSuperview];
        }];
    } else {
        restoreBlock();
        [mosaicView removeFromSuperview];
    }
}

#pragma mark - Toast

- (void)showErrorMessage:(NSString *)message {
    os_log_error(YSLogGeneral(), "%{public}@", message);
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeError];

    UIView *hostView = _homeScreenViewController.view;
    if (!hostView) {
        return;
    }
    [_activeToastView removeFromSuperview];

    UIView *toast = [[UIView alloc] init];
    toast.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.78];
    toast.layer.cornerRadius = 16.0;
    toast.layer.cornerCurve = kCACornerCurveContinuous;
    toast.userInteractionEnabled = NO;
    toast.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *label = [[UILabel alloc] init];
    label.text = message;
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = UIColor.whiteColor;
    label.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [toast addSubview:label];
    [hostView addSubview:toast];
    _activeToastView = toast;

    [NSLayoutConstraint activateConstraints:@[
        [label.topAnchor constraintEqualToAnchor:toast.topAnchor constant:14.0],
        [label.bottomAnchor constraintEqualToAnchor:toast.bottomAnchor constant:-14.0],
        [label.leadingAnchor constraintEqualToAnchor:toast.leadingAnchor constant:18.0],
        [label.trailingAnchor constraintEqualToAnchor:toast.trailingAnchor constant:-18.0],
        [toast.centerXAnchor constraintEqualToAnchor:hostView.centerXAnchor],
        [toast.centerYAnchor constraintEqualToAnchor:hostView.centerYAnchor],
        [toast.widthAnchor constraintLessThanOrEqualToAnchor:hostView.widthAnchor constant:-48.0],
    ]];

    toast.alpha = 0.0;
    [UIView animateWithDuration:0.2 animations:^{
        toast.alpha = 1.0;
    } completion:^(BOOL finished) {
        if (!finished || !toast.superview) {
            return;
        }
        [UIView animateWithDuration:0.3 delay:3.5 options:0 animations:^{
            toast.alpha = 0.0;
        } completion:^(BOOL done) {
            [toast removeFromSuperview];
        }];
    }];
}

@end
