#import "YSController.h"
#import "YSPrivate.h"

%group CommonHooks

%hook SBHomeScreenViewController

- (void)viewDidLoad {
    %orig;
    [[YSController sharedController] attachTriggerGestureToHomeScreenViewController:self controller:nil];
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [[YSController sharedController] attachTriggerGestureToHomeScreenViewController:self controller:nil];
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    [[YSController sharedController] stopPlaybackAnimated:NO];
}

%end

%end

%group ModernHomeScreenHooks

%hook SBHomeScreenController

- (void)_lockScreenUIWillLock:(id)notification {
    %orig;
    [[YSController sharedController] stopPlaybackAnimated:NO];
}

- (void)_coverSheetWillPresent:(id)notification {
    %orig;
    [[YSController sharedController] stopPlaybackAnimated:NO];
}

- (void)_coverSheetWillDismiss:(id)notification {
    %orig;
    [[YSController sharedController] attachTriggerGestureFromController:self];
}

%end

%end

%group LegacyLockHooks

%hook SBIconController

- (void)_lockScreenUIWillLock:(id)notification {
    %orig;
    [[YSController sharedController] stopPlaybackAnimated:NO];
}

- (void)_coverSheetWillPresent:(id)notification {
    %orig;
    [[YSController sharedController] stopPlaybackAnimated:NO];
}

%end

%end

%group IconEditingGestureHooks

%hook SBIconController

- (void)_configureEditingGestureRecognizers {
    %orig;
    [[YSController sharedController] attachTriggerGestureFromController:self];
}

%end

%end

%ctor {
    %init(CommonHooks);

    if (%c(SBHomeScreenController)) {
        %init(ModernHomeScreenHooks);
    } else if (%c(SBIconController)) {
        %init(LegacyLockHooks);
    }

    Class iconControllerClass = %c(SBIconController);
    if ([iconControllerClass instancesRespondToSelector:@selector(_configureEditingGestureRecognizers)]) {
        %init(IconEditingGestureHooks);
    }
}
