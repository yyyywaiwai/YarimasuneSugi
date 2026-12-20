#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <UIKit/UIKit.h>

@interface YSVideoTrackSpec : NSObject

@property (nonatomic, strong, readonly) AVURLAsset *asset;
@property (nonatomic, assign, readonly) CGSize naturalSize;
@property (nonatomic, assign, readonly) CGAffineTransform preferredTransform;
@property (nonatomic, assign, readonly) CGSize displaySize;

+ (instancetype)specWithURL:(NSURL *)url;

@end

@interface YSVideoSession : NSObject

- (instancetype)initWithTrackSpec:(YSVideoTrackSpec *)spec
                       bufferSize:(CGSize)bufferSize
                     frameHandler:(void (^)(CVPixelBufferRef pixelBuffer))frameHandler
                completionHandler:(void (^)(BOOL failed))completionHandler;

- (void)start;
- (void)stop;

@end
