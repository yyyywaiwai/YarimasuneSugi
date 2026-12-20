#import "YSVideoSession.h"
#import "YSLog.h"

#import <QuartzCore/QuartzCore.h>

@interface YSDisplayLinkProxy : NSObject
- (instancetype)initWithTarget:(id)target selector:(SEL)selector;
- (void)step:(CADisplayLink *)link;
@end

@implementation YSDisplayLinkProxy {
    __weak id _target;
    SEL _selector;
}

- (instancetype)initWithTarget:(id)target selector:(SEL)selector {
    self = [super init];
    if (self) {
        _target = target;
        _selector = selector;
    }
    return self;
}

- (void)step:(CADisplayLink *)link {
    id target = _target;
    if (!target) {
        [link invalidate];
        return;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    [target performSelector:_selector withObject:link];
#pragma clang diagnostic pop
}

@end

@implementation YSVideoTrackSpec

+ (instancetype)specWithURL:(NSURL *)url {
    if (!url) {
        return nil;
    }
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    AVAssetTrack *videoTrack = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
#pragma clang diagnostic pop
    if (!videoTrack) {
        return nil;
    }
    CGSize naturalSize = videoTrack.naturalSize;
    if (naturalSize.width <= 0.0 || naturalSize.height <= 0.0) {
        return nil;
    }
    CGAffineTransform transform = videoTrack.preferredTransform;
    CGRect transformed = CGRectApplyAffineTransform(CGRectMake(0.0, 0.0, naturalSize.width, naturalSize.height), transform);
    CGSize displaySize = (transformed.size.width > 0.0 && transformed.size.height > 0.0) ? transformed.size : naturalSize;

    YSVideoTrackSpec *spec = [[self alloc] init];
    spec->_asset = asset;
    spec->_naturalSize = naturalSize;
    spec->_preferredTransform = transform;
    spec->_displaySize = displaySize;
    return spec;
}

@end

@implementation YSVideoSession {
    YSVideoTrackSpec *_spec;
    CGSize _bufferSize;
    void (^_frameHandler)(CVPixelBufferRef);
    void (^_completionHandler)(BOOL);

    AVPlayer *_player;
    AVPlayerItemVideoOutput *_videoOutput;
    CADisplayLink *_displayLink;
    NSMutableArray<id> *_observers;

    NSString *_savedAudioCategory;
    NSString *_savedAudioMode;
    AVAudioSessionCategoryOptions _savedAudioOptions;
    BOOL _hasSavedAudioSession;
    BOOL _running;
}

- (instancetype)initWithTrackSpec:(YSVideoTrackSpec *)spec
                       bufferSize:(CGSize)bufferSize
                     frameHandler:(void (^)(CVPixelBufferRef pixelBuffer))frameHandler
                completionHandler:(void (^)(BOOL failed))completionHandler {
    self = [super init];
    if (self) {
        _spec = spec;
        _bufferSize = bufferSize;
        _frameHandler = [frameHandler copy];
        _completionHandler = [completionHandler copy];
        _observers = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (void)activateAudioSession {
    AVAudioSession *session = AVAudioSession.sharedInstance;
    _savedAudioCategory = [session.category copy];
    _savedAudioMode = [session.mode copy];
    _savedAudioOptions = session.categoryOptions;
    _hasSavedAudioSession = YES;

    NSError *sessionErr = nil;
    if (![session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:0 error:&sessionErr] ||
        ![session setActive:YES error:&sessionErr]) {
        os_log_error(YSLogGeneral(), "AVAudioSession error: %{public}@", sessionErr);
    }
}

- (void)restoreAudioSession {
    if (!_hasSavedAudioSession) {
        return;
    }
    _hasSavedAudioSession = NO;
    AVAudioSession *session = AVAudioSession.sharedInstance;
    [session setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
    if (_savedAudioCategory) {
        [session setCategory:_savedAudioCategory
                        mode:_savedAudioMode ?: AVAudioSessionModeDefault
                     options:_savedAudioOptions
                       error:nil];
    }
}

- (void)start {
    if (_running || !_spec) {
        return;
    }
    _running = YES;
    [self activateAudioSession];

    AVPlayerItemVideoOutput *output = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{
        (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
        (id)kCVPixelBufferWidthKey : @(_bufferSize.width),
        (id)kCVPixelBufferHeightKey : @(_bufferSize.height),
    }];
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:_spec.asset];
    [item addOutput:output];

    AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
    player.preventsDisplaySleepDuringVideoPlayback = YES;
    _videoOutput = output;
    _player = player;

    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    __weak typeof(self) weakSelf = self;
    [_observers addObject:[nc addObserverForName:AVPlayerItemDidPlayToEndTimeNotification
                                          object:item
                                           queue:NSOperationQueue.mainQueue
                                      usingBlock:^(NSNotification *note) {
        os_log(YSLogGeneral(), "Video finished");
        [weakSelf finishWithFailure:NO];
    }]];
    [_observers addObject:[nc addObserverForName:AVPlayerItemFailedToPlayToEndTimeNotification
                                          object:item
                                           queue:NSOperationQueue.mainQueue
                                      usingBlock:^(NSNotification *note) {
        os_log_error(YSLogGeneral(), "Video playback failed: %{public}@", note.userInfo[AVPlayerItemFailedToPlayToEndTimeErrorKey]);
        [weakSelf finishWithFailure:YES];
    }]];
    [_observers addObject:[nc addObserverForName:AVAudioSessionInterruptionNotification
                                          object:AVAudioSession.sharedInstance
                                           queue:NSOperationQueue.mainQueue
                                      usingBlock:^(NSNotification *note) {
        NSNumber *type = note.userInfo[AVAudioSessionInterruptionTypeKey];
        if (type.unsignedIntegerValue == AVAudioSessionInterruptionTypeBegan) {
            os_log(YSLogGeneral(), "Audio session interrupted; stopping playback");
            [weakSelf finishWithFailure:NO];
        }
    }]];

    [player play];

    YSDisplayLinkProxy *proxy = [[YSDisplayLinkProxy alloc] initWithTarget:self selector:@selector(onDisplayLink:)];
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:proxy selector:@selector(step:)];
    [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    _displayLink = link;
}

- (void)finishWithFailure:(BOOL)failed {
    if (!_running) {
        return;
    }
    void (^completion)(BOOL) = _completionHandler;
    [self stop];
    if (completion) {
        completion(failed);
    }
}

- (void)onDisplayLink:(CADisplayLink *)link {
    AVPlayerItemVideoOutput *output = _videoOutput;
    if (!_running || !output || !_frameHandler) {
        return;
    }
    CMTime itemTime = [output itemTimeForHostTime:CACurrentMediaTime()];
    if (![output hasNewPixelBufferForItemTime:itemTime]) {
        return;
    }
    CVPixelBufferRef buffer = [output copyPixelBufferForItemTime:itemTime itemTimeForDisplay:NULL];
    if (buffer) {
        _frameHandler(buffer);
        CVPixelBufferRelease(buffer);
    }
}

- (void)stop {
    if (!_running && !_displayLink && !_player && !_hasSavedAudioSession) {
        return;
    }
    _running = NO;
    _frameHandler = nil;
    _completionHandler = nil;

    [_displayLink invalidate];
    _displayLink = nil;

    for (id observer in _observers) {
        [NSNotificationCenter.defaultCenter removeObserver:observer];
    }
    [_observers removeAllObjects];

    [_player pause];
    [_player replaceCurrentItemWithPlayerItem:nil];
    _player = nil;
    _videoOutput = nil;

    [self restoreAudioSession];
}

@end
