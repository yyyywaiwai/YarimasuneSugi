#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <math.h>
#import <string.h>

#define YS_PREFS_DOMAIN @"com.yyyywaiwai.yarimasunesugi"
#define YS_PREFS_CHANGED_NOTIFICATION CFSTR("com.yyyywaiwai.yarimasunesugi/ReloadPrefs")

#define YS_KEY_ENABLED @"Enabled"
#define YS_KEY_VIDEO @"Video"
#define YS_KEY_COLUMNS @"Columns"
#define YS_KEY_ORIENTATION @"Orientation"
#define YS_KEY_BRIGHTNESS_LEVELS @"BrightnessLevels"
#define YS_KEY_ADJACENCY_TOLERANCE @"AdjacencyTolerance"

#define YS_MIN_COLUMNS 8
#define YS_DEFAULT_COLUMNS 56
// Percent (0-100); 100 lets the closest color win even next to the same icon.
#define YS_DEFAULT_ADJACENCY_TOLERANCE 100.0f
#define YS_PERCENT_STEP 5.0f

// Videos the user adds from Settings (or drops in with a file manager).
#define YS_USER_VIDEO_DIR @"/var/mobile/Library/YarimasuneSugi/Videos"
#define YS_PREFS_BUNDLE_SUBPATH @"Library/PreferenceBundles/YarimasuneSugiPrefs.bundle"

static inline NSBundle *YSPreferencesBundle(void) {
    static NSBundle *bundle;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray<NSString *> *candidates = [NSMutableArray array];
        Dl_info info;
        if (dladdr((const void *)&YSPreferencesBundle, &info) && info.dli_fname) {
            NSString *imagePath = [[NSFileManager.defaultManager stringWithFileSystemRepresentation:info.dli_fname
                                                                                             length:strlen(info.dli_fname)]
                stringByResolvingSymlinksInPath];
            NSString *dir = imagePath.stringByDeletingLastPathComponent;
            if ([dir.pathExtension isEqualToString:@"bundle"]) {
                [candidates addObject:dir];
            }
            NSString *jbRoot = dir.stringByDeletingLastPathComponent
                                   .stringByDeletingLastPathComponent
                                   .stringByDeletingLastPathComponent;
            if (jbRoot.length) {
                [candidates addObject:[jbRoot stringByAppendingPathComponent:YS_PREFS_BUNDLE_SUBPATH]];
            }
        }
        [candidates addObject:[@"/var/jb" stringByAppendingPathComponent:YS_PREFS_BUNDLE_SUBPATH]];
        [candidates addObject:[@"/" stringByAppendingPathComponent:YS_PREFS_BUNDLE_SUBPATH]];
        for (NSString *path in candidates) {
            NSBundle *candidate = [NSBundle bundleWithPath:path];
            if (candidate) {
                bundle = candidate;
                break;
            }
        }
    });
    return bundle;
}

static inline NSBundle *YSLocalizationBundle(void) {
    static NSBundle *localizedBundle;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSBundle *prefsBundle = YSPreferencesBundle();
        if (!prefsBundle) {
            return;
        }
        NSArray<NSString *> *preferred = [NSBundle preferredLocalizationsFromArray:@[@"en", @"ja"]
                                                                    forPreferences:NSLocale.preferredLanguages];
        NSString *lang = [preferred.firstObject hasPrefix:@"ja"] ? @"ja" : @"en";
        NSString *lprojPath = [prefsBundle pathForResource:lang ofType:@"lproj"];
        localizedBundle = (lprojPath ? [NSBundle bundleWithPath:lprojPath] : nil) ?: prefsBundle;
    });
    return localizedBundle;
}

static inline NSString *YSLocalizedTableString(NSString *key, NSString *table) {
    NSBundle *bundle = YSLocalizationBundle();
    return bundle ? [bundle localizedStringForKey:key value:key table:table] : key;
}

static inline NSString *YSLocalizedString(NSString *key) {
    return YSLocalizedTableString(key, @"Localizable");
}

typedef NS_ENUM(NSInteger, YSOrientationMode) {
    YSOrientationModeAuto = 0,
    YSOrientationModePortrait = 1,
    YSOrientationModeLandscape = 2,
};

typedef struct {
    BOOL enabled;
    NSUInteger longCells;
    YSOrientationMode orientation;
    BOOL useBrightnessLevels;
    float adjacencyTolerance;
} YSSettings;

static inline id YSPreferenceValue(NSString *key) {
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)YS_PREFS_DOMAIN));
}

static inline BOOL YSPreferenceBool(NSString *key, BOOL fallback) {
    id value = YSPreferenceValue(key);
    return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : fallback;
}

static inline float YSPreferenceFloat(NSString *key, float fallback) {
    id value = YSPreferenceValue(key);
    return [value respondsToSelector:@selector(floatValue)] ? [value floatValue] : fallback;
}

static inline NSInteger YSPreferenceInteger(NSString *key, NSInteger fallback) {
    id value = YSPreferenceValue(key);
    return [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : fallback;
}

static inline void YSPreferenceSetValue(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, (__bridge CFStringRef)YS_PREFS_DOMAIN);
    CFPreferencesAppSynchronize((__bridge CFStringRef)YS_PREFS_DOMAIN);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), YS_PREFS_CHANGED_NOTIFICATION, NULL, NULL, true);
}

static inline YSSettings YSSettingsLoad(BOOL synchronize) {
    if (synchronize) {
        CFPreferencesAppSynchronize((__bridge CFStringRef)YS_PREFS_DOMAIN);
    }
    NSInteger rawColumns = YSPreferenceInteger(YS_KEY_COLUMNS, YS_DEFAULT_COLUMNS);
    NSInteger rawOrientation = YSPreferenceInteger(YS_KEY_ORIENTATION, YSOrientationModeAuto);
    YSOrientationMode orientation = (rawOrientation >= YSOrientationModeAuto && rawOrientation <= YSOrientationModeLandscape)
                                        ? (YSOrientationMode)rawOrientation
                                        : YSOrientationModeAuto;
    float rawTolerance = YSPreferenceFloat(YS_KEY_ADJACENCY_TOLERANCE, YS_DEFAULT_ADJACENCY_TOLERANCE);
    float clampedPercent = fminf(fmaxf(rawTolerance, 0.0f), 100.0f);
    return (YSSettings){
        .enabled = YSPreferenceBool(YS_KEY_ENABLED, YES),
        .longCells = (NSUInteger)MAX(rawColumns, YS_MIN_COLUMNS),
        .orientation = orientation,
        .useBrightnessLevels = YSPreferenceBool(YS_KEY_BRIGHTNESS_LEVELS, YES),
        .adjacencyTolerance = clampedPercent / 100.0f,
    };
}

static inline NSSet<NSString *> *YSVideoExtensionSet(void) {
    static NSSet<NSString *> *extensions;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        extensions = [NSSet setWithArray:@[@"mp4", @"m4v", @"mov", @"3gp"]];
    });
    return extensions;
}

// Video file names in YS_USER_VIDEO_DIR, sorted as Finder would.
static inline NSArray<NSString *> *YSUserVideoNames(void) {
    NSURL *dirURL = [NSURL fileURLWithPath:YS_USER_VIDEO_DIR isDirectory:YES];
    NSArray<NSURL *> *urls = [NSFileManager.defaultManager contentsOfDirectoryAtURL:dirURL
                                                         includingPropertiesForKeys:@[NSURLIsDirectoryKey]
                                                                            options:NSDirectoryEnumerationSkipsHiddenFiles
                                                                              error:nil];
    if (!urls.count) {
        return @[];
    }
    NSSet<NSString *> *validExts = YSVideoExtensionSet();
    NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:urls.count];
    for (NSURL *url in urls) {
        NSNumber *isDirectory = nil;
        [url getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
        if (isDirectory.boolValue) {
            continue;
        }
        NSString *name = url.lastPathComponent;
        if ([validExts containsObject:name.pathExtension.lowercaseString]) {
            [names addObject:name];
        }
    }
    [names sortUsingSelector:@selector(localizedStandardCompare:)];
    return names;
}

// The selected video, or the first one in the folder when nothing (or a
// deleted file) is selected. nil when the folder has no videos.
static inline NSString *YSResolveSelectedVideoName(NSArray<NSString *> *names, NSString **outMissingSelection) {
    id raw = YSPreferenceValue(YS_KEY_VIDEO);
    NSString *stored = [raw isKindOfClass:NSString.class] ? [(NSString *)raw lastPathComponent] : nil;
    if (stored.length && [names containsObject:stored]) {
        return stored;
    }
    if (outMissingSelection && stored.length) {
        *outMissingSelection = stored;
    }
    return names.firstObject;
}
