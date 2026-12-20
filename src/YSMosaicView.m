#import "YSMosaicView.h"
#import "YSIconPalette.h"
#import <QuartzCore/QuartzCore.h>

// Samples per cell along the video width when asking for a scaled pixel buffer.
static const CGFloat kYSSamplesPerCell = 4.0;

@implementation YSMosaicView {
    NSArray<UIImage *> *_iconImages;
    CGImageRef *_iconCGImages;
    YSIconPalette *_palette;
    NSUInteger _longCells;
    YSOrientationMode _orientation;
    CGSize _naturalSize;
    CGAffineTransform _videoTransform;
    CGAffineTransform _inverseVideoTransform;
    CGRect _displayBounds;

    UIView *_stageView;
    CALayer *_gridLayer;
    NSMutableArray<CALayer *> *_cellLayers;
    UILabel *_hintLabel;

    NSUInteger _columns;
    NSUInteger _rows;
    NSUInteger _cellCount;
    CGFloat _cellPitch;
    CGPoint _gridOrigin;
    CGSize _stageSize;

    uint8_t *_cellRGB;
    uint32_t *_sums;
    uint16_t *_variants;
    uint16_t *_shown;

    size_t _mapWidth;
    size_t _mapHeight;
    int32_t *_mapX;
    int32_t *_mapY;
}

- (instancetype)initWithFrame:(CGRect)frame
                   iconImages:(NSArray<UIImage *> *)iconImages
                      palette:(YSIconPalette *)palette
                    longCells:(NSUInteger)longCells
                  orientation:(YSOrientationMode)orientation
                  naturalSize:(CGSize)naturalSize
           preferredTransform:(CGAffineTransform)preferredTransform {
    self = [super initWithFrame:frame];
    if (!self) {
        return nil;
    }

    _iconImages = [iconImages copy];
    _iconCGImages = calloc(MAX(_iconImages.count, 1), sizeof(CGImageRef));
    for (NSUInteger i = 0; i < _iconImages.count; i++) {
        _iconCGImages[i] = _iconImages[i].CGImage;
    }

    _palette = palette;
    _longCells = MAX(longCells, (NSUInteger)YS_MIN_COLUMNS);
    _orientation = orientation;
    _naturalSize = CGSizeMake(MAX(naturalSize.width, 1.0), MAX(naturalSize.height, 1.0));
    _videoTransform = preferredTransform;
    CGFloat det = preferredTransform.a * preferredTransform.d - preferredTransform.b * preferredTransform.c;
    _inverseVideoTransform = fabs(det) > 1e-6 ? CGAffineTransformInvert(preferredTransform) : CGAffineTransformIdentity;

    CGRect bounds = CGRectApplyAffineTransform(CGRectMake(0.0, 0.0, _naturalSize.width, _naturalSize.height), preferredTransform);
    _displayBounds = (bounds.size.width > 0.0 && bounds.size.height > 0.0)
                         ? bounds
                         : CGRectMake(0.0, 0.0, _naturalSize.width, _naturalSize.height);
    _cellLayers = [NSMutableArray array];

    self.backgroundColor = UIColor.blackColor;
    self.clipsToBounds = YES;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    _stageView = [[UIView alloc] initWithFrame:self.bounds];
    _stageView.userInteractionEnabled = NO;
    _stageView.clipsToBounds = YES;
    [self addSubview:_stageView];

    _gridLayer = [CALayer layer];
    [_stageView.layer addSublayer:_gridLayer];

    _hintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _hintLabel.text = YSLocalizedString(@"Double-tap to exit");
    _hintLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    _hintLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.88];
    _hintLabel.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    _hintLabel.textAlignment = NSTextAlignmentCenter;
    _hintLabel.layer.cornerRadius = 13.0;
    _hintLabel.layer.masksToBounds = YES;
    _hintLabel.alpha = 0.0;
    [_stageView addSubview:_hintLabel];

    return self;
}

- (void)dealloc {
    [self freeCellBuffers];
    free(_iconCGImages);
    free(_mapX);
    free(_mapY);
}

- (void)freeCellBuffers {
    free(_cellRGB);
    free(_sums);
    free(_variants);
    free(_shown);
    _cellRGB = NULL;
    _sums = NULL;
    _variants = NULL;
    _shown = NULL;
}

- (void)safeAreaInsetsDidChange {
    [super safeAreaInsetsDidChange];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGRect hostBounds = self.bounds;
    if (hostBounds.size.width <= 0.0 || hostBounds.size.height <= 0.0) {
        return;
    }
    CGFloat screenScale = self.window.screen.scale > 0.0 ? self.window.screen.scale : UIScreen.mainScreen.scale;

    BOOL hostLandscape = hostBounds.size.width > hostBounds.size.height;
    BOOL wantLandscape = _orientation == YSOrientationModeAuto
                             ? (_displayBounds.size.width > _displayBounds.size.height)
                             : (_orientation == YSOrientationModeLandscape);
    // Rotate 90deg clockwise (notch on the left on a portrait iPhone) when needed.
    BOOL rotate = hostLandscape != wantLandscape;
    CGFloat stageW = rotate ? hostBounds.size.height : hostBounds.size.width;
    CGFloat stageH = rotate ? hostBounds.size.width : hostBounds.size.height;
    UIEdgeInsets hostSafe = self.safeAreaInsets;
    CGFloat bottomSafe = rotate ? hostSafe.left : hostSafe.bottom;

    _stageView.transform = CGAffineTransformIdentity;
    _stageView.bounds = CGRectMake(0.0, 0.0, stageW, stageH);
    _stageView.center = CGPointMake(CGRectGetMidX(hostBounds), CGRectGetMidY(hostBounds));
    _stageView.transform = rotate ? CGAffineTransformMakeRotation(M_PI_2) : CGAffineTransformIdentity;

    // Square cells cover the whole stage; edge cells may be partly clipped.
    CGFloat pitch = ceil((MAX(stageW, stageH) / (CGFloat)_longCells) * screenScale) / screenScale;
    NSUInteger columns = (NSUInteger)ceil(stageW / pitch);
    NSUInteger rows = (NSUInteger)ceil(stageH / pitch);
    CGFloat gridW = pitch * columns;
    CGFloat gridH = pitch * rows;
    CGPoint origin = CGPointMake(floor((stageW - gridW) * 0.5 * screenScale) / screenScale,
                                 floor((stageH - gridH) * 0.5 * screenScale) / screenScale);

    BOOL geometryChanged = columns != _columns || rows != _rows || pitch != _cellPitch ||
                           !CGPointEqualToPoint(origin, _gridOrigin) || !CGSizeEqualToSize(_stageSize, CGSizeMake(stageW, stageH));
    if (geometryChanged) {
        [self rebuildGridWithColumns:columns rows:rows pitch:pitch origin:origin screenScale:screenScale];
        _stageSize = CGSizeMake(stageW, stageH);
        _mapWidth = 0;
        _mapHeight = 0;
    }

    CGFloat hintH = 26.0;
    CGSize hintTextSize = [_hintLabel sizeThatFits:CGSizeMake(MAX(stageW - 32.0, 0.0), hintH)];
    CGFloat hintW = MIN(MAX(ceil(hintTextSize.width) + 28.0, 148.0), MAX(stageW - 32.0, 0.0));
    _hintLabel.frame = CGRectMake((stageW - hintW) * 0.5, stageH - MAX(bottomSafe, 10.0) - hintH - 4.0, hintW, hintH);
}

- (void)rebuildGridWithColumns:(NSUInteger)columns
                          rows:(NSUInteger)rows
                         pitch:(CGFloat)pitch
                        origin:(CGPoint)origin
                   screenScale:(CGFloat)screenScale {
    NSUInteger count = columns * rows;
    if (count != _cellCount) {
        for (CALayer *layer in _cellLayers) {
            [layer removeFromSuperlayer];
        }
        [_cellLayers removeAllObjects];
        [self freeCellBuffers];

        _cellRGB = calloc(count * 3, sizeof(uint8_t));
        _sums = calloc(count * 4, sizeof(uint32_t));
        _variants = malloc(count * sizeof(uint16_t));
        _shown = malloc(count * sizeof(uint16_t));
        for (NSUInteger i = 0; i < count; i++) {
            _variants[i] = YS_NO_VARIANT;
            _shown[i] = YS_NO_VARIANT;
        }

        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        for (NSUInteger i = 0; i < count; i++) {
            CALayer *cell = [CALayer layer];
            cell.contentsGravity = kCAGravityResizeAspect;
            cell.contentsScale = screenScale;
            cell.minificationFilter = kCAFilterTrilinear;
            cell.opacity = 0.0f;
            [_gridLayer addSublayer:cell];
            [_cellLayers addObject:cell];
        }
        [CATransaction commit];
    }

    _columns = columns;
    _rows = rows;
    _cellCount = count;
    _cellPitch = pitch;
    _gridOrigin = origin;

    CGFloat gap = MAX(0.5, floor(pitch * 0.05 * screenScale) / screenScale);
    CGFloat side = pitch - gap;
    CGFloat inset = gap * 0.5;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _gridLayer.frame = CGRectMake(origin.x, origin.y, pitch * columns, pitch * rows);
    for (NSUInteger r = 0; r < rows; r++) {
        for (NSUInteger c = 0; c < columns; c++) {
            _cellLayers[r * columns + c].frame = CGRectMake(c * pitch + inset, r * pitch + inset, side, side);
        }
    }
    [CATransaction commit];
}

// Aspect-fill video rect in grid coordinates.
- (CGRect)videoRectInGrid {
    CGFloat vw = MAX(_displayBounds.size.width, 1.0);
    CGFloat vh = MAX(_displayBounds.size.height, 1.0);
    CGFloat s = MAX(_stageSize.width / vw, _stageSize.height / vh);
    return CGRectMake(-_gridOrigin.x + (_stageSize.width - vw * s) * 0.5,
                      -_gridOrigin.y + (_stageSize.height - vh * s) * 0.5,
                      vw * s,
                      vh * s);
}

- (CGSize)preferredBufferSize {
    if (_cellPitch <= 0.0) {
        return _naturalSize;
    }
    CGRect videoRect = [self videoRectInGrid];
    CGFloat cellsAcross = videoRect.size.width / _cellPitch;
    CGFloat factor = MIN(1.0, (cellsAcross * kYSSamplesPerCell) / MAX(_displayBounds.size.width, 1.0));
    CGFloat w = MAX(16.0, round(_naturalSize.width * factor / 2.0) * 2.0);
    CGFloat h = MAX(16.0, round(_naturalSize.height * factor / 2.0) * 2.0);
    return CGSizeMake(w, h);
}

- (int32_t)cellColumnForU:(CGFloat)u videoRect:(CGRect)videoRect {
    CGFloat x = videoRect.origin.x + u * videoRect.size.width;
    NSInteger c = (NSInteger)floor(x / _cellPitch);
    return (c >= 0 && c < (NSInteger)_columns) ? (int32_t)c : -1;
}

- (int32_t)cellRowOffsetForV:(CGFloat)v videoRect:(CGRect)videoRect {
    CGFloat y = videoRect.origin.y + v * videoRect.size.height;
    NSInteger r = (NSInteger)floor(y / _cellPitch);
    return (r >= 0 && r < (NSInteger)_rows) ? (int32_t)(r * _columns) : -1;
}

// Cell index of buffer pixel (x, y) is mapX[x] + mapY[y]; -1 in either means cropped.
// An axis-aligned transform (0/90/180/270deg, with or without mirror) keeps each
// display axis tied to one buffer axis.
- (void)buildMappingForBufferWidth:(size_t)width height:(size_t)height {
    free(_mapX);
    free(_mapY);
    _mapX = malloc(width * sizeof(int32_t));
    _mapY = malloc(height * sizeof(int32_t));
    _mapWidth = width;
    _mapHeight = height;

    CGRect videoRect = [self videoRectInGrid];
    BOOL transposed = fabs(_videoTransform.b) > fabs(_videoTransform.a);
    CGFloat dispW = MAX(_displayBounds.size.width, 1.0);
    CGFloat dispH = MAX(_displayBounds.size.height, 1.0);

    for (size_t x = 0; x < width; x++) {
        CGFloat nx = ((CGFloat)x + 0.5) / (CGFloat)width;
        CGPoint p = CGPointApplyAffineTransform(CGPointMake(nx * _naturalSize.width, 0.0), _videoTransform);
        if (transposed) {
            CGFloat v = (p.y - _displayBounds.origin.y) / dispH;
            _mapX[x] = [self cellRowOffsetForV:v videoRect:videoRect];
        } else {
            CGFloat u = (p.x - _displayBounds.origin.x) / dispW;
            _mapX[x] = [self cellColumnForU:u videoRect:videoRect];
        }
    }
    for (size_t y = 0; y < height; y++) {
        CGFloat ny = ((CGFloat)y + 0.5) / (CGFloat)height;
        CGPoint p = CGPointApplyAffineTransform(CGPointMake(0.0, ny * _naturalSize.height), _videoTransform);
        if (transposed) {
            CGFloat u = (p.x - _displayBounds.origin.x) / dispW;
            _mapY[y] = [self cellColumnForU:u videoRect:videoRect];
        } else {
            CGFloat v = (p.y - _displayBounds.origin.y) / dispH;
            _mapY[y] = [self cellRowOffsetForV:v videoRect:videoRect];
        }
    }
}

- (void)sampleNearestPixelForEmptyCell:(NSUInteger)cellIndex
                             videoRect:(CGRect)videoRect
                                  base:(const uint8_t *)base
                                 width:(size_t)width
                                height:(size_t)height
                           bytesPerRow:(size_t)bytesPerRow {
    NSUInteger r = cellIndex / _columns;
    NSUInteger c = cellIndex % _columns;
    CGFloat u = (((CGFloat)c + 0.5) * _cellPitch - videoRect.origin.x) / MAX(videoRect.size.width, 1.0);
    CGFloat v = (((CGFloat)r + 0.5) * _cellPitch - videoRect.origin.y) / MAX(videoRect.size.height, 1.0);
    u = MIN(MAX(u, 0.0), 1.0);
    v = MIN(MAX(v, 0.0), 1.0);

    CGPoint displayPt = CGPointMake(_displayBounds.origin.x + u * _displayBounds.size.width,
                                    _displayBounds.origin.y + v * _displayBounds.size.height);
    CGPoint naturalPt = CGPointApplyAffineTransform(displayPt, _inverseVideoTransform);
    NSInteger bx = (NSInteger)floor((naturalPt.x / _naturalSize.width) * (CGFloat)width);
    NSInteger by = (NSInteger)floor((naturalPt.y / _naturalSize.height) * (CGFloat)height);
    bx = MIN(MAX(bx, 0), (NSInteger)width - 1);
    by = MIN(MAX(by, 0), (NSInteger)height - 1);

    const uint8_t *px = base + (size_t)by * bytesPerRow + (size_t)bx * 4;
    uint8_t *rgb = _cellRGB + cellIndex * 3;
    rgb[0] = px[2];
    rgb[1] = px[1];
    rgb[2] = px[0];
}

- (void)renderPixelBuffer:(CVPixelBufferRef)pixelBuffer {
    if (!pixelBuffer || _cellCount == 0 || CVPixelBufferGetPixelFormatType(pixelBuffer) != kCVPixelFormatType_32BGRA) {
        return;
    }
    if (CVPixelBufferLockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) {
        return;
    }

    size_t width = CVPixelBufferGetWidth(pixelBuffer);
    size_t height = CVPixelBufferGetHeight(pixelBuffer);
    size_t bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer);
    const uint8_t *base = CVPixelBufferGetBaseAddress(pixelBuffer);
    if (width == 0 || height == 0 || !base) {
        CVPixelBufferUnlockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
        return;
    }
    if (width != _mapWidth || height != _mapHeight) {
        [self buildMappingForBufferWidth:width height:height];
    }

    uint32_t *sums = _sums;
    memset(sums, 0, _cellCount * 4 * sizeof(uint32_t));
    for (size_t y = 0; y < height; y++) {
        int32_t offsetY = _mapY[y];
        if (offsetY < 0) {
            continue;
        }
        const uint8_t *px = base + y * bytesPerRow;
        for (size_t x = 0; x < width; x++, px += 4) {
            int32_t offsetX = _mapX[x];
            if (offsetX < 0) {
                continue;
            }
            uint32_t *s = sums + (size_t)(offsetY + offsetX) * 4;
            s[0] += px[2];
            s[1] += px[1];
            s[2] += px[0];
            s[3] += 1;
        }
    }

    BOOL needsFallbackRect = NO;
    CGRect videoRect = CGRectZero;
    for (NSUInteger i = 0; i < _cellCount; i++) {
        uint32_t *s = sums + i * 4;
        if (s[3] == 0) {
            if (!needsFallbackRect) {
                videoRect = [self videoRectInGrid];
                needsFallbackRect = YES;
            }
            [self sampleNearestPixelForEmptyCell:i
                                       videoRect:videoRect
                                            base:base
                                           width:width
                                          height:height
                                     bytesPerRow:bytesPerRow];
            continue;
        }
        uint8_t *c = _cellRGB + i * 3;
        c[0] = (uint8_t)(s[0] / s[3]);
        c[1] = (uint8_t)(s[1] / s[3]);
        c[2] = (uint8_t)(s[2] / s[3]);
    }
    CVPixelBufferUnlockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);

    [_palette chooseVariantsForColors:_cellRGB count:_cellCount columns:_columns variants:_variants];

    const uint16_t *variantIcons = _palette.variantIcons;
    const float *variantOpacities = _palette.variantOpacities;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSUInteger i = 0; i < _cellCount; i++) {
        uint16_t variant = _variants[i];
        uint16_t shown = _shown[i];
        if (variant == shown || variant == YS_NO_VARIANT) {
            continue;
        }
        CALayer *cell = _cellLayers[i];
        uint16_t icon = variantIcons[variant];
        if (shown == YS_NO_VARIANT || variantIcons[shown] != icon) {
            cell.contents = (__bridge id)_iconCGImages[icon];
        }
        if (shown == YS_NO_VARIANT || variantOpacities[shown] != variantOpacities[variant]) {
            cell.opacity = variantOpacities[variant];
        }
        _shown[i] = variant;
    }
    [CATransaction commit];
}

- (void)showExitHintBriefly {
    UILabel *hintLabel = _hintLabel;
    hintLabel.alpha = 0.0;
    [UIView animateWithDuration:0.25 animations:^{
        hintLabel.alpha = 1.0;
    } completion:^(BOOL finished) {
        if (!finished || !hintLabel.superview) {
            return;
        }
        [UIView animateWithDuration:0.5 delay:2.5 options:0 animations:^{
            hintLabel.alpha = 0.0;
        } completion:nil];
    }];
}

@end
