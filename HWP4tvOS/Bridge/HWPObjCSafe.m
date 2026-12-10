#import "HWPObjCSafe.h"

id _Nullable HWPSafeValueForKey(id object, NSString *key) {
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}
