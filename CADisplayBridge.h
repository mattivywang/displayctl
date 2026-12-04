#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

NSArray *BDCADisplays(void);
id _Nullable BDCADisplayWithID(uint32_t displayID);
uint32_t BDCADisplayID(id display);
NSString *BDCADisplayName(id display);
NSArray *BDCADisplayModes(id display);
id _Nullable BDCADisplayCurrentMode(id display);
uint64_t BDCADisplayModeID(id mode);
NSString *BDCADisplayModeDescription(id mode);
NSDictionary<NSString *, id> *BDCADisplayModeInfo(id mode);
BOOL BDCADisplaySetMode(id display, id mode);

NS_ASSUME_NONNULL_END
