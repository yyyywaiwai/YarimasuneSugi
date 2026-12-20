#import "YSController.h"
#import "YSHomeScreenBridge.h"
#import "YSIconLibrary.h"
#import "YSIconPalette.h"
#import "YSLog.h"
#import "YSMosaicView.h"
#import "YSPrivate.h"
#import "YSShared.h"
#import "YSVideoSession.h"

static void YSPreferencesChangedCallback(CFNotificationCenterRef center,
                                         void *observer,
                                         CFStringRef name,
                                         const void *object,
                                         CFDictionaryRef userInfo);

@interface YSController ()
- (void)reloadPreferences;
@end

@implementation YSController {
    YSHomeScreenBridge *_bridge;
    YSMosaicView *_mosaicView;
    YSVideoSession *_videoSession;

    YSIconPalette *_cachedPalette;
    NSArray<UIImage *> *_cachedPaletteIcons;
    YSSettings _settings;
    BOOL _playing;
}

+ (instancetype)sharedController {
    static YSController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _bridge = [[YSHomeScreenBridge alloc] init];
        __weak typeof(self) weakSelf = self;
        _bridge.triggerHandler = ^{
            [weakSelf startPlayback];
        };
        [self reloadPreferences];

        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge const void *)self,
                                        YSPreferencesChangedCallback,
                                        YS_PREFS_CHANGED_NOTIFICATION,
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(handleMemoryWarning)
                                                   name:UIApplicationDidReceiveMemoryWarningNotification
                                                 object:nil];
    }
    return self;
}

- (void)dealloc {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self);
}

- (BOOL)isPlaying {
    return _playing;
}

- (void)reloadPreferences {
    _settings = YSSettingsLoad(NO);
    _bridge.triggerEnabled = _settings.enabled;
}

- (void)handleMemoryWarning {
    _cachedPalette = nil;
    _cachedPaletteIcons = nil;
}

#pragma mark - Home Screen Attachment

- (void)attachTriggerGestureFromController:(id)controller {
    [_bridge attachFromOwner:controller];
}

- (void)attachTriggerGestureToHomeScreenViewController:(SBHomeScreenViewController *)homeVC
                                             controller:(id)controller {
    [_bridge attachToHomeScreenViewController:homeVC owner:controller];
}

- (void)ensureTriggerGestureAttached {
    [_bridge ensureTriggerGestureAttached];
}

#pragma mark - Video & Palette Resolution

- (NSURL *)selectedVideoURL {
    NSArray<NSString *> *names = YSUserVideoNames();
    NSString *missingSelection = nil;
    NSString *name = YSResolveSelectedVideoName(names, &missingSelection);
    if (missingSelection) {
        os_log_error(YSLogGeneral(), "Selected video %{public}@ is missing; using %{public}@", missingSelection, name);
    }
    return name ? [NSURL fileURLWithPath:[YS_USER_VIDEO_DIR stringByAppendingPathComponent:name]] : nil;
}

- (YSIconPalette *)paletteForIconImages:(NSArray<UIImage *> *)iconImages settings:(YSSettings)settings {
    if (_cachedPalette && _cachedPaletteIcons == iconImages &&
        _cachedPalette.usesBrightnessLevels == settings.useBrightnessLevels) {
        _cachedPalette.adjacencyTolerance = settings.adjacencyTolerance;
        return _cachedPalette;
    }

    CFAbsoluteTime paletteStart = CFAbsoluteTimeGetCurrent();
    YSIconPalette *palette = [[YSIconPalette alloc] initWithIconImages:iconImages
                                                   useBrightnessLevels:settings.useBrightnessLevels
                                                    adjacencyTolerance:settings.adjacencyTolerance];
    os_log(YSLogGeneral(), "Built palette: %lu variants in %.1fms",
           (unsigned long)palette.variantCount,
           (CFAbsoluteTimeGetCurrent() - paletteStart) * 1000.0);

    _cachedPalette = palette;
    _cachedPaletteIcons = iconImages;
    return palette;
}

#pragma mark - Playback Lifecycle

- (void)startPlayback {
    if (_playing || ![_bridge prepareForPlayback]) {
        return;
    }

    _settings = YSSettingsLoad(YES);
    _bridge.triggerEnabled = _settings.enabled;
    if (!_settings.enabled) {
        return;
    }

    NSURL *videoURL = [self selectedVideoURL];
    if (!videoURL) {
        [_bridge showErrorMessage:YSLocalizedString(@"No videos to play.\nAdd a video in Settings → YarimasuneSugi.")];
        return;
    }

    YSVideoTrackSpec *trackSpec = [YSVideoTrackSpec specWithURL:videoURL];
    if (!trackSpec) {
        [_bridge showErrorMessage:[NSString stringWithFormat:YSLocalizedString(@"Could not load video “%@”."), videoURL.lastPathComponent]];
        return;
    }

    NSArray<UIImage *> *iconImages = [[YSIconLibrary sharedLibrary] iconImagesWithIconManager:_bridge.iconManager
                                                                              homeScreenOwner:_bridge.homeScreenOwner];
    if (iconImages.count == 0) {
        [_bridge showErrorMessage:YSLocalizedString(@"Could not load app icons.")];
        return;
    }

    YSIconPalette *palette = [self paletteForIconImages:iconImages settings:_settings];

    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    _playing = YES;
    _bridge.playbackActive = YES;

    UIView *hostView = _bridge.homeScreenViewController.view;
    YSMosaicView *mosaic = [[YSMosaicView alloc] initWithFrame:hostView.bounds
                                                    iconImages:iconImages
                                                       palette:palette
                                                     longCells:_settings.longCells
                                                   orientation:_settings.orientation
                                                   naturalSize:trackSpec.naturalSize
                                            preferredTransform:trackSpec.preferredTransform];
    mosaic.alpha = 0.0;

    UITapGestureRecognizer *exitTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleExitDoubleTap:)];
    exitTap.numberOfTapsRequired = 2;
    [mosaic addGestureRecognizer:exitTap];

    [hostView addSubview:mosaic];
    [mosaic layoutIfNeeded];
    _mosaicView = mosaic;

    CGSize bufferSize = [mosaic preferredBufferSize];
    __weak typeof(self) weakSelf = self;
    __weak YSMosaicView *weakMosaic = mosaic;
    NSString *videoName = videoURL.lastPathComponent;
    YSVideoSession *session = [[YSVideoSession alloc] initWithTrackSpec:trackSpec
                                                             bufferSize:bufferSize
                                                           frameHandler:^(CVPixelBufferRef pixelBuffer) {
        [weakMosaic renderPixelBuffer:pixelBuffer];
    } completionHandler:^(BOOL failed) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        [strongSelf stopPlaybackAnimated:YES];
        if (failed) {
            [strongSelf->_bridge showErrorMessage:[NSString stringWithFormat:YSLocalizedString(@"An error occurred while playing “%@”."), videoName]];
        }
    }];
    _videoSession = session;

    [_bridge suppressChromeWithMosaicView:mosaic completion:^(BOOL finished) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (finished && strongSelf && strongSelf->_playing && strongSelf->_mosaicView == weakMosaic) {
            [weakMosaic showExitHintBriefly];
        }
    }];

    [session start];
    os_log(YSLogGeneral(), "Playback started: %{public}@ natural=%.0fx%.0f display=%.0fx%.0f buffer=%.0fx%.0f",
           videoName,
           trackSpec.naturalSize.width, trackSpec.naturalSize.height,
           trackSpec.displaySize.width, trackSpec.displaySize.height,
           bufferSize.width, bufferSize.height);
}

- (void)handleExitDoubleTap:(UITapGestureRecognizer *)tap {
    if (tap.state == UIGestureRecognizerStateRecognized) {
        os_log(YSLogGeneral(), "Double-tap exit triggered");
        [self stopPlaybackAnimated:YES];
    }
}

- (void)stopPlaybackAnimated:(BOOL)animated {
    if (!_playing) {
        return;
    }
    _playing = NO;
    _bridge.playbackActive = NO;

    [_videoSession stop];
    _videoSession = nil;

    YSMosaicView *mosaic = _mosaicView;
    _mosaicView = nil;
    [_bridge restoreChromeRemovingMosaicView:mosaic animated:animated];

    os_log(YSLogGeneral(), "Playback stopped");
}

@end

static void YSPreferencesChangedCallback(CFNotificationCenterRef center,
                                         void *observer,
                                         CFStringRef name,
                                         const void *object,
                                         CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[YSController sharedController] reloadPreferences];
    });
}
