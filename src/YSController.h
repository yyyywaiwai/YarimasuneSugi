#import <UIKit/UIKit.h>

@class SBHomeScreenViewController;

@interface YSController : NSObject

@property (nonatomic, readonly, getter=isPlaying) BOOL playing;

+ (instancetype)sharedController;

- (void)attachTriggerGestureToHomeScreenViewController:(SBHomeScreenViewController *)homeVC
                                             controller:(id)controller;
- (void)attachTriggerGestureFromController:(id)controller;
- (void)ensureTriggerGestureAttached;
- (void)stopPlaybackAnimated:(BOOL)animated;

@end
