#import <UIKit/UIKit.h>

@class SBHomeScreenViewController;
@class SBHIconManager;

@interface YSHomeScreenBridge : NSObject

@property (nonatomic, weak, readonly) SBHomeScreenViewController *homeScreenViewController;
@property (nonatomic, weak, readonly) SBHIconManager *iconManager;
@property (nonatomic, weak, readonly) id homeScreenOwner;
@property (nonatomic, assign) BOOL triggerEnabled;
@property (nonatomic, assign, getter=isPlaybackActive) BOOL playbackActive;
@property (nonatomic, copy) void (^triggerHandler)(void);

- (void)attachToHomeScreenViewController:(SBHomeScreenViewController *)homeVC owner:(id)owner;
- (void)attachFromOwner:(id)owner;
- (void)ensureTriggerGestureAttached;

- (BOOL)prepareForPlayback;
- (void)suppressChromeWithMosaicView:(UIView *)mosaicView
                          completion:(void (^)(BOOL finished))completion;
- (void)restoreChromeRemovingMosaicView:(UIView *)mosaicView animated:(BOOL)animated;
- (void)showErrorMessage:(NSString *)message;

@end
