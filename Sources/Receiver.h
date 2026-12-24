#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
NSDictionary<NSString *, id> *MBRead(void);
// Private in-memory reading. Never print, log or export this dictionary.
NSDictionary<NSString *, id> *MBDisplayRead(void);
uint64_t MBPresence(void);
NS_ASSUME_NONNULL_END
