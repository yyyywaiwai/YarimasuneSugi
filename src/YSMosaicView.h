#import <CoreVideo/CoreVideo.h>
#import <UIKit/UIKit.h>
#import "YSShared.h"

@class YSIconPalette;

@interface YSMosaicView : UIView

- (instancetype)initWithFrame:(CGRect)frame
                   iconImages:(NSArray<UIImage *> *)iconImages
                      palette:(YSIconPalette *)palette
                    longCells:(NSUInteger)longCells
                  orientation:(YSOrientationMode)orientation
                  naturalSize:(CGSize)naturalSize
           preferredTransform:(CGAffineTransform)preferredTransform;

// Pixel buffer size (in the video's encoded orientation) that gives a few
// samples per cell. Valid after the view has been laid out.
- (CGSize)preferredBufferSize;

- (void)renderPixelBuffer:(CVPixelBufferRef)pixelBuffer;
- (void)showExitHintBriefly;

@end
