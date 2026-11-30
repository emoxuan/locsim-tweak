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

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                      target:self
                                                      action:@selector(saveCurrent)];
}

/// 「保存当前位置」
///
/// 拿不到当前坐标时，让用户手填
- (void)saveCurrent {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"保存位置"
                                            message:@"填个名字和坐标，存下来以后一键切换"
                                     preferredStyle:UIAlertControllerStyleAlert];

    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"名称，比如「公司」";
        tf.text = [NSString stringWithFormat:@"位置 %lu",
                   (unsigned long)[[LSPlaceStore shared] allPlaces].count + 1];
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"纬度，如 31.2304";
        tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"经度，如 121.4737";
        tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    }];

    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        NSString *name = alert.textFields[0].text ?: @"未命名";
        double lat = [alert.textFields[1].text doubleValue];
        double lng = [alert.textFields[2].text doubleValue];

        if (fabs(lat) < 1e-9 && fabs(lng) < 1e-9) {
            LSLOG(@"坐标无效，忽略");
            return;
        }
        if (fabs(lat) > 90.0 || fabs(lng) > 180.0) {
            LSLOG(@"坐标超出范围，忽略");
            return;
        }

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

        CGFloat bottomInset = 90;
        if (@available(iOS 11.0, *)) {
            bottomInset = win.safeAreaInsets.bottom + 90;
        }
        btn.center = CGPointMake(win.bounds.size.width - 44,
                                 win.bounds.size.height - bottomInset);
        btn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                               UIViewAutoresizingFlexibleTopMargin;

        [win addSubview:btn];
        LSLOG(@"悬浮按钮已挂到窗口");
    });
}
