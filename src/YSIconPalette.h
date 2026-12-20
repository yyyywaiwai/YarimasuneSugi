#import <UIKit/UIKit.h>

#define YS_NO_VARIANT UINT16_MAX

// Maps video colors to app icons. A "variant" is an icon drawn at a given
// opacity over the black canvas, which widens the palette toward dark tones.
@interface YSIconPalette : NSObject

@property (nonatomic, readonly) NSUInteger iconCount;
@property (nonatomic, readonly) NSUInteger variantCount;
@property (nonatomic, readonly) BOOL usesBrightnessLevels;

// 0...1: at 1 the closest color always wins, even when a neighbor already shows
// the same icon; lower values trade color accuracy for keeping identical icons apart.
@property (nonatomic, assign) float adjacencyTolerance;

- (instancetype)initWithIconImages:(NSArray<UIImage *> *)images
               useBrightnessLevels:(BOOL)useLevels
                adjacencyTolerance:(float)adjacencyTolerance;

// Per-variant tables, variantCount entries each, valid for the palette's lifetime.
@property (nonatomic, readonly) const uint16_t *variantIcons;
@property (nonatomic, readonly) const float *variantOpacities;

// rgb holds count packed RGB triplets for a row-major grid with the given
// number of columns. variants holds the previous choice for each cell (or
// YS_NO_VARIANT) and is updated in place. A previous choice is kept while it is
// still nearly as good as the best one, which avoids flicker.
- (void)chooseVariantsForColors:(const uint8_t *)rgb
                          count:(NSUInteger)count
                        columns:(NSUInteger)columns
                       variants:(uint16_t *)variants;

@end
