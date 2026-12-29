#import <Foundation/Foundation.h>
#import "../ControlCenter/CTHeaders.h"
#include <stdlib.h>
int main(int argc, char *argv[]) {
    @autoreleasepool {
        if (argc < 2) return 1;
        long long rate = atoll(argv[1]);
        if (rate < 1 || rate > 4) return 1;
        CoreTelephonyClient *client = [[CoreTelephonyClient alloc]
            initWithQueue:dispatch_get_main_queue()];
        NSError *err = nil;
        CTXPCServiceSubscriptionContext *ctx =
            [client getCurrentDataSubscriptionContextSync:&err];
        if (!ctx) return 1;
        [client setMaxDataRate:ctx rate:rate];
        // 给 XPC 一点时间完成
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
    }
    return 0;
}
