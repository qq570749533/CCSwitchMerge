#import "CCUIHeaders.h"
#import "CTHeaders.h"
#import <spawn.h>
#import <unistd.h>
#import <sys/wait.h>
#import <objc/runtime.h>
#import <objc/message.h>
extern char **environ;

@interface CCSwitchMergeModuleViewController : CCUIMenuModuleViewController
@end
@interface CCSwitchMergeModuleBackgroundViewController : UIViewController
@end
@interface CCSwitchMergeModule : NSObject <CCUIContentModule>
@end

@interface CCSwitchMergeModuleViewController ()
@property (nonatomic, strong) id moduleContext;
- (NSDictionary *)ccsm_planForSlot:(int)slot;
- (void)ccsm_fetchPlans;
@end
@implementation CCSwitchMergeModuleViewController {
    CoreTelephonyClient *_client;
    BOOL _expanded;
    UITapGestureRecognizer *_ccsmTap;
    NSTimeInterval _lastOpenTime;
    BOOL _ccsmLayingOut;
    BOOL _ccsmReentrancy;
    UILabel *_ccsmHeaderLabel;
    UIView *_ccsmHeaderCell;
    NSTimeInterval _ccsmLastTapExpandCheck;
    UIView *_ccsmLastTapExpandSuperview;
    NSString *_ccsmToolPath;
    NSMutableDictionary<NSNumber *, NSString *> *_ccsmSimTitles;
    NSTimeInterval _ccsmLastSIMButtonDown;
    NSArray<NSDictionary *> *_ccsmPlans;
    BOOL _ccsmPlansLoading;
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
    [self ccsm_fetchPlans];
}
- (void)didTransitionToExpandedContentMode:(BOOL)expanded {
    if ([super respondsToSelector:@selector(didTransitionToExpandedContentMode:)])
        [super didTransitionToExpandedContentMode:expanded];
    // 系统收起/回到折叠态时复位，避免下一次单击被 _expanded 卡死
    if (!expanded) _expanded = NO;
}
- (void)willReturnToExpandedContentModule {
    if (class_getInstanceMethod([self superclass], @selector(willReturnToExpandedContentModule)))
        [super willReturnToExpandedContentModule];
    _expanded = NO;
}
- (BOOL)shouldBeginTransitionToExpandedContentModule { return YES; }
- (BOOL)shouldPerformClickInteraction { return YES; }
- (BOOL)shouldPerformHoverInteraction { return YES; }

// 遍历视图树，把系统自带的长按手势时长压到接近 0，保证短按即可被系统识别
- (void)ccsm_makeTapToExpand {
    @try {
        NSMutableArray<UIView *> *stack = [NSMutableArray array];
        if (self.view) [stack addObject:self.view];
        UIView *sup = self.view.superview;
        for (int i = 0; sup && i < 3; i++, sup = sup.superview) [stack addObject:sup];
        while (stack.count) {
            UIView *v = stack.lastObject; [stack removeLastObject];
            for (UIGestureRecognizer *g in v.gestureRecognizers) {
                if ([g isKindOfClass:UILongPressGestureRecognizer.class]) {
                    UILongPressGestureRecognizer *lp = (UILongPressGestureRecognizer *)g;
                    if (lp.minimumPressDuration != 0.01) lp.minimumPressDuration = 0.01;
                    if (lp.allowableMovement != 100) lp.allowableMovement = 100;
                }
            }
            [stack addObjectsFromArray:v.subviews];
        }
    } @catch (__unused NSException *e) {}
}

// 收集 responder 链上的全部对象（superview 包装层 + nextResponder 链）
- (NSMutableArray<id> *)ccsm_responders {
    NSMutableArray<id> *chain = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    UIView *v = self.view;
    while (v) {
        if (![seen containsObject:v]) { [chain addObject:v]; [seen addObject:v]; }
        v = v.superview;
    }
    id r = self.view;
    while (r) {
        if (![seen containsObject:r]) { [chain addObject:r]; [seen addObject:r]; }
        r = [r nextResponder];
    }
    return chain;
}
// 剥开 CC18 包装 context，沿 ivar 找响应 requestExpandModule 的内层原生 context
- (id)ccsm_nativeContextFrom:(id)obj visited:(NSMutableSet *)visited {
    if (!obj || [visited containsObject:obj]) return nil;
    [visited addObject:obj];
    if ([obj respondsToSelector:@selector(requestExpandModule)]) return obj;
    // 遍历实例变量
    unsigned int n = 0;
    Ivar *ivars = class_copyIvarList(object_getClass(obj), &n);
    for (unsigned int i = 0; i < n; i++) {
        Ivar iv = ivars[i];
        const char *name = ivar_getName(iv);
        if (!name) continue;
        @try {
            id inner = object_getIvar(obj, iv);
            id hit = [self ccsm_nativeContextFrom:inner visited:visited];
            if (hit) { free(ivars); return hit; }
        } @catch (__unused NSException *e) {}
    }
    free(ivars);
    // 遍历常见属性选择器
    NSArray<NSString *> *props = @[@"contentModuleContext", @"moduleContext",
        @"context", @"_innerContext", @"innerContext", @"inner"];
    for (NSString *p in props) {
        SEL sel = NSSelectorFromString(p);
        if ([obj respondsToSelector:sel]) {
            @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                id inner = [obj performSelector:sel];
#pragma clang diagnostic pop
                id hit = [self ccsm_nativeContextFrom:inner visited:visited];
                if (hit) return hit;
            } @catch (__unused NSException *e) {}
        }
    }
    return nil;
}
- (id)ccsmContext {
    // 优先系统在控制器上注入的原生 context，兜底 Module 转发的包装 context
    id native = nil;
    @try {
        if ([self respondsToSelector:@selector(contentModuleContext)])
            native = [self contentModuleContext];
    } @catch (__unused NSException *e) {}
    if (!native) native = _moduleContext;
    if (native) {
        NSMutableSet *v = [NSMutableSet set];
        id inner = [self ccsm_nativeContextFrom:native visited:v];
        if (inner) native = inner;
    }
    return native;
}
- (void)ccsm_openPanel {
    if (_expanded) return;
    if (_ccsmReentrancy) return;
    // 去抖：0.5s 内手势/点击回调重复触发只认一次，避免互相竞争
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - _lastOpenTime < 0.5) return;

    id context = [self ccsmContext];

    // 第一步：沿 responder 链找 CC18 展开容器入口（带参）
    NSArray<NSString *> *expandSels = @[
        @"_expandFromClickInteraction:", @"expandFromClickInteraction:",
        @"expandModuleAnimated:", @"_expandModuleAnimated:",
        @"requestExpandModule"];
    // 第二步：沿 responder 链找弹菜单入口（无参）
    NSArray<NSString *> *menuSels = @[
        @"performTapFromLongPress", @"presentContextMenu",
        @"presentContextMenuForInteraction", @"presentMenu",
        @"presentExpandedContentModule"];

    NSMutableArray<id> *responders = [self ccsm_responders];

    BOOL fired = NO;

    // 先在 context 上探测原生展开入口
    if (context) {
        SEL nativeExpand = NSSelectorFromString(@"requestExpandModule");
        if ([context respondsToSelector:nativeExpand]) {
            _ccsmReentrancy = YES;
            @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [context performSelector:nativeExpand];
#pragma clang diagnostic pop
                fired = YES;
            } @catch (__unused NSException *e) {}
            _ccsmReentrancy = NO;
            _lastOpenTime = now;
            _expanded = YES;
            return;
        }
    }

    // responder 链展开容器步（独立执行，不影响下一步菜单步）
    for (NSString *s in expandSels) {
        SEL sel = NSSelectorFromString(s);
        for (id r in responders) {
            if ([r respondsToSelector:sel]) {
                _ccsmReentrancy = YES;
                @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                    [r performSelector:sel withObject:nil];
#pragma clang diagnostic pop
                    fired = YES;
                } @catch (__unused NSException *e) {}
                _ccsmReentrancy = NO;
                break;
            }
        }
    }
    // 弹菜单步（独立执行；performTapFromLongPress 会回环 buttonTapped，靠重入标志断递归）
    for (NSString *s in menuSels) {
        SEL sel = NSSelectorFromString(s);
        for (id r in responders) {
            if ([r respondsToSelector:sel]) {
                _ccsmReentrancy = YES;
                @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                    [r performSelector:sel];
#pragma clang diagnostic pop
                    fired = YES;
                } @catch (__unused NSException *e) {}
                _ccsmReentrancy = NO;
                break;
            }
        }
    }
    if (fired) { _lastOpenTime = now; _expanded = YES; return; }

    // 控制器内部兜底：把真实长按手势交给系统 press 处理
    SEL handle = NSSelectorFromString(@"_handlePressGesture:");
    if ([self respondsToSelector:handle]) {
        @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [self performSelector:handle withObject:nil];
#pragma clang diagnostic pop
        } @catch (__unused NSException *e) {}
    }
}
- (void)ccsm_tap:(UITapGestureRecognizer *)tap {
    if (tap.state == UIGestureRecognizerStateRecognized) {
        [self ccsm_openPanel];
    }
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other { return YES; }
- (void)viewDidLoad {
    [super viewDidLoad];
    [self ccsm_makeTapToExpand];
    _ccsmTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(ccsm_tap:)];
    _ccsmTap.cancelsTouchesInView = NO;
    _ccsmTap.delegate = (id<UIGestureRecognizerDelegate>)self;
    [self.view addGestureRecognizer:_ccsmTap];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self ccsm_makeTapToExpand];
    [self ccsm_centerHeader];
}

- (void)ccsm_centerHeader {
    // 标题行居中：只对标题所在 cell 用公开 setter 去掉前导勾选缩进，再把标题
    // 容器/标签撑到整行全宽并居中；不直读私有 ivar、不隐藏前导视图、不写 KVC。
    @try {
        UIView *root = self.view;
        if (!root) return;
        static Class cellClass;
        static dispatch_once_t cellOnce;
        dispatch_once(&cellOnce, ^{ cellClass = objc_getClass("CCUIMenuModuleItemView"); });

        // 判断 view 是否仍挂在 root 层级内（脱离则视为被重建，缓存失效）
        BOOL (^stillOnRoot)(UIView *) = ^BOOL(UIView *view) {
            UIView *p = view;
            while (p && p != root) p = p.superview;
            return p == root;
        };

        UILabel *label = _ccsmHeaderLabel;
        UIView *cell = _ccsmHeaderCell;
        if (label && !stillOnRoot(label)) { label = nil; cell = nil; }
        if (cell && !stillOnRoot(cell)) cell = nil;

        if (!label) {
            NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
            while (stack.count) {
                UIView *v = stack.lastObject; [stack removeLastObject];
                @try {
                    if ([v isKindOfClass:UILabel.class] &&
                        [((UILabel *)v).text containsString:@"切换"]) {
                        label = (UILabel *)v;
                        break;
                    }
                } @catch (__unused NSException *e) {}
                [stack addObjectsFromArray:v.subviews];
            }
        }
        if (label && !cell) {
            cell = label;
            while (cell && cellClass && ![cell isKindOfClass:cellClass]) cell = cell.superview;
        }
        if (!label || !cell) return;
        _ccsmHeaderLabel = label;
        _ccsmHeaderCell = cell;

        CGFloat cellW = cell.bounds.size.width;
        // 已居中且整行全宽则跳过，避免每次布局重建 attributedText/重复设 frame
        if (_ccsmHeaderCell == cell && label.textAlignment == NSTextAlignmentCenter &&
            label.frame.origin.x == 0 && fabs(label.frame.size.width - cellW) < 0.5)
            return;
        // 1) 对该 cell 单独去掉前导缩进（公开 setter，标量 NSUInteger 参数）
        SEL indentSel = @selector(setIndentation:);
        if ([cell respondsToSelector:indentSel]) {
            @try {
                void (*imp)(id, SEL, NSUInteger) =
                    (void(*)(id, SEL, NSUInteger))objc_msgSend;
                imp(cell, indentSel, 0);
            } @catch (__unused NSException *e) {}
        }
        // 2) 标记需要重新布局（不在布局周期内同步 layoutIfNeeded，防递归）
        @try { [cell setNeedsLayout]; } @catch (__unused NSException *e) {}
        // 3) 标题容器与标签撑到整行全宽、居中对齐
        UIView *emoji = label.superview;
        @try {
            if (emoji && emoji != cell) {
                CGRect ef = emoji.frame;
                ef.origin.x = 0.0; ef.size.width = cellW;
                emoji.frame = ef;
            }
        } @catch (__unused NSException *e) {}
        BOOL wasCentered = (label.textAlignment == NSTextAlignmentCenter);
        label.textAlignment = NSTextAlignmentCenter;
        if (label.attributedText && !wasCentered) {
            NSMutableAttributedString *mas =
                [[NSMutableAttributedString alloc] initWithAttributedString:label.attributedText];
            NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
            ps.alignment = NSTextAlignmentCenter;
            [mas addAttribute:NSParagraphStyleAttributeName value:ps
                        range:NSMakeRange(0, mas.length)];
            label.attributedText = mas;
        }
        CGRect lf = label.frame;
        lf.origin.x = 0.0; lf.size.width = cellW;
        label.frame = lf;
    } @catch (__unused NSException *e) {}
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!_expanded) {
        // 折叠态布局很频繁：同一父视图 0.5s 内只遍历一次手势树
        NSTimeInterval now = CACurrentMediaTime();
        if (_ccsmLastTapExpandSuperview != self.view.superview ||
            now - _ccsmLastTapExpandCheck >= 0.5) {
            _ccsmLastTapExpandSuperview = self.view.superview;
            _ccsmLastTapExpandCheck = now;
            [self ccsm_makeTapToExpand];
        }
        return;
    }
    if (_ccsmLayingOut) return;
    _ccsmLayingOut = YES;
    [self ccsm_centerHeader];
    [self ccsm_layoutSIMButtons];
    _ccsmLayingOut = NO;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _expanded = NO;
    [self ccsm_makeTapToExpand];
}
// 系统短按回调：直接走展开
- (void)buttonTapped:(id)sender forEvent:(id)event {
    if (_ccsmReentrancy) return;
    if (_expanded) return;
    [self ccsm_openPanel];
}
- (BOOL)_canShowWhileLocked { return YES; }
// 始终未选中态，避免系统点按/展开时切白底导致白图标看不见
- (void)setSelected:(BOOL)selected { [super setSelected:NO]; }

- (void)ccsm_simButtonDown:(UIButton *)sender {
    _ccsmLastSIMButtonDown = CACurrentMediaTime();
}
- (void)switchSIM:(CTXPCServiceSubscriptionContext *)ctx {
    // 点右侧开关按钮时行本身的点按可能同时触发，避免顺带切流量卡
    if (CACurrentMediaTime() - _ccsmLastSIMButtonDown < 1.0) return;
    // 已关闭的卡行点按不切流量（右侧按钮重新开启后才能选）
    NSDictionary *plan = [self ccsm_planForSlot:(int)ctx.slotID];
    if (plan && ![plan[@"enabled"] boolValue]) return;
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
- (NSString *)ccsm_toolPath {
    if (_ccsmToolPath) return _ccsmToolPath;
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    NSString *bundlePath = [NSBundle bundleForClass:self.class].bundlePath;
    if (bundlePath.length) {
        NSString *rel = [bundlePath stringByAppendingPathComponent:@"../../../../usr/local/bin/CCSwitchMergeTool"];
        [candidates addObject:[rel stringByStandardizingPath]];
    }
    [candidates addObject:@"/var/jb/usr/local/bin/CCSwitchMergeTool"];
    [candidates addObject:@"/usr/local/bin/CCSwitchMergeTool"];
    for (NSString *path in candidates) {
        if (access(path.UTF8String, X_OK) == 0) { _ccsmToolPath = path; break; }
    }
    return _ccsmToolPath;
}
- (void)switchRate:(long long)rate {
    NSString *path = [self ccsm_toolPath];
    if (path) {
        NSString *rateStr = (rate >= 1 && rate <= 4)
            ? @[@"1", @"2", @"3", @"4"][rate - 1]
            : [NSString stringWithFormat:@"%lld", rate];
        pid_t pid = 0;
        const char *argv[] = { path.UTF8String, rateStr.UTF8String, NULL };
        posix_spawn(&pid, path.UTF8String, NULL, NULL, (char *const *)argv, environ);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self refresh]; });
}

// 异步跑工具 list，拿每张卡的开启状态（工具带 CommCenter 权限，模块进程没有）
- (void)ccsm_fetchPlans {
    if (_ccsmPlansLoading) return;
    NSString *path = [self ccsm_toolPath];
    if (!path) return;
    _ccsmPlansLoading = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *plans = nil;
        int pipefd[2];
        if (pipe(pipefd) == 0) {
            posix_spawn_file_actions_t actions;
            posix_spawn_file_actions_init(&actions);
            posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
            posix_spawn_file_actions_addclose(&actions, pipefd[0]);
            posix_spawn_file_actions_addclose(&actions, pipefd[1]);
            pid_t pid = 0;
            const char *argv[] = { path.UTF8String, "list", NULL };
            if (posix_spawn(&pid, path.UTF8String, &actions, NULL,
                            (char *const *)argv, environ) == 0) {
                close(pipefd[1]);
                NSMutableData *data = [NSMutableData data];
                char buf[4096];
                ssize_t n;
                while ((n = read(pipefd[0], buf, sizeof(buf))) > 0)
                    [data appendBytes:buf length:(NSUInteger)n];
                close(pipefd[0]);
                int status = 0;
                waitpid(pid, &status, 0);
                id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([json isKindOfClass:NSDictionary.class] &&
                    [json[@"plans"] isKindOfClass:NSArray.class])
                    plans = json[@"plans"];
            } else {
                close(pipefd[0]);
                close(pipefd[1]);
            }
            posix_spawn_file_actions_destroy(&actions);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self->_ccsmPlansLoading = NO;
            if (plans.count) {
                self->_ccsmPlans = plans;
                // 只有菜单行数少于计划数（被关的卡没行）才重建菜单补行；
                // 双行都在时只重排按钮文字，避免菜单行反复重建
                if (plans.count > self->_ccsmSimTitles.count && self->_expanded)
                    [self refresh];
                [self.view setNeedsLayout];
            }
        });
    });
}

// 行（slot）对应的计划：先按运营商名匹配，匹配不到按顺序对应
- (NSDictionary *)ccsm_planForSlot:(int)slot {
    if (!_ccsmPlans.count) return nil;
    NSString *title = _ccsmSimTitles[@(slot)];
    if (title.length) {
        for (NSDictionary *plan in _ccsmPlans) {
            NSString *name = plan[@"name"];
            if ([name isKindOfClass:NSString.class] && name.length &&
                ([name containsString:title] || [title containsString:name]))
                return plan;
        }
    }
    if (!_ccsmSimTitles[@(slot)]) return nil;
    NSUInteger pos = 0;
    for (NSNumber *key in _ccsmSimTitles)
        if (key.intValue < slot) pos++;
    if (pos < _ccsmPlans.count) return _ccsmPlans[pos];
    return nil;
}

- (void)ccsm_toggleSIM:(UIButton *)sender {
    int slot = (int)sender.tag - 0xCC500;
    NSDictionary *plan = [self ccsm_planForSlot:slot];
    NSString *path = [self ccsm_toolPath];
    if (!plan || !path) return;
    BOOL enable = ![plan[@"enabled"] boolValue];
    NSString *index = [plan[@"index"] stringValue];
    NSString *token = plan[@"token"];
    if (![token isKindOfClass:NSString.class] || token.length != 64) return;
    // 先乐观更新按钮文字，稍后重新拉状态校准
    [sender setTitle:(enable ? @"已开启" : @"已关闭") forState:UIControlStateNormal];
    sender.enabled = NO;
    pid_t pid = 0;
    const char *argv[] = { path.UTF8String, "set", index.UTF8String,
                           enable ? "on" : "off", token.UTF8String, NULL };
    posix_spawn(&pid, path.UTF8String, NULL, NULL, (char *const *)argv, environ);
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        sender.enabled = YES;
        [self ccsm_fetchPlans];
    });
}

// 电信/联通每行右侧加半透明白色方形按钮，显示已开启/已关闭（5G/4G 行不加）
- (void)ccsm_layoutSIMButtons {
    @try {
        if (!_ccsmSimTitles.count) return;
        static Class cellClass;
        static dispatch_once_t cellOnce;
        dispatch_once(&cellOnce, ^{ cellClass = objc_getClass("CCUIMenuModuleItemView"); });
        if (!cellClass) return;
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:self.view];
        while (stack.count) {
            UIView *v = stack.lastObject; [stack removeLastObject];
            if ([v isKindOfClass:cellClass]) {
                // 找该行标题
                NSString *rowTitle = nil;
                NSMutableArray<UIView *> *inner = [NSMutableArray arrayWithObject:v];
                while (inner.count && !rowTitle) {
                    UIView *iv = inner.lastObject; [inner removeLastObject];
                    if ([iv isKindOfClass:UIButton.class]) continue;
                    if ([iv isKindOfClass:UILabel.class] &&
                        ((UILabel *)iv).text.length)
                        rowTitle = ((UILabel *)iv).text;
                    [inner addObjectsFromArray:iv.subviews];
                }
                int slot = 0;
                for (NSNumber *key in _ccsmSimTitles)
                    if ([_ccsmSimTitles[key] isEqualToString:rowTitle])
                        slot = key.intValue;
                UIButton *button = nil;
                for (UIView *sub in v.subviews)
                    if (sub.tag >= 0xCC501 && sub.tag <= 0xCC51F)
                        button = (UIButton *)sub;
                NSDictionary *plan = slot ? [self ccsm_planForSlot:slot] : nil;
                if (!plan) {
                    button.hidden = YES;
                    continue;
                }
                if (!button) {
                    button = [UIButton buttonWithType:UIButtonTypeCustom];
                    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.25];
                    button.layer.cornerRadius = 4;
                    button.layer.masksToBounds = YES;
                    button.titleLabel.font = [UIFont systemFontOfSize:13];
                    [button setTitleColor:UIColor.whiteColor
                                 forState:UIControlStateNormal];
                    [button setTitleColor:UIColor.whiteColor
                                 forState:UIControlStateDisabled];
                    [v addSubview:button];
                }
                // 布局每帧都走：target 只在按钮新建/换卡槽时绑，
                // frame/置顶只在变化时写，避免每帧重复 remove/add target
                if (button.tag != 0xCC500 + slot) {
                    [button removeTarget:self action:NULL
                        forControlEvents:UIControlEventTouchUpInside];
                    [button removeTarget:self action:NULL
                        forControlEvents:UIControlEventTouchDown];
                    [button addTarget:self action:@selector(ccsm_simButtonDown:)
                     forControlEvents:UIControlEventTouchDown];
                    [button addTarget:self action:@selector(ccsm_toggleSIM:)
                     forControlEvents:UIControlEventTouchUpInside];
                    button.tag = 0xCC500 + slot;
                }
                button.hidden = NO;
                BOOL on = [plan[@"enabled"] boolValue];
                NSString *text = on ? @"已开启" : @"已关闭";
                if (![button.currentTitle isEqualToString:text])
                    [button setTitle:text forState:UIControlStateNormal];
                CGFloat bw = 62, bh = 28;
                CGRect frame = CGRectMake(v.bounds.size.width - bw - 12,
                                          (v.bounds.size.height - bh) / 2, bw, bh);
                if (!CGRectEqualToRect(button.frame, frame)) button.frame = frame;
                if (v.subviews.lastObject != button) [v bringSubviewToFront:button];
                continue;
            }
            [stack addObjectsFromArray:v.subviews];
        }
    } @catch (__unused NSException *e) {}
}

- (NSArray<CCUIMenuModuleItem *> *)updatedMenuItems {
    NSMutableArray<CCUIMenuModuleItem *> *items = [NSMutableArray array];
    CoreTelephonyClient *client = [self client];
    CTXPCServiceSubscriptionContext *current = nil;
    @try { NSError *e = nil; current = [client getCurrentDataSubscriptionContextSync:&e]; }
    @catch (__unused NSException *e) {}
    long long currentSlot = current ? current.slotID : -1;

    // 双卡流量切换。关掉一张卡后系统不再返回它的 label/status，
    // 不能因此把那一行删掉：用上次已知的标题 + 计划列表（CTCellularPlanManager
    // 里被关的卡仍在）把两行都补齐，右侧按钮才能重新开启。
    NSDictionary<NSNumber *, NSString *> *prevTitles = [_ccsmSimTitles copy];
    NSMutableDictionary<NSNumber *, NSString *> *titles =
        [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, CTXPCServiceSubscriptionContext *> *contexts =
        [NSMutableDictionary dictionary];
    for (int slot = 1; slot <= 2; slot++) {
        CTXPCServiceSubscriptionContext *ctx = nil;
        @try { ctx = [CTXPCServiceSubscriptionContext contextWithSlot:slot]; }
        @catch (__unused NSException *e) {}
        if (!ctx) continue;
        contexts[@(slot)] = ctx;
        NSString *label = nil, *status = nil;
        @try { NSError *e = nil; label = [client copyLabel:ctx error:&e]; } @catch (__unused NSException *e) {}
        @try { NSError *e = nil; status = [client getSIMStatus:ctx error:&e]; } @catch (__unused NSException *e) {}
        BOOL absent = status.length &&
            ([status containsString:@"NotInserted"] || [status containsString:@"Absent"] ||
             [status containsString:@"NoSIM"]);
        if (label.length && !absent) titles[@(slot)] = label;
        else if (status.length && !absent && !label.length)
            titles[@(slot)] = [NSString stringWithFormat:@"SIM %d", slot];
    }
    if (_ccsmPlans.count) {
        // 计划列表为准补齐被关的卡：没匹配上可见行的计划，依次填到空缺卡槽
        NSMutableArray<NSDictionary *> *unmatched = [NSMutableArray array];
        for (NSDictionary *plan in _ccsmPlans) {
            NSString *name = plan[@"name"];
            BOOL matched = NO;
            for (NSNumber *key in titles)
                if ([name isKindOfClass:NSString.class] && name.length &&
                    ([name containsString:titles[key]] ||
                     [titles[key] containsString:name]))
                    matched = YES;
            if (!matched) [unmatched addObject:plan];
        }
        for (int slot = 1; slot <= 2 && unmatched.count; slot++) {
            if (titles[@(slot)] || !contexts[@(slot)]) continue;
            NSDictionary *plan = unmatched.firstObject;
            [unmatched removeObjectAtIndex:0];
            NSString *name = plan[@"name"];
            titles[@(slot)] = ([name isKindOfClass:NSString.class] && name.length)
                ? name : (prevTitles[@(slot)] ?: [NSString stringWithFormat:@"SIM %d", slot]);
        }
    } else {
        // 计划还没拉到时用上次标题保住双行（刚关卡后立刻刷新也不丢行）
        for (NSNumber *key in prevTitles)
            if (!titles[key] && contexts[key]) titles[key] = prevTitles[key];
    }
    _ccsmSimTitles = titles;
    for (int slot = 1; slot <= 2; slot++) {
        NSString *title = titles[@(slot)];
        CTXPCServiceSubscriptionContext *ctx = contexts[@(slot)];
        if (!title || !ctx) continue;
        __weak typeof(self) weakSelf = self;
        CCUIMenuModuleItem *item = [[CCUIMenuModuleItem alloc]
            initWithTitle:title
               identifier:(slot == 1 ? @"sim-1" : @"sim-2")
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
    static NSDictionary<NSNumber *, NSString *> *names;
    static NSDictionary<NSNumber *, NSString *> *rateIDs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @{@4: @"5G", @3: @"4G", @2: @"3G", @1: @"2G"};
        rateIDs = @{@4: @"rate-4", @3: @"rate-3", @2: @"rate-2", @1: @"rate-1"};
    });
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
                   identifier:rateIDs[r]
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
    id _moduleContext;
}
- (void)setContentModuleContext:(id)context {
    _moduleContext = context;
    if (_contentViewController) _contentViewController.moduleContext = context;
}
- (UIViewController<CCUIContentModuleContentViewController> *)contentViewController {
    if (!_contentViewController) {
        _contentViewController = [[CCSwitchMergeModuleViewController alloc]
            initWithNibName:nil bundle:[NSBundle bundleForClass:self.class]];
        _contentViewController.moduleContext = _moduleContext;
    }
    return _contentViewController;
}
- (UIViewController *)backgroundViewController {
    if (!_backgroundViewController)
        _backgroundViewController = [[CCSwitchMergeModuleBackgroundViewController alloc]
            initWithNibName:nil bundle:[NSBundle bundleForClass:self.class]];
    return _backgroundViewController;
}
@end
