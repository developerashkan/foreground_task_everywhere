#import "ForegroundTaskEverywherePlugin.h"
#if __has_include(<foreground_task_everywhere/foreground_task_everywhere-Swift.h>)
#import <foreground_task_everywhere/foreground_task_everywhere-Swift.h>
#else
// Support project import fallback if the generated compatibility header
// is not copied when this plugin is created as a library.
// https://forums.swift.org/t/swift-static-libraries-dont-copy-generated-objective-c-header/19816
#import "foreground_task_everywhere-Swift.h"
#endif

@implementation ForegroundTaskEverywherePlugin
+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
    [SwiftFlutterForegroundTaskPlugin registerWithRegistrar:registrar];
}
+ (void)setPluginRegistrantCallback:(FlutterPluginRegistrantCallback)callback {
    [SwiftFlutterForegroundTaskPlugin setPluginRegistrantCallback:callback];
}
@end

@interface ForegroundTaskEverywhereEarlyRegistration : NSObject
@end

@implementation ForegroundTaskEverywhereEarlyRegistration
+ (void)load {
    [SwiftFlutterForegroundTaskPlugin registerAppRefreshForBackgroundLaunch];
}
@end
