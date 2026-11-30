//
//  LSProbe.m  （第五版：抓通知名）
//
//  用户反馈：用插件切位置时图标不变，但重启 App 后图标就亮了。
//
//  这说明：
//    - UserDefaults 写对了（重启后能读到）
//    - 缺的是「通知界面刷新」这一步
//
//  前几版我猜的通知名 "LSStateChanged" 是错的。
//  这版直接 hook NSNotificationCenter 的 addObserver / postNotificationName，
//  把原 App 实际用到的通知名全抓出来，不用猜。
//

#import "LSHistory.h"
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <stdarg.h>

static NSMutableString *gLog = nil;
static NSMutableArray<NSString *> *gRegistered = nil;   // 注册过的通知名
static NSMutableArray<NSString *> *gPosted = nil;       // 发出过的通知名

static void LSAppend(NSString *fmt, ...) {
    if (!gLog) gLog = [NSMutableString string];
    va_list ap;
    va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    [gLog appendString:s];
    [gLog appendString:@"\n"];
    NSLog(@"[LSProbe] %@", s);
}

#pragma mark - Hook 通知中心

typedef void (*AddObserverIMP)(id, SEL, id, SEL, NSString *, id);
typedef void (*PostNotifIMP)(id, SEL, NSString *, id);

static AddObserverIMP gOrigAddObserver = NULL;
static PostNotifIMP gOrigPostNotif = NULL;

/// 替换 -[NSNotificationCenter addObserver:selector:name:object:]
static void LSAddObserverHooked(id self, SEL _cmd, id observer, SEL sel,
                                NSString *name, id object) {
    if (name) {
        NSString *cls = NSStringFromClass([observer class]);
        NSString *selStr = NSStringFromSelector(sel);
        NSString *line = [NSString stringWithFormat:@"注册 %@  [%@ %@]",
                          name, cls, selStr];
        if (!gRegistered) gRegistered = [NSMutableArray array];
        if (![gRegistered containsObject:line]) [gRegistered addObject:line];
        NSLog(@"[LSProbe] %@", line);
    }
    if (gOrigAddObserver) {
        gOrigAddObserver(self, _cmd, observer, sel, name, object);
    }
}

/// 替换 -[NSNotificationCenter postNotificationName:object:]
static void LSPostNotifHooked(id self, SEL _cmd, NSString *name, id object) {
    if (name) {
        NSString *line = [NSString stringWithFormat:@"发出 %@", name];
        if (!gPosted) gPosted = [NSMutableArray array];
        if (![gPosted containsObject:line]) [gPosted addObject:line];
        NSLog(@"[LSProbe] %@", line);
    }
    if (gOrigPostNotif) {
        gOrigPostNotif(self, _cmd, name, object);
    }
}

static void LSInstallHooks(void) {
    // NSNotificationCenter 是类簇，defaultCenter 可能返回私有子类实例。
    // 只 hook 父类可能漏掉（如果子类自己重写了该方法），
    // 所以对父类和实际实例的类各 hook 一次，原始实现分别保存。
    //
    // 注意：每个类必须保存自己的原始 IMP，
    // 否则第二次 hook 会把「已替换的函数」当成原始实现，导致递归死循环。

    Class nc = NSClassFromString(@"NSNotificationCenter");
    Class actual = object_getClass([NSNotificationCenter defaultCenter]);

    Class list[4] = { nc, actual, Nil, Nil };
    NSUInteger count = 0;
    for (int i = 0; i < 2; i++) {
        Class c = list[i];
        if (!c) continue;
        BOOL dup = NO;
        for (NSUInteger j = 0; j < count; j++) {
            if (list[j] == c) { dup = YES; break; }
        }
        if (!dup) list[count++] = c;
    }

    SEL addSel = NSSelectorFromString(@"addObserver:selector:name:object:");
    SEL postSel = NSSelectorFromString(@"postNotificationName:object:");

    for (NSUInteger i = 0; i < count; i++) {
        Class c = list[i];
        NSString *cn = NSStringFromClass(c);

        Method addM = class_getInstanceMethod(c, addSel);
        if (addM) {
            // 只在该类「自己声明」了实现时才替换，避免重复换同一份
            if (!gOrigAddObserver) {
                gOrigAddObserver = (AddObserverIMP)method_getImplementation(addM);
                method_setImplementation(addM, (IMP)LSAddObserverHooked);
                NSLog(@"[LSProbe] hook addObserver @ %@", cn);
            }
        }

        Method postM = class_getInstanceMethod(c, postSel);
        if (postM) {
            if (!gOrigPostNotif) {
                gOrigPostNotif = (PostNotifIMP)method_getImplementation(postM);
                method_setImplementation(postM, (IMP)LSPostNotifHooked);
                NSLog(@"[LSProbe] hook postNotificationName @ %@", cn);
            }
        }
    }
}

#pragma mark - 描述

static NSString *LSDescribe(id v) {
    if (!v || v == [NSNull null]) return @"(null)";
    if ([v isKindOfClass:[NSString class]]) {
        NSString *s = v;
        if (s.length > 100) s = [[s substringToIndex:100] stringByAppendingString:@"…"];
        return [NSString stringWithFormat:@"\"%@\"", s];
    }
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    if ([v isKindOfClass:[NSArray class]]) {
        return [NSString stringWithFormat:@"<NSArray %lu>", (unsigned long)[(NSArray *)v count]];
    }
    if ([v isKindOfClass:[NSDictionary class]]) {
        return [NSString stringWithFormat:@"<NSDictionary %lu>", (unsigned long)[(NSDictionary *)v count]];
    }
    if ([v isKindOfClass:[NSData class]]) {
        return [NSString stringWithFormat:@"<NSData %lu B>", (unsigned long)[(NSData *)v length]];
    }
    return [v description];
}

static UIWindow *LSKeyWindow(void) {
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

#pragma mark - 快照

static void LSCapture(NSString *note) {
    LSAppend(@"");
    LSAppend(@"################ 快照：%@ （%@）################",
             note ?: @"", [NSDate date]);

    // 1. 通知相关（这版重点）
    LSAppend(@"");
    LSAppend(@"[1] 已注册的通知（含观察者类与方法）");
    if (gRegistered.count == 0) {
        LSAppend(@"    (还没抓到注册)");
    } else {
        for (NSString *l in gRegistered) LSAppend(@"    %@", l);
    }

    LSAppend(@"");
    LSAppend(@"[2] 已发出的通知");
    if (gPosted.count == 0) {
        LSAppend(@"    (还没抓到发出)");
    } else {
        for (NSString *l in gPosted) LSAppend(@"    %@", l);
    }

    // 3. UserDefaults 关键值
    LSAppend(@"");
    LSAppend(@"[3] UserDefaults");
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    LSAppend(@"    LS_STATE_ISON = %@", [ud objectForKey:@"USERDEFAULT_APP_LS_STATE_ISON"]);

    id datas = [ud objectForKey:@"datas"];
    if ([datas isKindOfClass:[NSArray class]]) {
        NSArray *arr = datas;
        NSInteger f1 = 0;
        NSMutableArray *names = [NSMutableArray array];
        for (id it in arr) {
            if (![it isKindOfClass:[NSDictionary class]]) continue;
            if ([[it objectForKey:@"faking"] isEqual:@"1"]) {
                f1++;
                [names addObject:[it objectForKey:@"remark"] ?: @"(无)"];
            }
        }
        LSAppend(@"    datas=%lu 条  faking=1 的 %ld 条", (unsigned long)arr.count, (long)f1);
        for (NSString *n in names) LSAppend(@"       -> %@", n);
    }

    // 4. 视图上的图标状态（找 MMMapMenuView 及其子视图）
    LSAppend(@"");
    LSAppend(@"[4] 界面状态");
    UIWindow *win = LSKeyWindow();
    NSMutableArray *stack = [NSMutableArray arrayWithObject:win ?: (id)[NSNull null]];
    NSMutableArray *found = [NSMutableArray array];
    while (stack.count) {
        id o = stack.lastObject;
        [stack removeLastObject];
        if (o == [NSNull null]) continue;
        NSString *cn = NSStringFromClass([o class]);
        if ([cn isEqualToString:@"MMMapMenuView"] ||
            [cn isEqualToString:@"MMMapView"] ||
            [cn containsString:@"MenuView"]) {
            [found addObject:o];
        }
        if ([o isKindOfClass:[UIView class]]) {
            for (UIView *s in [(UIView *)o subviews]) [stack addObject:s];
        }
    }
    for (UIView *v in found) {
        LSAppend(@"    %@", NSStringFromClass([v class]));
        unsigned int n = 0;
        Ivar *iv = class_copyIvarList([v class], &n);
        for (unsigned int i = 0; i < n; i++) {
            const char *nm = ivar_getName(iv[i]);
            const char *tp = ivar_getTypeEncoding(iv[i]);
            if (tp && tp[0] == '@') {
                @try {
                    id val = [v valueForKey:[NSString stringWithUTF8String:nm]];
                    LSAppend(@"       %s = %@", nm, LSDescribe(val));
                } @catch (NSException *e) {}
            }
        }
        free(iv);
    }

    LSAppend(@"");
    LSAppend(@"################ 快照结束 ################");
}

#pragma mark - 面板

@interface LSPanel : UIViewController
@property (nonatomic, strong) NSString *text;
@end

@implementation LSPanel

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UITextView *tv = [UITextView new];
    tv.text = self.text;
    tv.editable = NO;
    tv.selectable = YES;
    tv.font = [UIFont fontWithName:@"Menlo" size:10]
        ?: [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];
    tv.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    tv.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:tv];

    UIButton *export = [UIButton buttonWithType:UIButtonTypeSystem];
    [export setTitle:@"导出文件" forState:UIControlStateNormal];
    export.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    export.backgroundColor = [UIColor systemGreenColor];
    [export setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    export.layer.cornerRadius = 10;
    export.translatesAutoresizingMaskIntoConstraints = NO;
    [export addTarget:self action:@selector(exportFile) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:export];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    close.backgroundColor = [UIColor secondarySystemBackgroundColor];
    [close setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    close.layer.cornerRadius = 10;
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close addTarget:self action:@selector(dismissSelf) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:close];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [close.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        [close.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [close.widthAnchor constraintEqualToConstant:80],
        [close.heightAnchor constraintEqualToConstant:46],
        [export.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        [export.leadingAnchor constraintEqualToAnchor:close.trailingAnchor constant:10],
        [export.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [export.heightAnchor constraintEqualToConstant:46],
        [tv.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [tv.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [tv.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [tv.bottomAnchor constraintEqualToAnchor:export.topAnchor constant:-10],
    ]];
}

- (void)exportFile {
    NSString *text = self.text ?: @"";
    NSString *docDir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                           NSUserDomainMask, YES).firstObject;
    NSString *fn = [NSString stringWithFormat:@"lsprobe-%@.txt", [[NSDate date] description]];
    fn = [[fn stringByReplacingOccurrencesOfString:@":" withString:@"-"]
          stringByReplacingOccurrencesOfString:@" " withString:@"_"];
    NSString *path = [docDir stringByAppendingPathComponent:fn];
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];

    NSURL *url = [NSURL fileURLWithPath:path];
    UIActivityViewController *av =
        [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    if (av.popoverPresentationController) {
        av.popoverPresentationController.sourceView = self.view;
        av.popoverPresentationController.sourceRect =
            CGRectMake(self.view.bounds.size.width / 2, self.view.bounds.size.height - 60, 1, 1);
    }
    [self presentViewController:av animated:YES completion:nil];
}

- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - 触发

@interface LSTrigger : NSObject
+ (instancetype)shared;
- (void)capture;
- (void)showPanel;
- (void)showPlaces;
@end

@implementation LSTrigger

+ (instancetype)shared {
    static LSTrigger *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [LSTrigger new]; });
    return s;
}

- (UIViewController *)topVC {
    UIViewController *vc = LSKeyWindow().rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if ([vc isKindOfClass:[UINavigationController class]]) {
        vc = ((UINavigationController *)vc).visibleViewController;
    } else if ([vc isKindOfClass:[UITabBarController class]]) {
        vc = ((UITabBarController *)vc).selectedViewController;
    }
    return vc;
}

- (void)capture {
    LSCapture(@"手动");
    dispatch_async(dispatch_get_main_queue(), ^{ [self showPanel]; });
}

- (void)showPanel {
    UIViewController *top = [self topVC];
    if (!top) return;
    LSPanel *p = [LSPanel new];
    p.text = [gLog copy];
    p.modalPresentationStyle = UIModalPresentationFullScreen;
    [top presentViewController:p animated:YES completion:nil];
}

- (void)showPlaces {
    [[LSAppPlaces shared] reload];
    NSArray<LSPlace *> *places = [[LSAppPlaces shared] namedPlaces];
    UIViewController *top = [self topVC];
    if (!top) return;

    if (places.count == 0) {
        UIAlertController *a =
            [UIAlertController alertControllerWithTitle:@"没有可用位置"
                                                message:@"原 App 里没有带备注的记录"
                                         preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [top presentViewController:a animated:YES completion:nil];
        return;
    }

    UIAlertController *sheet =
        [UIAlertController alertControllerWithTitle:@"选择位置"
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleActionSheet];
    for (LSPlace *p in places) {
        [sheet addAction:[UIAlertAction actionWithTitle:
                          [NSString stringWithFormat:@"%@  (%@)", p.name, [p coordinateText]]
                                                 style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *a) {
            BOOL ok = [[LSLocationDriver shared] applyLatitude:p.latitude
                                                     longitude:p.longitude
                                                        remark:p.name];
            NSString *msg = ok ? [NSString stringWithFormat:@"已切到 %@", p.name] : @"切换失败";
            UIAlertController *t =
                [UIAlertController alertControllerWithTitle:nil message:msg
                                             preferredStyle:UIAlertControllerStyleAlert];
            [top presentViewController:t animated:YES completion:^{
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    [t dismissViewControllerAnimated:YES completion:nil];
                });
            }];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = top.view;
        sheet.popoverPresentationController.sourceRect =
            CGRectMake(44, top.view.bounds.size.height - 90, 1, 1);
    }
    [top presentViewController:sheet animated:YES completion:nil];
}

@end

#pragma mark - 入口

__attribute__((constructor))
static void LSProbeInit(void) {
    NSLog(@"[LSProbe] v5 已加载（抓通知名）");

    // 尽早 hook，才能抓到启动时的注册
    LSInstallHooks();

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIWindow *win = LSKeyWindow();
        if (!win) return;

        CGFloat bottom = 90;
        if (@available(iOS 11.0, *)) {
            bottom = win.safeAreaInsets.bottom + 90;
        }

        // 蓝色书签：切位置
        UIButton *place = [UIButton buttonWithType:UIButtonTypeSystem];
        place.frame = CGRectMake(0, 0, 54, 54);
        place.backgroundColor = [UIColor colorWithRed:0.11 green:0.44 blue:0.86 alpha:0.92];
        place.layer.cornerRadius = 27;
        if (@available(iOS 13.0, *)) {
            [place setImage:[UIImage systemImageNamed:@"bookmark.fill"] forState:UIControlStateNormal];
            place.tintColor = [UIColor whiteColor];
        }
        [place addTarget:[LSTrigger shared] action:@selector(showPlaces)
        forControlEvents:UIControlEventTouchUpInside];
        place.center = CGPointMake(44, win.bounds.size.height - bottom);
        place.autoresizingMask = UIViewAutoresizingFlexibleRightMargin |
                                 UIViewAutoresizingFlexibleTopMargin;
        [win addSubview:place];

        // 红色相机：拍快照
        UIButton *snap = [UIButton buttonWithType:UIButtonTypeSystem];
        snap.frame = CGRectMake(0, 0, 54, 54);
        snap.backgroundColor = [UIColor colorWithRed:0.90 green:0.30 blue:0.20 alpha:0.92];
        snap.layer.cornerRadius = 27;
        if (@available(iOS 13.0, *)) {
            [snap setImage:[UIImage systemImageNamed:@"camera.fill"] forState:UIControlStateNormal];
            snap.tintColor = [UIColor whiteColor];
        }
        [snap addTarget:[LSTrigger shared] action:@selector(capture)
       forControlEvents:UIControlEventTouchUpInside];
        snap.center = CGPointMake(44, win.bounds.size.height - bottom - 66);
        snap.autoresizingMask = UIViewAutoresizingFlexibleRightMargin |
                                UIViewAutoresizingFlexibleTopMargin;
        [win addSubview:snap];

        NSLog(@"[LSProbe] 按钮已就位");
    });
}
