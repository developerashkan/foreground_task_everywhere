#import "ForegroundTaskEverywhereEarlyRegistration.h"
#import <Foundation/Foundation.h>

@interface ForegroundTaskEverywhereEarlyRegistration : NSObject
@end

@implementation ForegroundTaskEverywhereEarlyRegistration
+ (void)load {
    foreground_task_everywhere_register_app_refresh();
}
@end