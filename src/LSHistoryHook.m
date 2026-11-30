#import "LSHistory.h"
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - 前向声明

@interface LSHistoryEntry : NSObject
+ (instancetype)shared;
+ (UIWindow *)keyWindow;
+ (UIViewController *)topViewController;
+ (void)toastInKeyWindow:(NSString *)text;
- (void)showList;
@end

#pragma mark - 悬浮按钮

/// 挂在主界面左下角的圆形按钮
///
/// 放左边是因为原 App 右下角有「重置当前位置」按钮，
/// 放右边会挡住它。
@interface LSFloatingButton : UIButton
@end

@implementation LSFloatingButton

- (instancetype)init {
    if (self = [super initWithFrame:CGRectMake(0, 0, 52, 52)]) {
        self.backgroundColor = [UIColor colorWithRed:0.11 green:0.44 blue:0.86 alpha:0.92];
        self.layer.cornerRadius = 26;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.28;
        self.layer.shadowRadius = 8;
        self.layer.shadowOffset = CGSizeMake(0, 3);

        if (@available(iOS 13.0, *)) {
            UIImage *img = [UIImage systemImageNamed:@"bookmark.fill"];
            [self setImage:img forState:UIControlStateNormal];
            self.tintColor = [UIColor whiteColor];
        } else {
            [self setTitle:@"★" forState:UIControlStateNormal];
            [self setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            self.titleLabel.font = [UIFont boldSystemFontOfSize:24];
        }
    }
    return self;
}

@end

#pragma mark - 位置列表

/// 只读原 App 的收藏夹，不自己存
///
/// 你在原 App 里加的位置，这里立刻能看到；
/// 这里切位置，等于替你在原 App 里点「开始定位」。
@interface LSPlaceListController : UITableViewController
@property (nonatomic, strong) NSArray<LSPlace *> *places;
@end

@implementation LSPlaceListController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"常用位置";
    self.tableView.rowHeight = 62;

    // 诊断入口：定位接口 + 崩溃日志
    UIBarButtonItem *diag =
        [[UIBarButtonItem alloc] initWithTitle:@"诊断"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(showDiagnosticsMenu)];
    self.navigationItem.rightBarButtonItem = diag;
}

/// 诊断菜单：分开两个入口
///
/// 直接把两块内容塞进一个页面会很乱，
/// 而且诊断接口那次崩过，单独一个入口更好定位问题。
- (void)showDiagnosticsMenu {
    UIAlertController *sheet =
        [UIAlertController alertControllerWithTitle:@"诊断"
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:@"崩溃日志"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        [self showCrashLogs];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"定位接口"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        [self showDiagnostics];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];

    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

/// 崩溃日志列表（来自 LSCrashLog.m）
- (void)showCrashLogs {
    Class crashVC = NSClassFromString(@"LSCrashListVC");
    if (!crashVC) {
        [LSHistoryEntry toastInKeyWindow:@"崩溃日志模块未加载"];
        return;
    }

    UIViewController *vc = [[crashVC alloc] init];
    UINavigationController *nav =
        [[UINavigationController alloc] initWithRootViewController:vc];
    vc.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"关闭"
                                         style:UIBarButtonItemStyleDone
                                        target:self
                                        action:@selector(dismissDiagnostics)];

    [self presentViewController:nav animated:YES completion:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadPlaces];
}

- (void)reloadPlaces {
    [[LSAppPlaces shared] reload];
    self.places = [[LSAppPlaces shared] namedPlaces];
    [self.tableView reloadData];
}

- (void)showDiagnostics {
    // 点诊断闪退，最可能是 diagnostics 里某一步抛异常。
    // 这里再兜一层：即使 diagnostics 崩了，也不能把 App 带走。
    NSString *text = nil;
    @try {
        text = [[LSLocationDriver shared] diagnostics];
    } @catch (NSException *e) {
        text = [NSString stringWithFormat:@"诊断生成失败：%@\n%@",
                e.reason, e.callStackSymbols];
    }
    if (text.length == 0) text = @"没有可用的诊断信息";

    // 用 modal 呈现而不是 pushViewController：
    // 这个列表页是包在 UINavigationController 里 modal 出来的，
    // push 有时会因为层级问题出意外，modal 更稳。
    UIViewController *vc = [UIViewController new];
    vc.title = @"定位接口诊断";
    vc.view.backgroundColor = [UIColor systemBackgroundColor];

    UITextView *tv = [[UITextView alloc] initWithFrame:CGRectZero];
    tv.text = text;
    tv.editable = NO;
    tv.selectable = YES;
    tv.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    tv.translatesAutoresizingMaskIntoConstraints = NO;
    tv.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    [vc.view addSubview:tv];

    UILayoutGuide *safe = vc.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [tv.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [tv.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor],
        [tv.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor],
        [tv.bottomAnchor constraintEqualToAnchor:vc.view.bottomAnchor],
    ]];

    UINavigationController *nav =
        [[UINavigationController alloc] initWithRootViewController:vc];
    vc.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"关闭"
                                         style:UIBarButtonItemStyleDone
                                        target:self
                                        action:@selector(dismissDiagnostics)];

    [self presentViewController:nav animated:YES completion:nil];
}

- (void)dismissDiagnostics {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return (NSInteger)self.places.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    NSUInteger total = [[LSAppPlaces shared] totalCount];
    NSUInteger named = self.places.count;

    if (named == 0) {
        if (total == 0) {
            return @"原 App 里还没有位置。先在它自己的收藏夹里加几个（记得填备注），这里就会出现。";
        }
        return [NSString stringWithFormat:
                @"原 App 里有 %lu 条记录，但都没有备注名，所以不显示。\n去原 App 里给它们改个备注就能出现在这里。",
                (unsigned long)total];
    }
    return [NSString stringWithFormat:
            @"只显示有备注的位置（共 %lu 条，去重后 %lu 个）。点一下直接切过去。",
            (unsigned long)total, (unsigned long)named];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"place";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:cid];
    }

    if (ip.row < (NSInteger)self.places.count) {
        LSPlace *p = self.places[ip.row];
        cell.textLabel.text = p.name;
        cell.detailTextLabel.text = [p coordinateText];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        // 不用箭头，点一下就直接切，不给「还要再点一次」的暗示
        cell.accessoryType = UITableViewCellAccessoryNone;
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];

    if (ip.row >= (NSInteger)self.places.count) return;

    LSPlace *p = self.places[ip.row];
    BOOL ok = [[LSLocationDriver shared] applyLatitude:p.latitude
                                                     longitude:p.longitude
                                                        remark:p.name];

    if (ok) {
        NSString *msg = [NSString stringWithFormat:@"已切到 %@", p.name];
        [self dismissViewControllerAnimated:YES completion:^{
            [LSHistoryEntry toastInKeyWindow:msg];
        }];
    } else {
        NSString *detail = [[LSLocationDriver shared] lastAttempt] ?: @"未知原因";
        [LSHistoryEntry toastInKeyWindow:[NSString stringWithFormat:@"切换失败：%@", detail]];
    }
}

@end

#pragma mark - 入口对象

@implementation LSHistoryEntry

+ (instancetype)shared {
    static LSHistoryEntry *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [LSHistoryEntry new]; });
    return s;
}

+ (UIWindow *)keyWindow {
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow) return w;
            }
        }
    }
    return UIApplication.sharedApplication.keyWindow;
}

+ (UIViewController *)topViewController {
    UIWindow *win = [self keyWindow];
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;

    if ([vc isKindOfClass:[UINavigationController class]]) {
        vc = ((UINavigationController *)vc).visibleViewController;
    } else if ([vc isKindOfClass:[UITabBarController class]]) {
        vc = ((UITabBarController *)vc).selectedViewController;
    }
    return vc;
}

+ (void)toastInKeyWindow:(NSString *)text {
    UIWindow *win = [self keyWindow];
    if (!win) return;

    UILabel *l = [UILabel new];
    l.text = text;
    l.textColor = [UIColor whiteColor];
    l.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.82];
    l.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    l.textAlignment = NSTextAlignmentCenter;
    l.layer.cornerRadius = 10;
    l.clipsToBounds = YES;
    l.alpha = 0;

    CGSize sz = [text sizeWithAttributes:@{NSFontAttributeName: l.font}];
    l.frame = CGRectMake((win.bounds.size.width - sz.width - 40) / 2,
                         win.bounds.size.height - 170,
                         sz.width + 40, 40);
    [win addSubview:l];

    [UIView animateWithDuration:0.2 animations:^{
        l.alpha = 1;
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.3 delay:1.4 options:0 animations:^{
            l.alpha = 0;
        } completion:^(BOOL done) {
            [l removeFromSuperview];
        }];
    }];
}

- (void)showList {
    UIViewController *root = [LSHistoryEntry topViewController];
    if (!root) {
        LSLOG(@"找不到可用的 ViewController");
        return;
    }

    LSPlaceListController *vc = [LSPlaceListController new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];

    vc.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"关闭"
                                         style:UIBarButtonItemStyleDone
                                        target:self
                                        action:@selector(dismissPresented)];

    [root presentViewController:nav animated:YES completion:nil];
}

- (void)dismissPresented {
    UIWindow *win = [LSHistoryEntry keyWindow];
    [win.rootViewController dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - 插件入口

__attribute__((constructor))
static void LSHistoryInit(void) {
    LSLOG(@"插件已加载 v2.0（读原 App 收藏夹）");

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{

        UIWindow *win = [LSHistoryEntry keyWindow];
        if (!win) {
            LSLOG(@"找不到窗口，放弃挂载按钮");
            return;
        }

        LSFloatingButton *btn = [[LSFloatingButton alloc] init];
        [btn addTarget:[LSHistoryEntry shared]
                action:@selector(showList)
      forControlEvents:UIControlEventTouchUpInside];

        CGFloat bottomInset = 90;
        if (@available(iOS 11.0, *)) {
            bottomInset = win.safeAreaInsets.bottom + 90;
        }
        btn.center = CGPointMake(44, win.bounds.size.height - bottomInset);
        btn.autoresizingMask = UIViewAutoresizingFlexibleRightMargin |
                               UIViewAutoresizingFlexibleTopMargin;

        [win addSubview:btn];
        LSLOG(@"悬浮按钮已挂到窗口（左下角）");
    });
}
