#import "YSIconLibrary.h"
#import "YSLog.h"
#import "YSPrivate.h"

#define YS_FP_SIDE 12
#define YS_FP_BYTES (YS_FP_SIDE * YS_FP_SIDE * 4)

static const CGFloat kYSIconSidePixels = 64.0;
// Home Screen-sized icon (60pt) for +[UIImage _applicationIconImageForBundleIdentifier:format:scale:].
static const int kYSAppIconFormat = 2;

// Small premultiplied RGBA thumbnail used to spot placeholder, blank and duplicate icons.
static NSData *YSFingerprint(UIImage *image) {
    CGImageRef cgImage = image.CGImage;
    if (!cgImage) {
        return nil;
    }
    NSMutableData *data = [NSMutableData dataWithLength:YS_FP_BYTES];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(data.mutableBytes, YS_FP_SIDE, YS_FP_SIDE, 8, YS_FP_SIDE * 4, space,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) {
        return nil;
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGContextDrawImage(ctx, CGRectMake(0, 0, YS_FP_SIDE, YS_FP_SIDE), cgImage);
    CGContextRelease(ctx);
    return data;
}

// Mostly transparent, or a single flat color with no artwork. The outer ring
// is skipped so antialiased corners and edge shading do not count as artwork.
static BOOL YSFingerprintIsBlank(NSData *fp) {
    const uint8_t *bytes = fp.bytes;
    int covered = 0, opaque = 0;
    int minLuma = 255 * 3, maxLuma = 0;
    for (int y = 0; y < YS_FP_SIDE; y++) {
        for (int x = 0; x < YS_FP_SIDE; x++) {
            const uint8_t *px = bytes + (y * YS_FP_SIDE + x) * 4;
            if (px[3] >= 128) {
                covered++;
            }
            if (px[3] < 250 || x == 0 || y == 0 || x == YS_FP_SIDE - 1 || y == YS_FP_SIDE - 1) {
                continue;
            }
            opaque++;
            int luma = px[0] + px[1] + px[2];
            minLuma = MIN(minLuma, luma);
            maxLuma = MAX(maxLuma, luma);
        }
    }
    return covered < (YS_FP_SIDE * YS_FP_SIDE) * 2 / 5 || opaque == 0 || (maxLuma - minLuma) < 24;
}

static BOOL YSFingerprintsMatch(NSData *a, NSData *b) {
    if (!a || !b) {
        return NO;
    }
    const uint8_t *pa = a.bytes, *pb = b.bytes;
    unsigned long diff = 0;
    for (int i = 0; i < YS_FP_BYTES; i++) {
        diff += (unsigned long)abs((int)pa[i] - (int)pb[i]);
    }
    return diff < (unsigned long)YS_FP_BYTES * 6;
}

typedef struct {
    BOOL cacheHasRealImageOptions;
    BOOL cacheHasRealImageAppearance;
    BOOL cacheHasRealImageTrait;
    BOOL cacheHasImageForIcon;
} YSCacheSelectors;

@interface YSIconEntry : NSObject
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, strong) NSData *fingerprint;
@end

@implementation YSIconEntry
@end

@implementation YSIconLibrary {
    // Bundle ID -> YSIconEntry, or NSNull for apps whose icon was rejected.
    NSMutableDictionary<NSString *, id> *_cache;
    NSArray<NSData *> *_placeholderFingerprints;
    NSString *_cachedAppearanceKey;
    NSSet<NSString *> *_lastBundleIDs;
    NSArray<UIImage *> *_lastImages;
    BOOL _hasLaunchServicesIconSelector;
}

+ (instancetype)sharedLibrary {
    static YSIconLibrary *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _cache = [NSMutableDictionary dictionary];
        _hasLaunchServicesIconSelector =
            [UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(clearCache)
                                                   name:UIApplicationDidReceiveMemoryWarningNotification
                                                 object:nil];
    }
    return self;
}

- (void)clearCache {
    [_cache removeAllObjects];
    _lastBundleIDs = nil;
    _lastImages = nil;
    _cachedAppearanceKey = nil;
}

#pragma mark - Images

- (UIImage *)downscaledSquareImage:(UIImage *)source {
    if (!source) {
        return nil;
    }
    CGFloat scale = UIScreen.mainScreen.scale;
    CGFloat sidePt = kYSIconSidePixels / scale;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.scale = scale;
    fmt.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(sidePt, sidePt) format:fmt];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [source drawInRect:CGRectMake(0, 0, sidePt, sidePt)];
    }];
}

- (UIImage *)launchServicesIconForBundleID:(NSString *)bundleID {
    if (!_hasLaunchServicesIconSelector) {
        return nil;
    }
    return [UIImage _applicationIconImageForBundleIdentifier:bundleID format:kYSAppIconFormat scale:UIScreen.mainScreen.scale];
}

- (UIImage *)springBoardImageForIcon:(SBIcon *)icon
                          imageCache:(SBHIconImageCache *)imageCache
                       cacheSelectors:(YSCacheSelectors)selectors
                          appearance:(id)imageAppearance
                                info:(struct SBIconImageInfo)imageInfo {
    UIImage *rawImg = nil;
    if (imageCache) {
        if (selectors.cacheHasRealImageOptions) {
            rawImg = [imageCache realImageForIcon:icon options:0];
        }
        if (!rawImg && imageAppearance && selectors.cacheHasRealImageAppearance) {
            rawImg = [imageCache realImageForIcon:icon imageAppearance:imageAppearance options:0];
        }
        if (!rawImg && selectors.cacheHasRealImageTrait) {
            rawImg = [imageCache realImageForIcon:icon
                    compatibleWithTraitCollection:UITraitCollection.currentTraitCollection
                                          options:0];
        }
        if (!rawImg && selectors.cacheHasImageForIcon) {
            rawImg = [imageCache imageForIcon:icon];
        }
    }
    if (!rawImg && [icon respondsToSelector:@selector(generateIconImageWithInfo:)]) {
        rawImg = [icon generateIconImageWithInfo:imageInfo];
    }
    if (!rawImg && [icon respondsToSelector:@selector(iconImageWithInfo:)]) {
        rawImg = [icon iconImageWithInfo:imageInfo];
    }
    return rawImg;
}

// LaunchServices hands out the same generic icon for any app without artwork.
- (NSArray<NSData *> *)placeholderFingerprints {
    if (!_placeholderFingerprints) {
        NSMutableArray<NSData *> *fps = [NSMutableArray array];
        NSString *missingID = [NSString stringWithFormat:@"com.yyyywaiwai.yarimasunesugi.missing.%@", NSUUID.UUID.UUIDString];
        NSData *fp = YSFingerprint([self downscaledSquareImage:[self launchServicesIconForBundleID:missingID]]);
        if (fp) {
            [fps addObject:fp];
        }
        _placeholderFingerprints = [fps copy];
    }
    return _placeholderFingerprints;
}

- (BOOL)isUsableFingerprint:(NSData *)fp {
    if (!fp || YSFingerprintIsBlank(fp)) {
        return NO;
    }
    for (NSData *placeholder in [self placeholderFingerprints]) {
        if (YSFingerprintsMatch(fp, placeholder)) {
            return NO;
        }
    }
    return YES;
}

#pragma mark - Collection

- (NSDictionary<NSString *, SBIcon *> *)springBoardIconsWithIconManager:(SBHIconManager *)iconManager {
    NSMutableDictionary<NSString *, SBIcon *> *icons = [NSMutableDictionary dictionary];
    void (^collect)(id<NSFastEnumeration>) = ^(id<NSFastEnumeration> source) {
        for (SBIcon *icon in source) {
            if (![icon respondsToSelector:@selector(isApplicationIcon)] || ![icon isApplicationIcon]) {
                continue;
            }
            NSString *key = [icon respondsToSelector:@selector(applicationBundleID)] ? [icon applicationBundleID] : nil;
            if (!key.length && [icon respondsToSelector:@selector(nodeIdentifier)]) {
                key = [icon nodeIdentifier];
            }
            if (key.length && !icons[key]) {
                icons[key] = icon;
            }
        }
    };
    SBRootFolder *rootFolder = iconManager.rootFolder;
    if ([rootFolder respondsToSelector:@selector(allIcons)]) {
        collect([rootFolder allIcons]);
    }
    SBHIconModel *iconModel = iconManager.iconModel;
    if ([iconModel respondsToSelector:@selector(leafIcons)]) {
        collect([iconModel leafIcons]);
    }
    return icons;
}

- (NSSet<NSString *> *)installedApplicationIDs {
    NSMutableSet<NSString *> *ids = [NSMutableSet set];
    Class appControllerClass = NSClassFromString(@"SBApplicationController");
    if ([appControllerClass respondsToSelector:@selector(sharedInstance)]) {
        SBApplicationController *appController = [appControllerClass sharedInstance];
        if ([appController respondsToSelector:@selector(allApplications)]) {
            for (SBApplication *app in [appController allApplications]) {
                if (app.bundleIdentifier.length) {
                    [ids addObject:app.bundleIdentifier];
                }
            }
        }
    }
    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    if ([workspaceClass respondsToSelector:@selector(defaultWorkspace)]) {
        LSApplicationWorkspace *workspace = [workspaceClass defaultWorkspace];
        if ([workspace respondsToSelector:@selector(allInstalledApplications)]) {
            for (LSApplicationProxy *proxy in [workspace allInstalledApplications]) {
                if (proxy.applicationIdentifier.length) {
                    [ids addObject:proxy.applicationIdentifier];
                }
            }
        }
    }
    return ids;
}

- (NSArray<UIImage *> *)iconImagesWithIconManager:(SBHIconManager *)iconManager homeScreenOwner:(id)homeScreenOwner {
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();

    id imageAppearance = nil;
    if ([homeScreenOwner respondsToSelector:@selector(currentIconImageAppearance)]) {
        imageAppearance = [homeScreenOwner currentIconImageAppearance];
    }
    if (!imageAppearance) {
        Class appearanceClass = NSClassFromString(@"SBHIconImageAppearance");
        if ([appearanceClass respondsToSelector:@selector(defaultAppearance)]) {
            imageAppearance = [appearanceClass defaultAppearance];
        }
    }
    NSString *appearanceKey = [NSString stringWithFormat:@"%ld:%@",
                               (long)UITraitCollection.currentTraitCollection.userInterfaceStyle,
                               imageAppearance ?: @"default"];
    if (_cachedAppearanceKey && ![_cachedAppearanceKey isEqualToString:appearanceKey]) {
        [self clearCache];
    }
    _cachedAppearanceKey = appearanceKey;

    NSDictionary<NSString *, SBIcon *> *sbIcons = [self springBoardIconsWithIconManager:iconManager];
    NSMutableSet<NSString *> *bundleIDs = [NSMutableSet setWithArray:sbIcons.allKeys];
    [bundleIDs unionSet:[self installedApplicationIDs]];

    if (_lastImages.count && [_lastBundleIDs isEqualToSet:bundleIDs]) {
        return _lastImages;
    }

    if (_cache.count) {
        NSMutableSet<NSString *> *staleKeys = [NSMutableSet setWithArray:_cache.allKeys];
        [staleKeys minusSet:bundleIDs];
        if (staleKeys.count) {
            [_cache removeObjectsForKeys:staleKeys.allObjects];
        }
    }

    SBHIconImageCache *imageCache = iconManager.iconImageCache;
    struct SBIconImageInfo imageInfo = {CGSizeMake(60, 60), UIScreen.mainScreen.scale, 13.5};
    if ([imageCache respondsToSelector:@selector(iconImageInfo)]) {
        imageInfo = imageCache.iconImageInfo;
    }
    YSCacheSelectors cacheSelectors = {
        .cacheHasRealImageOptions = [imageCache respondsToSelector:@selector(realImageForIcon:options:)],
        .cacheHasRealImageAppearance = [imageCache respondsToSelector:@selector(realImageForIcon:imageAppearance:options:)],
        .cacheHasRealImageTrait = [imageCache respondsToSelector:@selector(realImageForIcon:compatibleWithTraitCollection:options:)],
        .cacheHasImageForIcon = [imageCache respondsToSelector:@selector(imageForIcon:)],
    };

    NSUInteger generated = 0, rejected = 0, duplicates = 0;
    NSMutableArray<UIImage *> *images = [NSMutableArray array];
    NSMutableArray<NSData *> *seen = [NSMutableArray array];
    for (NSString *bundleID in [bundleIDs.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        id cached = _cache[bundleID];
        if (!cached) {
            generated++;
            @autoreleasepool {
                SBIcon *icon = sbIcons[bundleID];
                UIImage *raw = icon ? [self springBoardImageForIcon:icon
                                                         imageCache:imageCache
                                                     cacheSelectors:cacheSelectors
                                                         appearance:imageAppearance
                                                               info:imageInfo]
                                    : nil;
                UIImage *image = [self downscaledSquareImage:raw];
                NSData *fp = YSFingerprint(image);
                if (![self isUsableFingerprint:fp]) {
                    image = [self downscaledSquareImage:[self launchServicesIconForBundleID:bundleID]];
                    fp = YSFingerprint(image);
                }
                if ([self isUsableFingerprint:fp]) {
                    YSIconEntry *entry = [[YSIconEntry alloc] init];
                    entry.image = image;
                    entry.fingerprint = fp;
                    cached = entry;
                } else {
                    cached = NSNull.null;
                }
            }
            _cache[bundleID] = cached;
        }
        if (cached == NSNull.null) {
            rejected++;
            continue;
        }
        YSIconEntry *entry = cached;
        // Several system apps share one icon; keep a single copy.
        BOOL duplicate = NO;
        for (NSData *other in seen) {
            if (YSFingerprintsMatch(entry.fingerprint, other)) {
                duplicate = YES;
                break;
            }
        }
        if (duplicate) {
            duplicates++;
            continue;
        }
        [seen addObject:entry.fingerprint];
        [images addObject:entry.image];
    }

    _lastBundleIDs = [bundleIDs copy];
    _lastImages = [images copy];

    os_log(YSLogIconLibrary(),
           "Collected %lu icons from %lu apps (home %lu, generated %lu, rejected %lu, duplicates %lu) in %.0fms",
           (unsigned long)_lastImages.count, (unsigned long)bundleIDs.count, (unsigned long)sbIcons.count,
           (unsigned long)generated, (unsigned long)rejected, (unsigned long)duplicates,
           (CFAbsoluteTimeGetCurrent() - start) * 1000.0);
    return _lastImages;
}

@end
