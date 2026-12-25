#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
NSDictionary<NSString *, id> *MBRead(void);
// Private in-memory reading. Never print, log or export this dictionary.
NSDictionary<NSString *, id> *MBDisplayRead(void);
uint64_t MBPresence(void);
// Retain the returned token on the main thread. A false callback means the subscription was lost.
NSObject * _Nullable MBObserveReceiver(void (^change)(BOOL valid));
typedef NS_ENUM(NSInteger, MBReconnectResult) {
    MBReconnectResultRestarted, MBReconnectResultInUse, MBReconnectResultUnavailable
};
// A read-only preflight. MBReconnect checks again immediately before resetting.
BOOL MBReceiverIdle(void);
MBReconnectResult MBReconnect(uint64_t expectedSession);
NS_ASSUME_NONNULL_END
