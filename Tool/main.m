#import <Foundation/Foundation.h>
#import "../ControlCenter/CTHeaders.h"
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>

// CC_SHA256 在 libSystem 中（与参考插件 safesimctl 相同链接方式）
extern unsigned char *CC_SHA256(const void *data, unsigned int len, unsigned char *md);

// 通用无参 getter：校验方法存在、参数个数与返回类型后调用，避免私有接口差异崩溃
static id CCSMCallGetter(id obj, NSString *selName) {
    if (!obj || !selName.length) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![obj respondsToSelector:sel]) return nil;
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m || method_getNumberOfArguments(m) != 2) return nil;
    char type[64] = {0};
    method_getReturnType(m, type, sizeof(type));
    @try {
        if (type[0] == '@') {
            id (*imp)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
            return imp(obj, sel);
        }
        if (type[0] == 'B' || type[0] == 'c') {
            BOOL (*imp)(id, SEL) = (BOOL (*)(id, SEL))objc_msgSend;
            return @(imp(obj, sel));
        }
    } @catch (__unused NSException *e) {}
    return nil;
}

static NSString *CCSMStringValue(id obj, NSString *selName) {
    id v = CCSMCallGetter(obj, selName);
    if ([v isKindOfClass:NSString.class] && [v length]) return v;
    if ([v isKindOfClass:NSUUID.class]) return [v UUIDString];
    return nil;
}

static id CCSMPlanManager(void) {
    static void *handle;
    if (!handle) {
        handle = dlopen("/System/Library/PrivateFrameworks/CellularPlanManager.framework/CellularPlanManager", RTLD_NOW);
        if (!handle) return nil;
    }
    Class cls = NSClassFromString(@"CTCellularPlanManager");
    if (!cls) return nil;
    return CCSMCallGetter(cls, @"sharedManager");
}

static NSArray *CCSMPlanItems(id manager) {
    if (!manager) return nil;
    SEL sel = NSSelectorFromString(@"planItemsShouldUpdate:");
    if (![manager respondsToSelector:sel]) return nil;
    @try {
        id (*imp)(id, SEL, BOOL) = (id (*)(id, SEL, BOOL))objc_msgSend;
        id items = imp(manager, sel, YES);
        if ([items isKindOfClass:NSArray.class]) return items;
    } @catch (__unused NSException *e) {}
    return nil;
}

static NSString *CCSMPlanName(id item, NSUInteger index) {
    NSString *name = CCSMStringValue(item, @"label");
    if (!name.length) name = CCSMStringValue(item, @"displayName");
    if (!name.length) name = [NSString stringWithFormat:@"SIM %lu", (unsigned long)(index + 1)];
    return name;
}

static NSString *CCSMPlanToken(id item, NSUInteger index, NSUInteger count) {
    NSString *ident = CCSMStringValue(item, @"uuid");
    if (!ident.length) ident = CCSMStringValue(item, @"iccid");
    if (!ident.length) ident = CCSMStringValue(item, @"cellularPlanIdentifier");
    NSString *seed = ident.length
        ? [NSString stringWithFormat:@"id:%@;position:%lu;count:%lu", ident,
           (unsigned long)index, (unsigned long)count]
        : [NSString stringWithFormat:@"fallback:%@;position:%lu;count:%lu",
           CCSMPlanName(item, index), (unsigned long)index, (unsigned long)count];
    NSData *data = [seed dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[32];
    CC_SHA256(data.bytes, (unsigned int)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (int i = 0; i < 32; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static BOOL CCSMPlanEnabled(id item) {
    id v = CCSMCallGetter(item, @"isEnabled");
    if ([v isKindOfClass:NSNumber.class]) return [v boolValue];
    v = CCSMCallGetter(item, @"isSelected");
    if ([v isKindOfClass:NSNumber.class]) return [v boolValue];
    return YES;
}

static void CCSMPrintJSON(id obj) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:obj options:0 error:nil];
    if (!data) data = [@"{\"ok\":false}" dataUsingEncoding:NSUTF8StringEncoding];
    fwrite(data.bytes, 1, data.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static int CCSMListPlans(void) {
    id manager = CCSMPlanManager();
    NSArray *items = CCSMPlanItems(manager);
    if (!items.count || items.count > 8) {
        CCSMPrintJSON(@{@"ok": @NO, @"plans": @[]});
        return 1;
    }
    NSMutableArray *plans = [NSMutableArray arrayWithCapacity:items.count];
    [items enumerateObjectsUsingBlock:^(id item, NSUInteger idx, BOOL *stop) {
        [plans addObject:@{
            @"index": @(idx),
            @"name": CCSMPlanName(item, idx),
            @"token": CCSMPlanToken(item, idx, items.count),
            @"enabled": @(CCSMPlanEnabled(item)),
        }];
    }];
    CCSMPrintJSON(@{@"ok": @YES, @"plans": plans});
    return 0;
}

static int CCSMSetPlan(long index, BOOL enable, NSString *token) {
    id manager = CCSMPlanManager();
    NSArray *items = CCSMPlanItems(manager);
    if (!items.count || items.count > 8 || index < 0 || (NSUInteger)index >= items.count) {
        CCSMPrintJSON(@{@"ok": @NO});
        return 1;
    }
    id item = items[(NSUInteger)index];
    // 重新读取后校验 token，卡信息变化则取消，避免切错卡
    if (![CCSMPlanToken(item, (NSUInteger)index, items.count) isEqualToString:token]) {
        CCSMPrintJSON(@{@"ok": @NO});
        return 1;
    }
    SEL sel = NSSelectorFromString(@"didSelectPlanItem:isEnable:");
    if (![manager respondsToSelector:sel]) {
        CCSMPrintJSON(@{@"ok": @NO});
        return 1;
    }
    @try {
        void (*imp)(id, SEL, id, BOOL) = (void (*)(id, SEL, id, BOOL))objc_msgSend;
        imp(manager, sel, item, enable);
    } @catch (__unused NSException *e) {
        CCSMPrintJSON(@{@"ok": @NO});
        return 1;
    }
    // 给 XPC 一点时间完成
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
    CCSMPrintJSON(@{@"ok": @YES, @"pending": @YES});
    return 0;
}

// 带 (对象, BOOL) 两参的私有 setter：先验签名（参数个数/类型）再调用，
// 接口不存在或签名不符直接跳过，避免私有接口差异崩溃
static BOOL CCSMCallBoolSetter(id client, NSString *selName, id arg, BOOL value) {
    if (!client || !arg || !selName.length) return NO;
    SEL sel = NSSelectorFromString(selName);
    if (![client respondsToSelector:sel]) return NO;
    Method m = class_getInstanceMethod(object_getClass(client), sel);
    if (!m || method_getNumberOfArguments(m) != 4) return NO;
    char type[64] = {0};
    method_getArgumentType(m, 2, type, sizeof(type));
    if (type[0] != '@') return NO;
    memset(type, 0, sizeof(type));
    method_getArgumentType(m, 3, type, sizeof(type));
    if (type[0] != 'B' && type[0] != 'c') return NO;
    memset(type, 0, sizeof(type));
    method_getReturnType(m, type, sizeof(type));
    @try {
        if (type[0] == 'v') {
            void (*imp)(id, SEL, id, BOOL) = (void (*)(id, SEL, id, BOOL))objc_msgSend;
            imp(client, sel, arg, value);
            return YES;
        }
        // 这批 setter 返回 NSError*：非 nil 就是失败（1.2-9 吞掉 error，
        // descriptor 不对时独立 5G 没关掉还误报成功，系统随即拒绝降 LTE）
        id (*imp)(id, SEL, id, BOOL) = (id (*)(id, SEL, id, BOOL))objc_msgSend;
        return imp(client, sel, arg, value) == nil;
    } @catch (__unused NSException *e) {}
    return NO;
}

// 与设置「语音与数据」一致：descriptor 由 context 现造，
// 不要用 getCurrentDataServiceDescriptorSync（拿到的 descriptor 关不掉独立 5G）
static id CCSMDescriptorForContext(id ctx) {
    Class cls = NSClassFromString(@"CTServiceDescriptor");
    SEL make = NSSelectorFromString(@"descriptorWithSubscriptionContext:");
    if (cls && [cls respondsToSelector:make]) {
        @try {
            id (*imp)(id, SEL, id) = (id (*)(id, SEL, id))objc_msgSend;
            return imp(cls, make, ctx);
        } @catch (__unused NSException *e) {}
    }
    return nil;
}

// 独立 5G 语音（VoNR）：设置页 PSUIVoNRSwitchSpecifier 实际调
// setCapabilityVoNR:<context> enabled:（参数是 context 不是 descriptor）
static void CCSMSetVoNR(id client, id ctx, BOOL enable) {
    CCSMCallBoolSetter(client, @"setCapabilityVoNR:enabled:", ctx, enable);
}

static void CCSMWait(double seconds) {
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

// 5G = 自动 5G（Smart Data）+ 独立 5G 开 + 独立 5G 语音开；
// 4G = 4G + 独立 5G/语音关（与设置「语音与数据」图示一致）
static void CCSMApplyRate(CoreTelephonyClient *client, id ctx, long long rate) {
    id descriptor = CCSMDescriptorForContext(ctx);
    if (rate == 4) {
        [client setMaxDataRate:ctx rate:4];
        CCSMWait(0.4);
        // 自动 5G：maxDataRate=5G 之上再开 Smart Data（不开就是「启用 5G」）
        CCSMCallBoolSetter(client, @"setSmartDataMode:enable:", descriptor, YES);
        CCSMCallBoolSetter(client, @"setSupports5GStandalone:enabled:", descriptor, YES);
        CCSMSetVoNR(client, ctx, YES);
        CCSMWait(0.4);
        // 读回确认速率真的到 5G，没到就再设一次并补开 Smart
        NSError *err = nil;
        if ([client getMaxDataRate:ctx error:&err] != 4) {
            [client setMaxDataRate:ctx rate:4];
            CCSMWait(0.4);
            CCSMCallBoolSetter(client, @"setSmartDataMode:enable:", descriptor, YES);
        }
    } else if (rate == 3) {
        // 先关独立 5G 语音/独立 5G/Smart 再降 LTE：独立开着时系统拒绝降速，
        // 1.2-9 只关掉 Smart 就停在「启用 5G」
        CCSMSetVoNR(client, ctx, NO);
        CCSMCallBoolSetter(client, @"setSupports5GStandalone:enabled:", descriptor, NO);
        CCSMCallBoolSetter(client, @"setSmartDataMode:enable:", descriptor, NO);
        CCSMWait(0.4);
        for (int attempt = 0; attempt < 3; attempt++) {
            [client setMaxDataRate:ctx rate:3];
            CCSMWait(0.5);
            NSError *err = nil;
            if ([client getMaxDataRate:ctx error:&err] == 3) break;
            // 还没降下去：再关一次独立 5G 后重试
            CCSMSetVoNR(client, ctx, NO);
            CCSMCallBoolSetter(client, @"setSupports5GStandalone:enabled:", descriptor, NO);
            CCSMWait(0.4);
        }
    } else {
        [client setMaxDataRate:ctx rate:rate];
    }
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        if (argc < 2) return 1;
        if (strcmp(argv[1], "list") == 0 && argc == 2) return CCSMListPlans();
        if (strcmp(argv[1], "set") == 0) {
            if (argc != 5) return 1;
            char *end = NULL;
            long index = strtol(argv[2], &end, 10);
            if (!end || *end || index < 0 || index > 7) return 1;
            BOOL enable;
            if (strcmp(argv[3], "on") == 0) enable = YES;
            else if (strcmp(argv[3], "off") == 0) enable = NO;
            else return 1;
            NSString *token = [NSString stringWithUTF8String:argv[4]];
            if (token.length != 64) return 1;
            return CCSMSetPlan(index, enable, token);
        }
        long long rate = atoll(argv[1]);
        if (rate < 1 || rate > 4) return 1;
        CoreTelephonyClient *client = [[CoreTelephonyClient alloc]
            initWithQueue:dispatch_get_main_queue()];
        NSError *err = nil;
        CTXPCServiceSubscriptionContext *ctx =
            [client getCurrentDataSubscriptionContextSync:&err];
        if (!ctx) return 1;
        CCSMApplyRate(client, ctx, rate);
        // 给 XPC 一点时间完成
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
    }
    return 0;
}
