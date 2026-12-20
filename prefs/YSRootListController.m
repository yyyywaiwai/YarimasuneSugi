#import <PhotosUI/PhotosUI.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "YSShared.h"

static NSString *const kYSVideoPickerSpecifierID = @"VideoPicker";
static NSString *const kYSDeleteVideoSpecifierID = @"DeleteVideo";

@interface YSRootListController : PSListController <UIDocumentPickerDelegate, PHPickerViewControllerDelegate>
@end

@implementation YSRootListController {
    id _foregroundObserver;
    NSArray<NSString *> *_knownVideoNames;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    __weak typeof(self) weakSelf = self;
    _foregroundObserver = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillEnterForegroundNotification
                                                                          object:nil
                                                                           queue:NSOperationQueue.mainQueue
                                                                      usingBlock:^(NSNotification *note) {
        [weakSelf reloadIfVideoListChanged];
    }];
}

- (void)dealloc {
    if (_foregroundObserver) {
        [NSNotificationCenter.defaultCenter removeObserver:_foregroundObserver];
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadIfVideoListChanged];
}

- (void)reloadIfVideoListChanged {
    if (_knownVideoNames && ![_knownVideoNames isEqualToArray:YSUserVideoNames()]) {
        [self reloadSpecifiers];
    }
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSArray<NSString *> *names = YSUserVideoNames();
        _knownVideoNames = names;
        BOOL hasVideos = names.count > 0;
        NSMutableArray *loaded = [self loadSpecifiersFromPlistName:@"Root" target:self];
        for (PSSpecifier *spec in loaded) {
            if (spec.name.length) {
                spec.name = YSLocalizedTableString(spec.name, @"Root");
            }
            NSString *footer = [spec propertyForKey:PSFooterTextGroupKey];
            if (footer.length) {
                [spec setProperty:YSLocalizedTableString(footer, @"Root") forKey:PSFooterTextGroupKey];
            }
            if (spec.titleDictionary.count) {
                NSMutableDictionary *titles = [NSMutableDictionary dictionaryWithCapacity:spec.titleDictionary.count];
                for (id valueKey in spec.titleDictionary) {
                    id title = spec.titleDictionary[valueKey];
                    titles[valueKey] = [title isKindOfClass:NSString.class] ? YSLocalizedTableString(title, @"Root") : title;
                }
                spec.titleDictionary = titles;
            }
            if (spec.shortTitleDictionary.count) {
                NSMutableDictionary *shortTitles = [NSMutableDictionary dictionaryWithCapacity:spec.shortTitleDictionary.count];
                for (id valueKey in spec.shortTitleDictionary) {
                    id title = spec.shortTitleDictionary[valueKey];
                    shortTitles[valueKey] = [title isKindOfClass:NSString.class] ? YSLocalizedTableString(title, @"Root") : title;
                }
                spec.shortTitleDictionary = shortTitles;
            }
            NSString *identifier = [spec propertyForKey:@"id"];
            if ([identifier isEqualToString:kYSVideoPickerSpecifierID] ||
                [identifier isEqualToString:kYSDeleteVideoSpecifierID]) {
                [spec setProperty:@(hasVideos) forKey:@"enabled"];
            }
        }
        _specifiers = loaded;
    }
    return _specifiers;
}

#pragma mark - Video list

// An empty value means "first video in the folder", matching the tweak.
- (NSArray *)videoValues {
    NSArray<NSString *> *names = YSUserVideoNames();
    return names.count ? names : @[@""];
}

- (NSArray *)videoTitles {
    NSArray<NSString *> *names = YSUserVideoNames();
    return names.count ? names : @[YSLocalizedString(@"No Videos")];
}

- (NSString *)selectedVideoName {
    return YSResolveSelectedVideoName(YSUserVideoNames(), NULL);
}

// Keep the list cell in sync when the stored name is empty or was deleted.
- (id)readPreferenceValue:(PSSpecifier *)specifier {
    if ([[specifier propertyForKey:@"key"] isEqualToString:YS_KEY_VIDEO]) {
        return [self selectedVideoName] ?: @"";
    }
    return [super readPreferenceValue:specifier];
}

- (void)selectVideoNamed:(NSString *)name {
    YSPreferenceSetValue(YS_KEY_VIDEO, name ?: @"");
    [self reloadSpecifiers];
}

#pragma mark - Import

- (void)addVideoFromFiles {
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeMovie] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) {
        return;
    }
    NSError *error = nil;
    NSString *name = [self importVideoAtURL:url preferredName:url.lastPathComponent move:YES error:&error];
    [self finishImportWithName:name error:error];
}

- (void)addVideoFromPhotos {
    PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
    config.filter = [PHPickerFilter videosFilter];
    config.selectionLimit = 1;
    config.preferredAssetRepresentationMode = PHPickerConfigurationAssetRepresentationModeCurrent;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

+ (NSString *)preferredFilenameWithSuggestedName:(NSString *)suggested fallbackURL:(NSURL *)url {
    if (!suggested.length) {
        return url.lastPathComponent;
    }
    if ([YSVideoExtensionSet() containsObject:suggested.pathExtension.lowercaseString]) {
        return suggested;
    }
    NSString *ext = url.pathExtension;
    return ext.length ? [suggested stringByAppendingPathExtension:ext] : suggested;
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (!provider) {
        [picker dismissViewControllerAnimated:YES completion:nil];
        return;
    }
    if (![provider hasItemConformingToTypeIdentifier:UTTypeMovie.identifier]) {
        [picker dismissViewControllerAnimated:YES completion:^{
            [self showAlertWithTitle:YSLocalizedString(@"Could Not Add Video")
                             message:YSLocalizedString(@"The selected item is in an unsupported format.")];
        }];
        return;
    }

    UIAlertController *progress = [UIAlertController alertControllerWithTitle:YSLocalizedString(@"Loading…")
                                                                      message:nil
                                                               preferredStyle:UIAlertControllerStyleAlert];
    NSString *suggested = [provider.suggestedName copy];
    __weak typeof(self) weakSelf = self;
    // Start loading only once the progress alert is on screen, so it can always be dismissed.
    [picker dismissViewControllerAnimated:YES completion:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        [strongSelf presentViewController:progress animated:YES completion:^{
            [provider loadFileRepresentationForTypeIdentifier:UTTypeMovie.identifier
                                            completionHandler:^(NSURL *url, NSError *loadError) {
                // The temporary file is removed once this handler returns, so copy it here.
                NSError *error = loadError;
                NSString *name = nil;
                if (url) {
                    NSString *preferred = [YSRootListController preferredFilenameWithSuggestedName:suggested fallbackURL:url];
                    name = [YSRootListController importVideoAtURL:url preferredName:preferred move:NO error:&error];
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    [progress dismissViewControllerAnimated:YES completion:^{
                        [weakSelf finishImportWithName:name error:error];
                    }];
                });
            }];
        }];
    }];
}

+ (NSString *)importVideoAtURL:(NSURL *)url preferredName:(NSString *)preferredName move:(BOOL)move error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm createDirectoryAtPath:YS_USER_VIDEO_DIR withIntermediateDirectories:YES attributes:nil error:error]) {
        return nil;
    }

    NSSet<NSString *> *validExts = YSVideoExtensionSet();
    NSString *ext = preferredName.pathExtension.lowercaseString;
    if (![validExts containsObject:ext]) {
        NSString *urlExt = url.pathExtension.lowercaseString;
        ext = [validExts containsObject:urlExt] ? urlExt : @"mov";
    }
    NSString *base = [preferredName.lastPathComponent stringByDeletingPathExtension];
    base = [base stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    if (!base.length) {
        base = @"video";
    }

    NSString *name = [base stringByAppendingPathExtension:ext];
    for (NSUInteger n = 2; [fm fileExistsAtPath:[YS_USER_VIDEO_DIR stringByAppendingPathComponent:name]]; n++) {
        name = [[NSString stringWithFormat:@"%@ %lu", base, (unsigned long)n] stringByAppendingPathExtension:ext];
    }

    NSURL *dest = [NSURL fileURLWithPath:[YS_USER_VIDEO_DIR stringByAppendingPathComponent:name]];
    BOOL ok = move ? [fm moveItemAtURL:url toURL:dest error:error] : [fm copyItemAtURL:url toURL:dest error:error];
    if (!ok && move) {
        ok = [fm copyItemAtURL:url toURL:dest error:error];
    }
    return ok ? name : nil;
}

- (NSString *)importVideoAtURL:(NSURL *)url preferredName:(NSString *)preferredName move:(BOOL)move error:(NSError **)error {
    return [self.class importVideoAtURL:url preferredName:preferredName move:move error:error];
}

- (void)finishImportWithName:(NSString *)name error:(NSError *)error {
    if (!name) {
        [self showAlertWithTitle:YSLocalizedString(@"Could Not Add Video") message:error.localizedDescription];
        return;
    }
    [self selectVideoNamed:name];
    [self showAlertWithTitle:YSLocalizedString(@"Video Added")
                     message:[NSString stringWithFormat:YSLocalizedString(@"“%@” has been set as the video to play."), name]];
}

#pragma mark - Delete

- (void)deleteSelectedVideo {
    NSString *name = [self selectedVideoName];
    if (!name.length) {
        [self showAlertWithTitle:YSLocalizedString(@"Cannot Delete Video")
                         message:YSLocalizedString(@"There is no video to delete.")];
        return;
    }
    __weak typeof(self) weakSelf = self;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:YSLocalizedString(@"Delete Video?")
                                                                   message:name
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:YSLocalizedString(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:YSLocalizedString(@"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        NSString *path = [YS_USER_VIDEO_DIR stringByAppendingPathComponent:name.lastPathComponent];
        NSError *error = nil;
        if ([NSFileManager.defaultManager fileExistsAtPath:path] && ![NSFileManager.defaultManager removeItemAtPath:path error:&error]) {
            [strongSelf showAlertWithTitle:YSLocalizedString(@"Could Not Delete Video") message:error.localizedDescription];
            return;
        }
        [strongSelf selectVideoNamed:@""];
    }]];
    [self presentWhenIdle:alert];
}

- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:YSLocalizedString(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentWhenIdle:alert];
}

// Pickers call their delegates while they are still being dismissed; presenting
// then fails silently, so wait for the transition and present from the top.
- (void)presentWhenIdle:(UIViewController *)viewController {
    UIViewController *top = self;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) {
        top = top.presentedViewController;
    }
    id<UIViewControllerTransitionCoordinator> coordinator =
        top.transitionCoordinator ?: top.presentedViewController.transitionCoordinator;
    if (coordinator) {
        __weak typeof(self) weakSelf = self;
        [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf presentWhenIdle:viewController];
            });
        }];
        return;
    }
    [top presentViewController:viewController animated:YES completion:nil];
}

@end
