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

/// 挂在主界面右下角的圆形按钮
///
/// 之所以用 UIWindow 而不是往某个 ViewController 的 view 上加：
/// 这个 App 的界面层级我没法在 Windows 上验证，
/// 挂 window 层最不容易被它自己的布局冲掉。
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

@interface LSPlaceListController : UITableViewController
@end

@implementation LSPlaceListController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"我的位置";
    self.tableView.rowHeight = 62;

    UIBarButtonItem *add =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                      target:self
                                                      action:@selector(saveCurrent)];

    // 切换失败时，这里能看到 CLSimulationManager 的真实方法签名。
    // 和 + 并排放右侧，左边留给「关闭」。
    UIBarButtonItem *diag =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCompose
                                                      target:self
                                                      action:@selector(showDiagnostics)];
    self.navigationItem.rightBarButtonItems = @[diag, add];
}

- (void)showDiagnostics {
    NSString *text = [[LSLocationDriver shared] diagnostics];
    if (text.length == 0) text = @"没有可用的诊断信息";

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

    [self.navigationController pushViewController:vc animated:YES];
}

/// 「保存位置」
///
/// 手填经纬度对普通用户不友好——大部分人不知道自己的坐标。
/// 改成先在地图上选点，选完再让用户起名字。
- (void)saveCurrent {
    LSMapPickerController *picker = [LSMapPickerController new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];

    picker.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"取消"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(dismissPicker)];

    __weak typeof(self) weakSelf = self;
    __weak typeof(nav) weakNav = nav;

    picker.onPick = ^(double lat, double lng) {
        // 地图选完自动收起地图，改问名字
        [weakNav dismissViewControllerAnimated:YES completion:^{
            __strong typeof(weakSelf) self = weakSelf;
            [self askNameForLatitude:lat longitude:lng];
        }];
    };

    [self presentViewController:nav animated:YES completion:nil];
}

- (void)dismissPicker {
    [self dismissViewControllerAnimated:YES completion:nil];
}

/// 坐标拿到了，只剩起名字
///
/// 先反查地址，把「城市+街道」作为默认名字填进去，
/// 用户不改也能看懂这是哪儿。
- (void)askNameForLatitude:(double)lat longitude:(double)lng {
    NSString *fallback = [NSString stringWithFormat:@"位置 %lu",
                          (unsigned long)[[LSPlaceStore shared] allPlaces].count + 1];

    CLLocation *loc = [[CLLocation alloc] initWithLatitude:lat longitude:lng];
    CLGeocoder *geo = [CLGeocoder new];

    [geo reverseGeocodeLocation:loc completionHandler:^(NSArray<CLPlacemark *> *marks, NSError *err) {
        NSString *suggested = fallback;

        CLPlacemark *pm = marks.firstObject;
        if (pm) {
            NSMutableArray<NSString *> *parts = [NSMutableArray array];
            // 优先用中文地名
            NSString *area = pm.locality ?: pm.subAdministrativeArea ?: pm.administrativeArea;
            if (area.length) [parts addObject:area];
            if (pm.subLocality.length) [parts addObject:pm.subLocality];
            if (pm.name.length && ![parts containsObject:pm.name]) {
                // name 往往是「街道门牌」，太长就截断
                NSString *n = pm.name;
                if (n.length > 18) n = [n substringToIndex:18];
                [parts addObject:n];
            }
            if (parts.count) suggested = [parts componentsJoinedByString:@" "];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentNameAlertWithSuggestion:suggested
                                            fallback:fallback
                                                  lat:lat
                                                  lng:lng];
        });
    }];
}

- (void)presentNameAlertWithSuggestion:(NSString *)suggested
                                  fallback:(NSString *)fallback
                                        lat:(double)lat
                                        lng:(double)lng {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"给这个位置起个名字"
                                            message:[NSString stringWithFormat:@"%.6f, %.6f", lat, lng]
                                     preferredStyle:UIAlertControllerStyleAlert];

    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"比如「公司」「家」";
        tf.text = suggested.length ? suggested : fallback;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];

    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        NSString *name = alert.textFields[0].text ?: fallback;
        if (name.length == 0) name = fallback;

        [[LSPlaceStore shared] addPlace:[LSPlace placeWithName:name
                                                      latitude:lat
                                                     longitude:lng]];
        [self.tableView reloadData];
    }]];

    [self presentViewController:alert animated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return [[LSPlaceStore shared] allPlaces].count;
}

/// 空列表时给个引导，不然用户不知道怎么办
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if ([[LSPlaceStore shared] allPlaces].count == 0) {
        return @"还没有保存的位置。点右上角 + 在地图上选一个位置存下来。";
    }
    return @"点某一行直接切换过去；左滑可以改名或删除。";
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"place";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:cid];
    }

    NSArray<LSPlace *> *places = [[LSPlaceStore shared] allPlaces];
    if (ip.row < (NSInteger)places.count) {
        LSPlace *p = places[ip.row];
        cell.textLabel.text = p.name;
        cell.detailTextLabel.text = [p coordinateText];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];

    NSArray<LSPlace *> *places = [[LSPlaceStore shared] allPlaces];
    if (ip.row >= (NSInteger)places.count) return;

    LSPlace *p = places[ip.row];
    BOOL ok = [[LSLocationDriver shared] applyLatitude:p.latitude longitude:p.longitude];

    if (ok) {
        NSString *msg = [NSString stringWithFormat:@"已切到 %@", p.name];
        [self dismissViewControllerAnimated:YES completion:^{
            [LSHistoryEntry toastInKeyWindow:msg];
        }];
    } else {
        [LSHistoryEntry toastInKeyWindow:@"切换失败，详见日志"];
    }
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {

    NSArray<LSPlace *> *places = [[LSPlaceStore shared] allPlaces];
    if (ip.row >= (NSInteger)places.count) return nil;
    LSPlace *p = places[ip.row];

    __weak typeof(self) weakSelf = self;

    UIContextualAction *del =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                title:@"删除"
                                              handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        __strong typeof(weakSelf) self = weakSelf;
        [[LSPlaceStore shared] removePlaceAtIndex:ip.row];
        [self.tableView reloadData];
        done(YES);
    }];

    UIContextualAction *rename =
        [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                title:@"改名"
                                              handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        __strong typeof(weakSelf) self = weakSelf;
        UIAlertController *al =
            [UIAlertController alertControllerWithTitle:@"改名字"
                                                message:nil
                                         preferredStyle:UIAlertControllerStyleAlert];
        [al addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = p.name; }];
        [al addAction:[UIAlertAction actionWithTitle:@"取消"
                                               style:UIAlertActionStyleCancel
                                             handler:nil]];
        [al addAction:[UIAlertAction actionWithTitle:@"保存"
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *x) {
            [[LSPlaceStore shared] renamePlaceAtIndex:ip.row
                                                   to:al.textFields[0].text ?: p.name];
            [self.tableView reloadData];
        }]];
        [self presentViewController:al animated:YES completion:nil];
        done(YES);
    }];

    rename.backgroundColor = [UIColor systemBlueColor];
    return [UISwipeActionsConfiguration configurationWithActions:@[del, rename]];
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
    UIViewController *root = [LSHistoryEntry topViewController];
    [root dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - 插件入口

/// TrollFools 注入的 dylib 在 App 启动时由 dyld 加载，
/// __attribute__((constructor)) 是最可靠的入口点。
__attribute__((constructor))
static void LSHistoryInit(void) {
    LSLOG(@"插件已加载 v1.0");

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

        // 放左下角。原 App 右下角有「重置当前位置」按钮，
        // 放右边会挡住它。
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
