#import "YSIconPalette.h"
#import <math.h>

#define YS_LUT_BITS 5
#define YS_LUT_SIDE (1 << YS_LUT_BITS)
#define YS_LUT_SIZE (YS_LUT_SIDE * YS_LUT_SIDE * YS_LUT_SIDE)
#define YS_STATS_SIDE 16
// Closest distinct icons kept per lookup bin, as alternatives to a duplicate neighbor.
#define YS_LUT_CANDIDATES 8

// Keep the previous icon while it is within this Oklab distance of the best match.
static const float kYSHysteresis = 0.03f;
// Prefer icons with a uniform color over busy ones with the same average.
static const float kYSVariancePenalty = 0.12f;
// Cost of one neighbor showing the same icon at zero tolerance, in Oklab units.
static const float kYSMaxAdjacencyPenalty = 0.35f;

typedef struct {
    float L, a, b;
} YSLab;

typedef struct {
    uint16_t icon;
    float opacity;
    YSLab lab;
    float penalty;
} YSVariant;

static inline float YSLinearize(float c) {
    return c <= 0.04045f ? c / 12.92f : powf((c + 0.055f) / 1.055f, 2.4f);
}

// sRGB components in [0, 1] -> Oklab.
static YSLab YSOklabFromSRGB(float r, float g, float b) {
    r = YSLinearize(r);
    g = YSLinearize(g);
    b = YSLinearize(b);
    float l = cbrtf(0.4122214708f * r + 0.5363325363f * g + 0.0514459929f * b);
    float m = cbrtf(0.2119034982f * r + 0.6806995451f * g + 0.1073969566f * b);
    float s = cbrtf(0.0883024619f * r + 0.2817188376f * g + 0.6299787005f * b);
    return (YSLab){
        0.2104542553f * l + 0.7936177850f * m - 0.0040720468f * s,
        1.9779984951f * l - 2.4285922050f * m + 0.4505937099f * s,
        0.0259040371f * l + 0.7827717662f * m - 0.8086757660f * s,
    };
}

static inline float YSLabDistanceSq(YSLab x, YSLab y) {
    float dL = x.L - y.L, da = x.a - y.a, db = x.b - y.b;
    return dL * dL + da * da + db * db;
}

static inline float YSVariantBaseCost(YSLab target, YSVariant variant) {
    return sqrtf(YSLabDistanceSq(target, variant.lab)) + variant.penalty;
}

static inline NSUInteger YSLutIndex(uint8_t r, uint8_t g, uint8_t b) {
    int shift = 8 - YS_LUT_BITS;
    return ((NSUInteger)(r >> shift) << (2 * YS_LUT_BITS)) | ((NSUInteger)(g >> shift) << YS_LUT_BITS) | (b >> shift);
}

@implementation YSIconPalette {
    YSVariant *_variants;
    NSUInteger _variantCount;
    uint16_t *_variantIcons;
    float *_variantOpacities;
    YSLab *_binLab;
    uint16_t *_lut;
    NSUInteger _levelCount;
    float _adjacencyPenalty;
}

- (instancetype)initWithIconImages:(NSArray<UIImage *> *)images
               useBrightnessLevels:(BOOL)useLevels
                adjacencyTolerance:(float)adjacencyTolerance {
    self = [super init];
    if (!self) {
        return nil;
    }

    static const float kLevels[] = {1.0f, 0.78f, 0.6f, 0.45f, 0.32f, 0.22f};
    NSUInteger levelCount = useLevels ? sizeof(kLevels) / sizeof(kLevels[0]) : 1;
    _usesBrightnessLevels = useLevels;
    _levelCount = levelCount;
    [self setAdjacencyTolerance:adjacencyTolerance];

    NSUInteger maxIcons = (YS_NO_VARIANT - 1) / levelCount;
    _iconCount = MIN(images.count, maxIcons);
    _variants = calloc(MAX(_iconCount * levelCount, 1), sizeof(YSVariant));

    uint8_t *pixels = calloc(YS_STATS_SIDE * YS_STATS_SIDE * 4, 1);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, YS_STATS_SIDE, YS_STATS_SIDE, 8, YS_STATS_SIDE * 4, space,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);

    if (ctx) {
        CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
        CGRect rect = CGRectMake(0, 0, YS_STATS_SIDE, YS_STATS_SIDE);
        for (NSUInteger i = 0; i < _iconCount; i++) {
            CGImageRef cgImage = images[i].CGImage;
            if (!cgImage) {
                continue;
            }
            CGContextClearRect(ctx, rect);
            CGContextDrawImage(ctx, rect, cgImage);

            // Alpha-weighted mean color (premultiplied sums / alpha sum).
            double sr = 0, sg = 0, sb = 0, sa = 0;
            for (int p = 0; p < YS_STATS_SIDE * YS_STATS_SIDE; p++) {
                const uint8_t *px = pixels + p * 4;
                sr += px[0];
                sg += px[1];
                sb += px[2];
                sa += px[3];
            }
            float mr = sa > 0 ? (float)(sr / sa) : 0.0f;
            float mg = sa > 0 ? (float)(sg / sa) : 0.0f;
            float mb = sa > 0 ? (float)(sb / sa) : 0.0f;
            YSLab mean = YSOklabFromSRGB(mr, mg, mb);

            double var = 0;
            int opaque = 0;
            for (int p = 0; p < YS_STATS_SIDE * YS_STATS_SIDE; p++) {
                const uint8_t *px = pixels + p * 4;
                if (px[3] < 128) {
                    continue;
                }
                float inv = 1.0f / px[3];
                var += YSLabDistanceSq(YSOklabFromSRGB(px[0] * inv, px[1] * inv, px[2] * inv), mean);
                opaque++;
            }
            float sigma = opaque > 0 ? sqrtf((float)(var / opaque)) : 0.0f;

            // The canvas is black and Core Animation blends in encoded sRGB, so an
            // icon at opacity o shows roughly o * its mean color.
            for (NSUInteger l = 0; l < levelCount; l++) {
                float o = kLevels[l];
                _variants[_variantCount++] = (YSVariant){
                    .icon = (uint16_t)i,
                    .opacity = o,
                    .lab = YSOklabFromSRGB(mr * o, mg * o, mb * o),
                    .penalty = kYSVariancePenalty * sigma * o,
                };
            }
        }
        CGContextRelease(ctx);
    }
    free(pixels);

    _variantIcons = malloc(sizeof(uint16_t) * MAX(_variantCount, 1));
    _variantOpacities = malloc(sizeof(float) * MAX(_variantCount, 1));
    for (NSUInteger v = 0; v < _variantCount; v++) {
        _variantIcons[v] = _variants[v].icon;
        _variantOpacities[v] = _variants[v].opacity;
    }

    _binLab = malloc(sizeof(YSLab) * YS_LUT_SIZE);
    _lut = malloc(sizeof(uint16_t) * YS_LUT_SIZE * YS_LUT_CANDIDATES);
    [self buildLookupTable];
    return self;
}

- (void)dealloc {
    free(_variants);
    free(_variantIcons);
    free(_variantOpacities);
    free(_binLab);
    free(_lut);
}

- (void)setAdjacencyTolerance:(float)adjacencyTolerance {
    float clamped = fminf(fmaxf(adjacencyTolerance, 0.0f), 1.0f);
    _adjacencyTolerance = clamped;
    _adjacencyPenalty = kYSMaxAdjacencyPenalty * (1.0f - clamped);
}

- (void)buildLookupTable {
    YSVariant *variants = _variants;
    NSUInteger variantCount = _variantCount;
    NSUInteger levelCount = _levelCount;
    YSLab *binLab = _binLab;
    uint16_t *lut = _lut;
    float step = 256.0f / YS_LUT_SIDE;

    dispatch_apply(YS_LUT_SIDE, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^(size_t ri) {
        for (int gi = 0; gi < YS_LUT_SIDE; gi++) {
            for (int bi = 0; bi < YS_LUT_SIDE; bi++) {
                NSUInteger idx = (ri << (2 * YS_LUT_BITS)) | ((NSUInteger)gi << YS_LUT_BITS) | (NSUInteger)bi;
                YSLab lab = YSOklabFromSRGB(((float)ri + 0.5f) * step / 255.0f,
                                            ((float)gi + 0.5f) * step / 255.0f,
                                            ((float)bi + 0.5f) * step / 255.0f);
                binLab[idx] = lab;

                // Best variant of each icon (variants are grouped per icon), keeping
                // the closest YS_LUT_CANDIDATES icons sorted by score.
                float topScores[YS_LUT_CANDIDATES];
                uint16_t topVariants[YS_LUT_CANDIDATES];
                int topCount = 0;
                for (NSUInteger first = 0; first < variantCount; first += levelCount) {
                    float best = (topCount == YS_LUT_CANDIDATES) ? topScores[YS_LUT_CANDIDATES - 1] : INFINITY;
                    uint16_t bestVariant = YS_NO_VARIANT;
                    for (NSUInteger v = first; v < first + levelCount; v++) {
                        float penalty = variants[v].penalty;
                        float maxDist = best - penalty;
                        if (maxDist <= 0.0f) {
                            continue;
                        }
                        float d2 = YSLabDistanceSq(lab, variants[v].lab);
                        if (d2 >= maxDist * maxDist) {
                            continue;
                        }
                        float score = sqrtf(d2) + penalty;
                        if (score < best) {
                            best = score;
                            bestVariant = (uint16_t)v;
                        }
                    }
                    if (bestVariant == YS_NO_VARIANT) {
                        continue;
                    }
                    int pos = topCount < YS_LUT_CANDIDATES ? topCount++ : YS_LUT_CANDIDATES - 1;
                    while (pos > 0 && topScores[pos - 1] > best) {
                        topScores[pos] = topScores[pos - 1];
                        topVariants[pos] = topVariants[pos - 1];
                        pos--;
                    }
                    topScores[pos] = best;
                    topVariants[pos] = bestVariant;
                }
                uint16_t *slot = lut + idx * YS_LUT_CANDIDATES;
                for (int k = 0; k < YS_LUT_CANDIDATES; k++) {
                    slot[k] = k < topCount ? topVariants[k] : YS_NO_VARIANT;
                }
            }
        }
    });
}

- (NSUInteger)variantCount {
    return _variantCount;
}

- (const uint16_t *)variantIcons {
    return _variantIcons;
}

- (const float *)variantOpacities {
    return _variantOpacities;
}

- (void)chooseVariantsForColors:(const uint8_t *)rgb
                          count:(NSUInteger)count
                        columns:(NSUInteger)columns
                       variants:(uint16_t *)variants {
    if (_variantCount == 0 || columns == 0) {
        return;
    }
    const YSVariant *table = _variants;
    float adjacencyPenalty = _adjacencyPenalty;

    if (adjacencyPenalty <= 0.0f) {
        for (NSUInteger i = 0; i < count; i++) {
            const uint8_t *c = rgb + i * 3;
            NSUInteger bin = YSLutIndex(c[0], c[1], c[2]);
            uint16_t bestCandidate = _lut[bin * YS_LUT_CANDIDATES];
            if (bestCandidate == YS_NO_VARIANT) {
                continue;
            }
            uint16_t prev = variants[i] < _variantCount ? variants[i] : YS_NO_VARIANT;
            if (prev != YS_NO_VARIANT && prev != bestCandidate) {
                YSLab lab = _binLab[bin];
                float bestScore = YSVariantBaseCost(lab, table[bestCandidate]);
                float prevScore = YSVariantBaseCost(lab, table[prev]) - kYSHysteresis;
                variants[i] = (prevScore < bestScore) ? prev : bestCandidate;
            } else {
                variants[i] = bestCandidate;
            }
        }
        return;
    }

    // Row-major scan: left and top neighbors already hold this frame's choice,
    // right and bottom still hold the previous frame's.
    for (NSUInteger i = 0; i < count; i++) {
        const uint8_t *c = rgb + i * 3;
        NSUInteger bin = YSLutIndex(c[0], c[1], c[2]);
        const uint16_t *candidates = _lut + bin * YS_LUT_CANDIDATES;
        uint16_t prev = variants[i] < _variantCount ? variants[i] : YS_NO_VARIANT;
        YSLab lab = _binLab[bin];

        NSUInteger col = i % columns;
        uint16_t around[4] = {
            col > 0 ? variants[i - 1] : YS_NO_VARIANT,
            i >= columns ? variants[i - columns] : YS_NO_VARIANT,
            (col + 1 < columns && i + 1 < count) ? variants[i + 1] : YS_NO_VARIANT,
            (i + columns < count) ? variants[i + columns] : YS_NO_VARIANT,
        };
        uint16_t neighbors[4];
        int neighborCount = 0;
        for (int n = 0; n < 4; n++) {
            if (around[n] < _variantCount) {
                neighbors[neighborCount++] = table[around[n]].icon;
            }
        }

        float bestScore = INFINITY;
        uint16_t choice = candidates[0];
        BOOL sawPrev = NO;
        for (int k = 0; k <= YS_LUT_CANDIDATES; k++) {
            uint16_t v;
            if (k < YS_LUT_CANDIDATES) {
                v = candidates[k];
                if (v == prev) {
                    sawPrev = YES;
                }
            } else {
                if (sawPrev) {
                    break;
                }
                v = prev;
            }
            if (v == YS_NO_VARIANT) {
                continue;
            }
            float score = YSVariantBaseCost(lab, table[v]);
            if (v == prev) {
                score -= kYSHysteresis;
            }
            uint16_t icon = table[v].icon;
            for (int n = 0; n < neighborCount; n++) {
                if (neighbors[n] == icon) {
                    score += adjacencyPenalty;
                }
            }
            if (score < bestScore) {
                bestScore = score;
                choice = v;
            }
        }
        variants[i] = choice;
    }
}

@end
