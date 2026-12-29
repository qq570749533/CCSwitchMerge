#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface CTXPCServiceSubscriptionContext : NSObject
@property (nonatomic, readonly) long long slotID;
@property (nonatomic, readonly, nullable) NSUUID *uuid;
@property (nonatomic, assign) BOOL isSimPresent;
@property (nonatomic, retain, nullable) NSNumber *userDataPreferred;
+ (instancetype)contextWithSlot:(int)slot;
- (instancetype)initWithSlot:(int)slot;
@end
@interface CTSupportedMaxDataRates : NSObject
@property (nonatomic, retain, nullable) NSArray<NSNumber *> *rates;
@end
@interface CoreTelephonyClient : NSObject
- (instancetype)initWithQueue:(dispatch_queue_t)queue;
- (nullable CTXPCServiceSubscriptionContext *)getCurrentDataSubscriptionContextSync:(NSError **)error;
- (nullable NSString *)copyLabel:(CTXPCServiceSubscriptionContext *)context error:(NSError **)error;
- (nullable NSString *)getSIMStatus:(CTXPCServiceSubscriptionContext *)context error:(NSError **)error;
- (void)setActiveUserDataSelection:(CTXPCServiceSubscriptionContext *)context error:(NSError **)error;
- (nullable CTSupportedMaxDataRates *)getSupportedDataRates:(CTXPCServiceSubscriptionContext *)context error:(NSError **)error;
- (long long)getMaxDataRate:(CTXPCServiceSubscriptionContext *)context error:(NSError **)error;
- (id)setMaxDataRate:(CTXPCServiceSubscriptionContext *)context rate:(long long)rate;
@end
NS_ASSUME_NONNULL_END
