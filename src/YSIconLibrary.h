#import <UIKit/UIKit.h>

@class SBHIconManager;

// Collects icon images for every installed app: Home Screen and App Library
// icons through SpringBoard, plus hidden/system apps through LaunchServices.
// Generic placeholder and blank icons are skipped. Images are cached per app.
@interface YSIconLibrary : NSObject

+ (instancetype)sharedLibrary;

- (NSArray<UIImage *> *)iconImagesWithIconManager:(SBHIconManager *)iconManager homeScreenOwner:(id)homeScreenOwner;
- (void)clearCache;

@end
