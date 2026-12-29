#import "CCUIHeaders.h"
#import "CTHeaders.h"
#import <spawn.h>
#import <unistd.h>
#import <objc/runtime.h>
extern char **environ;

@interface CCSwitchMergeModuleViewController : CCUIMenuModuleViewController
@end
@interface CCSwitchMergeModuleBackgroundViewController : UIViewController
@end
@interface CCSwitchMergeModule : NSObject <CCUIContentModule>
@end

@implementation CCSwitchMergeModuleViewController {
    CoreTelephonyClient *_client;
    BOOL _expanded;
    UILongPressGestureRecognizer *_ccsmPress;
}
- (CoreTelephonyClient *)client {
    if (!_client) {
        @try { _client = [[CoreTelephonyClient alloc] initWithQueue:dispatch_get_main_queue()]; }
        @catch (__unused NSException *e) { _client = [CoreTelephonyClient new]; }
    }
    return _client;
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
    if ((self = [super initWithNibName:nib bundle:bundle])) {
        self.title = @"Sim数据切换";
        @try {
            NSBundle *b = [NSBundle bundleForClass:self.class];
            UIImage *glyph = [UIImage imageNamed:@"CCSwitchMerge" inBundle:b compatibleWithTraitCollection:nil];
            if (glyph) [self setGlyphImage:glyph];
            [self setUseTallLayout:YES];
            // 全部靠左对齐：缩进布局预留勾选位，未勾选项标题与勾选项对齐
            if ([self respondsToSelector:@selector(setUseIndentedLayout:)])
                [self setUseIndentedLayout:YES];
            if ([self respondsToSelector:@selector(setIndentation:)])
                [self setIndentation:2];
            // 对齐原版：未选中深灰底 + 白色 SIM 图标（选中态是白底，白图标会看不见）
            [self setSelected:NO];
        } @catch (__unused NSException *e) {}
    }
    return self;
}
- (void)refresh {
    @try { [self setMenuItems:[self updatedMenuItems]]; } @catch (__unused NSException *e) {}
}
- (void)willTransitionToExpandedContentMode:(BOOL)animated {
    [super willTransitionToExpandedContentMode:animated];
    _expanded = YES;
    [self refresh];
}
- (void)didTransitionToExpandedContentMode:(BOOL)animated {
    if ([super respondsToSelector:@selector(didTransitionToExpandedContentMode:)])
        [super didTransitionToExpandedContentMode:animated];
}
- (void)willReturnToExpandedContentModule {
    if (class_getInstanceMethod([self superclass], @selector(willReturnToExpandedContentModule)))
        [super willReturnToExpandedContentModule];
    _expanded = NO;
}
- (BOOL)shouldBeginTransitionToExpandedContentModule { return YES; }
- (BOOL)shouldPerformClickInteraction { return YES; }
- (BOOL)shouldPerformHoverInteraction { return YES; }

// 单击打开面板：
// 上一版失败原因：给系统手势 KVC 伪造 state 调 _handlePressGesture:，
// state 只读、伪造不生效（异常被吞），且 press 手势可能在 viewWillAppear 后才创建/被重置，
// 0.05s 时长没真正落到生效的手势上。
// 这版：自装一个真实的 0.01s 长按手势，Began 时把这个真实手势交给系统
// _handlePressGesture:（state/location 都是真的），原生与 CC18/iOS27 走同一展开路径；
// 同时反复把层级里所有长按手势时长压到 0.01 兜底。
- (void)ccsm_makeTapToExpand {
    @try {
        NSMutableArray<UIView *> *stack = [NSMutableArray array];
        if (self.view) [stack addObject:self.view];
        // 容器视图上的手势也压（CC18 容器可能把长按装在 superview 上）
        UIView *sup = self.view.superview;
        for (int i = 0; sup && i < 3; i++, sup = sup.superview) [stack addObject:sup];
        while (stack.count) {
            UIView *v = stack.lastObject; [stack removeLastObject];
            for (UIGestureRecognizer *g in v.gestureRecognizers) {
                if ([g isKindOfClass:UILongPressGestureRecognizer.class] &&
                    g != _ccsmPress) {
                    [(UILongPressGestureRecognizer *)g setMinimumPressDuration:0.01];
                    [(UILongPressGestureRecognizer *)g setAllowableMovement:100];
                }
            }
            [stack addObjectsFromArray:v.subviews];
        }
    } @catch (__unused NSException *e) {}
}
- (void)ccsm_press:(UILongPressGestureRecognizer *)press {
    if (press.state == UIGestureRecognizerStateBegan && !_expanded) {
        @try {
            SEL handle = NSSelectorFromString(@"_handlePressGesture:");
            if ([self respondsToSelector:handle]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [self performSelector:handle withObject:press];
#pragma clang diagnostic pop
            }
        } @catch (__unused NSException *e) {}
    }
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other { return YES; }
- (void)viewDidLoad {
    [super viewDidLoad];
    [self ccsm_makeTapToExpand];
    _ccsmPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(ccsm_press:)];
    _ccsmPress.minimumPressDuration = 0.01;
    _ccsmPress.allowableMovement = 100;
    _ccsmPress.cancelsTouchesInView = NO;
    _ccsmPress.delegate = (id<UIGestureRecognizerDelegate>)self;
    [self.view addGestureRecognizer:_ccsmPress];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self ccsm_makeTapToExpand];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!_expanded) { [self ccsm_makeTapToExpand]; return; }
    // 5G/4G 切换标题居中（对齐原版）
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:self.view];
    while (stack.count) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if ([v isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)v;
            if ([label.text containsString:@"切换"] && label.superview) {
                label.textAlignment = NSTextAlignmentCenter;
                CGRect f = label.frame;
                f.origin.x = 0; f.size.width = label.superview.bounds.size.width;
                label.frame = f;
            }
        }
        [stack addObjectsFromArray:v.subviews];
    }
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _expanded = NO;
    [self ccsm_makeTapToExpand];
}
// 兜底：单击未展开时经 contentModuleContext 请求展开
- (void)buttonTapped:(id)sender forEvent:(id)event {
    if (_expanded) return;
    @try {
        id context = nil;
        if ([self respondsToSelector:@selector(contentModuleContext)])
            context = [self contentModuleContext];
        NSArray<NSString *> *candidates = @[
            @"expandModule", @"requestExpansion", @"transitionToExpandedContentModule",
            @"presentExpandedContentModule", @"expandContentModule",
            @"requestTransitionToExpandedContentMode", @"beginTransitionToExpandedContentModule"];
        for (NSString *name in candidates) {
            SEL sel = NSSelectorFromString(name);
            if (context && [context respondsToSelector:sel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [context performSelector:sel];
#pragma clang diagnostic pop
                return;
            }
        }
    } @catch (__unused NSException *e) {}
}
- (BOOL)_canShowWhileLocked { return YES; }
// 始终未选中态，避免系统点按/展开时切白底导致白图标看不见
- (void)setSelected:(BOOL)selected { [super setSelected:NO]; }

- (void)switchSIM:(CTXPCServiceSubscriptionContext *)ctx {
    CoreTelephonyClient *client = [self client];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @try {
            if ([ctx respondsToSelector:@selector(setUserDataPreferred:)])
                [ctx setUserDataPreferred:@YES];
            NSError *err = nil;
            [client setActiveUserDataSelection:ctx error:&err];
        } @catch (__unused NSException *e) {}
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [self refresh]; });
    });
}
- (void)switchRate:(long long)rate {
    NSString *rateStr = [NSString stringWithFormat:@"%lld", rate];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    NSString *bundlePath = [NSBundle bundleForClass:self.class].bundlePath;
    if (bundlePath.length) {
        NSString *rel = [bundlePath stringByAppendingPathComponent:@"../../../../usr/local/bin/CCSwitchMergeTool"];
        [candidates addObject:[rel stringByStandardizingPath]];
    }
    [candidates addObject:@"/var/jb/usr/local/bin/CCSwitchMergeTool"];
    [candidates addObject:@"/usr/local/bin/CCSwitchMergeTool"];
    for (NSString *path in candidates) {
        if (access(path.UTF8String, X_OK) != 0) continue;
        pid_t pid = 0;
        const char *argv[] = { path.UTF8String, rateStr.UTF8String, NULL };
        if (posix_spawn(&pid, path.UTF8String, NULL, NULL, (char *const *)argv, environ) == 0) break;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self refresh]; });
}

- (NSArray<CCUIMenuModuleItem *> *)updatedMenuItems {
    NSMutableArray<CCUIMenuModuleItem *> *items = [NSMutableArray array];
    CoreTelephonyClient *client = [self client];
    CTXPCServiceSubscriptionContext *current = nil;
    @try { NSError *e = nil; current = [client getCurrentDataSubscriptionContextSync:&e]; }
    @catch (__unused NSException *e) {}
    long long currentSlot = current ? current.slotID : -1;

    // 双卡流量切换
    for (int slot = 1; slot <= 2; slot++) {
        CTXPCServiceSubscriptionContext *ctx = nil;
        @try { ctx = [CTXPCServiceSubscriptionContext contextWithSlot:slot]; }
        @catch (__unused NSException *e) {}
        if (!ctx) continue;
        NSString *label = nil, *status = nil;
        @try { NSError *e = nil; label = [client copyLabel:ctx error:&e]; } @catch (__unused NSException *e) {}
        @try { NSError *e = nil; status = [client getSIMStatus:ctx error:&e]; } @catch (__unused NSException *e) {}
        BOOL absent = status.length &&
            ([status containsString:@"NotInserted"] || [status containsString:@"Absent"] ||
             [status containsString:@"NoSIM"]);
        if (absent) continue;
        if (!label.length && !status.length) continue;
        NSString *title = label.length ? label : [NSString stringWithFormat:@"SIM %d", slot];
        __weak typeof(self) weakSelf = self;
        CCUIMenuModuleItem *item = [[CCUIMenuModuleItem alloc]
            initWithTitle:title
               identifier:[NSString stringWithFormat:@"sim-%d", slot]
                  handler:^{ [weakSelf switchSIM:ctx]; }];
        item.selected = (slot == currentSlot);
        [items addObject:item];
    }
    if (!items.count) {
        CCUIMenuModuleItem *item = [[CCUIMenuModuleItem alloc]
            initWithTitle:@"无 SIM 卡" identifier:@"sim-none" handler:^{}];
        [items addObject:item];
    }

    // 5G/4G 切换（当前数据卡）
    NSArray<NSNumber *> *rates = nil;
    long long currentRate = -1;
    if (current) {
        @try { NSError *e = nil; rates = [client getSupportedDataRates:current error:&e].rates; }
        @catch (__unused NSException *e) {}
        @try { NSError *e = nil; currentRate = [client getMaxDataRate:current error:&e]; }
        @catch (__unused NSException *e) {}
    }
    if (!rates.count) rates = @[@4, @3];
    NSMutableArray<NSNumber *> *sorted = [rates mutableCopy];
    [sorted sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        return [b compare:a];
    }];
    NSDictionary<NSNumber *, NSString *> *names = @{@4: @"5G", @3: @"4G", @2: @"3G", @1: @"2G"};
    NSMutableArray<NSNumber *> *shown = [NSMutableArray array];
    for (NSNumber *r in sorted) if (names[r]) [shown addObject:r];
    if (shown.count) {
        NSString *header = (shown.count >= 2)
            ? [NSString stringWithFormat:@"%@/%@ 切换", names[shown[0]], names[shown[1]]]
            : @"网络切换";
        CCUIMenuModuleItem *headerItem = [[CCUIMenuModuleItem alloc]
            initWithTitle:header identifier:@"rate-header" handler:^{}];
        [items addObject:headerItem];
        for (NSNumber *r in shown) {
            long long rate = r.longLongValue;
            __weak typeof(self) weakSelf = self;
            CCUIMenuModuleItem *item = [[CCUIMenuModuleItem alloc]
                initWithTitle:names[r]
                   identifier:[NSString stringWithFormat:@"rate-%lld", rate]
                      handler:^{ [weakSelf switchRate:rate]; }];
            item.selected = (rate == currentRate);
            [items addObject:item];
        }
    }
    return items;
}
@end

@implementation CCSwitchMergeModuleBackgroundViewController
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
    if ((self = [super initWithNibName:nib bundle:bundle])) {
        self.view.backgroundColor = UIColor.clearColor;
    }
    return self;
}
@end

@implementation CCSwitchMergeModule {
    CCSwitchMergeModuleViewController *_contentViewController;
    CCSwitchMergeModuleBackgroundViewController *_backgroundViewController;
}
- (UIViewController<CCUIContentModuleContentViewController> *)contentViewController {
    if (!_contentViewController)
        _contentViewController = [[CCSwitchMergeModuleViewController alloc]
            initWithNibName:nil bundle:[NSBundle bundleForClass:self.class]];
    return _contentViewController;
}
- (UIViewController *)backgroundViewController {
    if (!_backgroundViewController)
        _backgroundViewController = [[CCSwitchMergeModuleBackgroundViewController alloc]
            initWithNibName:nil bundle:[NSBundle bundleForClass:self.class]];
    return _backgroundViewController;
}
@end
