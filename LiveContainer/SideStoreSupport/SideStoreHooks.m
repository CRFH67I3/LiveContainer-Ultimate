//
//  SideStoreHooks.m
//  LiveContainer
//
//  Created by s s on 2026/8/6.
//
#include "../LiveContainer/utils.h"
#include "../LiveContainer/LCSharedUtils.h"
#include "XPCServer.h"
@import UserNotifications;
@import UIKit;

@interface LCAuthorizedNotificationSettings : UNNotificationSettings
@end

@implementation LCAuthorizedNotificationSettings

- (UNAuthorizationStatus)authorizationStatus {
    return UNAuthorizationStatusAuthorized;
}

@end

@implementation UNUserNotificationCenter(SideStoreHooks)

- (void)lc_addNotificationRequest:(UNNotificationRequest*)request
            withCompletionHandler:(void (^)(NSError* error))completionHandler {
    LiveProcessSideStoreHandler* handler = [PrivClass(LiveProcessSideStoreHandler) shared];
    [handler.server addNotificationRequest:request];
    if (completionHandler) {
        completionHandler(nil);
    }
}

- (void)lc_removePendingNotificationRequestsWithIdentifiers:(NSArray<NSString*>*)identifiers {
    LiveProcessSideStoreHandler* handler = [PrivClass(LiveProcessSideStoreHandler) shared];
    [handler.server removePendingNotificationRequestsWithIdentifiers:identifiers];
}

- (void)lc_getNotificationSettingsWithCompletionHandler:(void (^)(UNNotificationSettings* settings))completionHandler {
    if (!completionHandler) {
        return;
    }

    UNNotificationSettings* settings = class_createInstance(LCAuthorizedNotificationSettings.class, 0);
    completionHandler(settings);
}

@end

@implementation NSBundle(SideStoreHooks)

+ (NSString*)hook_appbundleIdentifier {
    return @"com.kdt.livecontainer";
}

+ (NSString*)hook_storeAppBundleIdentifier {
    return @"com.kdt.livecontainer";
}

- (NSString*)hook_altstoreAppGroup {
    return LCSharedUtils.appGroupID;
}

+ (NSString*)hook_baseAltStoreAppGroupID {
    return @"group.com.SideStore.SideStore";
}

+ (NSBundle*)hook_activeBundle {
    if (!NSUserDefaults.isLiveProcess) return NSUserDefaults.lcMainBundle;
    
    static NSBundle* lcAppBundle = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lcAppBundle = [NSBundle bundleWithURL: NSUserDefaults.lcMainBundle.bundleURL.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent];
    });
    return lcAppBundle;
}

@end

NSURL* SideStoreSource_hook_altStoreSourceURL(id self, SEL cmd) {
    static NSURL* sourceURL = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sourceURL = [NSURL URLWithString:@"https://github.com/LiveContainer/LiveContainer/releases/download/1.0/apps_ss_lc.json"];
    });
    return sourceURL;
}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wundeclared-selector"
void (*SideStoreMyAppsViewController_orig_viewDidload)(UICollectionViewController* self, SEL cmd) = nil;
void SideStoreMyAppsViewController_hook_viewDidload(UICollectionViewController* self, SEL cmd) {
    if(!SideStoreMyAppsViewController_orig_viewDidload) return;
    SideStoreMyAppsViewController_orig_viewDidload(self, cmd);
    
    [LCSharedUtils addReturnToLiveContainerButtonToNavigationItem:self.navigationItem];
}





// Top-right return-to-LiveContainer button for the other 4 dock root pages (News, Sources, Browse, Settings).
// My Apps keeps its existing top-left escape button, so it is intentionally not listed here.
static void SideStoreTabRoot_hook_addRightReturnButton(UIViewController *self) {
    UINavigationController *nav = self.navigationController;
    if (nav && nav.viewControllers.firstObject != self) {
        return;
    }
    [LCSharedUtils addReturnToLiveContainerRightButtonToNavigationItem:self.navigationItem];
}

#define LC_DEFINE_SIDESTORE_TAB_RETURN_HOOK(ClassName) \
static void (*SideStore##ClassName##_orig_viewDidLoad)(UIViewController *self, SEL cmd) = nil; \
static void SideStore##ClassName##_hook_viewDidLoad(UIViewController *self, SEL cmd) { \
    if (!SideStore##ClassName##_orig_viewDidLoad) return; \
    SideStore##ClassName##_orig_viewDidLoad(self, cmd); \
    SideStoreTabRoot_hook_addRightReturnButton(self); \
}

// Only hook viewDidLoad implementations owned by the target class itself; skipping inherited
// IMPs avoids replacing UIKit superclass implementations for unrelated view controllers.
#define LC_INSTALL_SIDESTORE_TAB_RETURN_HOOK(ClassName) do { \
    Class cls = PrivClass(ClassName); \
    Method method = cls ? class_getInstanceMethod(cls, @selector(viewDidLoad)) : NULL; \
    Class superCls = cls ? class_getSuperclass(cls) : Nil; \
    Method superMethod = (superCls && method) ? class_getInstanceMethod(superCls, @selector(viewDidLoad)) : NULL; \
    if (method && (!superMethod || method_getImplementation(method) != method_getImplementation(superMethod))) { \
        SideStore##ClassName##_orig_viewDidLoad = (void (*)(UIViewController *, SEL))method_getImplementation(method); \
        method_setImplementation(method, (IMP)SideStore##ClassName##_hook_viewDidLoad); \
    } \
} while (0)

LC_DEFINE_SIDESTORE_TAB_RETURN_HOOK(NewsViewController)
LC_DEFINE_SIDESTORE_TAB_RETURN_HOOK(SourcesViewController)
LC_DEFINE_SIDESTORE_TAB_RETURN_HOOK(BrowseViewController)
LC_DEFINE_SIDESTORE_TAB_RETURN_HOOK(SettingsViewController)

void installSideStoreHooks(void) {

    swizzleClassMethod(NSBundle.class, @selector(appbundleIdentifier), @selector(hook_appbundleIdentifier));
    swizzleClassMethod(NSBundle.class, @selector(storeAppBundleIdentifier), @selector(hook_storeAppBundleIdentifier));
    swizzle(NSBundle.class, @selector(altstoreAppGroup), @selector(hook_altstoreAppGroup));
    swizzleClassMethod(NSBundle.class, @selector(activeBundle), @selector(hook_activeBundle));
    swizzleClassMethod(NSBundle.class, @selector(baseAltStoreAppGroupID), @selector(hook_baseAltStoreAppGroupID));
    
    // replace altStoreSourceURL
    Method altStoreSourceURLMethod = class_getClassMethod(PrivClass(Source), @selector(altStoreSourceURL));
    method_setImplementation(altStoreSourceURLMethod, (IMP)SideStoreSource_hook_altStoreSourceURL);
    
    if (!NSUserDefaults.isLiveProcess) {
        // add escape button (top-left) on My Apps
        Method viewDidLoadMethod = class_getInstanceMethod(PrivClass(MyAppsViewController), @selector(viewDidLoad));
        SideStoreMyAppsViewController_orig_viewDidload = (void (*)(UICollectionViewController *, SEL))method_getImplementation(viewDidLoadMethod);
        method_setImplementation(viewDidLoadMethod, (IMP)SideStoreMyAppsViewController_hook_viewDidload);

        // add escape button (top-right) on News / Sources / Browse / Settings
        LC_INSTALL_SIDESTORE_TAB_RETURN_HOOK(NewsViewController);
        LC_INSTALL_SIDESTORE_TAB_RETURN_HOOK(SourcesViewController);
        LC_INSTALL_SIDESTORE_TAB_RETURN_HOOK(BrowseViewController);
        LC_INSTALL_SIDESTORE_TAB_RETURN_HOOK(SettingsViewController);
    }
    

}
#pragma clang diagnostic pop

void installSideStoreNotificationHooks(void) {
    swizzle(UNUserNotificationCenter.class,
            @selector(addNotificationRequest:withCompletionHandler:),
            @selector(lc_addNotificationRequest:withCompletionHandler:));
    swizzle(UNUserNotificationCenter.class,
            @selector(removePendingNotificationRequestsWithIdentifiers:),
            @selector(lc_removePendingNotificationRequestsWithIdentifiers:));
    swizzle(UNUserNotificationCenter.class,
            @selector(getNotificationSettingsWithCompletionHandler:),
            @selector(lc_getNotificationSettingsWithCompletionHandler:));
}
