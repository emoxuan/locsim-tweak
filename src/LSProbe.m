//
//  LSProbe.m  （第三版：手动触发快照）
//
//  前两版的问题：
//  自动 3 秒弹面板，正好挡在用户操作之前，来不及「先用原功能、再用插件」。
//
//  改成：装一个小的悬浮按钮，点一次拍一张快照。
//  可以连续点多次，每次追加一段，最后一次性导出 ——
//  这样「原功能操作后」和「插件操作后」两份状态都在同一个文件里，直接对比。
//

#import "LSHistory.h"
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <stdarg.h>

static NSMutableString *gLog = nil;
static NSInteger gSnapshotCount = 0;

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

static NSString *LSDescribe(id v) {
    if (!v || v == [NSNull null]) return @"(null)";
    if ([v isKindOfClass:[NSString class]]) {
        NSString *s = v;
        if (s.length > 100) s = [[s substringToIndex:100] stringByAppendingString:@"…"];
        return [NSString stringWithFormat:@"\"%@\"", s];
    }
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    if ([v isKindOfClass:[NSArray class]]) {
        NSArray *a = v;
        NSMutableString *m = [NSMutableString stringWithFormat:@"<NSArray %lu>", (unsigned long)a.count];
        for (NSUInteger i = 0; i < MIN(a.count, (NSUInteger)2); i++) {
            [m appendFormat:@"\n            [%lu] %@", (unsigned long)i, LSDescribe(a[i])];
        }
        return m;
    }
    if ([v isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = v;
        NSMutableString *m = [NSMutableString stringWithFormat:@"<NSDictionary %lu>", (unsigned long)d.count];
        NSUInteger i = 0;
        for (id k in d) {
            if (i++ >= 8) break;
            [m appendFormat:@"\n            %@ = %@", k, LSDescribe(d[k])];
        }
        return m;
    }
    if ([v isKindOfClass:[NSData class]]) {
        return [NSString stringWithFormat:@"<NSData %lu B>", (unsigned long)[(NSData *)v length]];
    }
    return [v description];
}

static void LSDumpIvars(Class cls) {
    unsigned int n = 0;
    Ivar *ivars = class_copyIvarList(cls, &n);
    LSAppend(@"  [%@] 成员变量 %u 个：", NSStringFromClass(cls), n);
    for (unsigned int i = 0; i < n; i++) {
        const char *name = ivar_getName(ivars[i]);
        const char *type = ivar_getTypeEncoding(ivars[i]);
        LSAppend(@"     %s   %s", name ? name : "?", type ? type : "?");
    }
    free(ivars);
}

static void LSDumpObject(id obj, NSString *label) {
    if (!obj) return;
    Class cls = object_getClass(obj);
    LSAppend(@"");
    LSAppend(@"  === %@ (%@) ===", label, NSStringFromClass(cls));

    unsigned int n = 0;
    Ivar *ivars = class_copyIvarList(cls, &n);
    for (unsigned int i = 0; i < n; i++) {
        const char *name = ivar_getName(ivars[i]);
        const char *type = ivar_getTypeEncoding(ivars[i]);
        if (!name || !type) continue;

        if (type[0] != '@') {
            LSAppend(@"     %s (%s) = <基本类型>", name, type);
            continue;
        }
        @try {
            id v = [obj valueForKey:[NSString stringWithUTF8String:name]];
            LSAppend(@"     %s = %@", name, LSDescribe(v));
        } @catch (NSException *e) {
            LSAppend(@"     %s = <读取失败>", name);
        }
    }
    free(ivars);
}

static void LSFindViews(UIView *root, NSMutableArray *out) {
    if (!root) return;
    [out addObject:root];
    for (UIView *sub in root.subviews) {
        LSFindViews(sub, out);
    }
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

#pragma mark - 采集

/// 拍一张快照，追加到 gLog
static void LSCapture(NSString *note) {
    gSnapshotCount++;

    LSAppend(@"");
    LSAppend(@"###############################################");
    LSAppend(@"### 快照 %ld   —— %@", (long)gSnapshotCount, note ?: @"");
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"HH:mm:ss";
    LSAppend(@"### 时间 %@", [f stringFromDate:[NSDate date]]);
    LSAppend(@"###############################################");

    // 1. 关键类是否存在
    LSAppend(@"");
    LSAppend(@"[1] 关键类");
    for (NSString *n in @[@"MMMapMenuView", @"MMMainViewController", @"MMMapView",
                          @"GPSManager", @"LSUserDefaultsManager", @"HomeVC", @"MMMainView"]) {
        Class c = NSClassFromString(n);
        LSAppend(@"    %@: %@", n, c ? @"有" : @"无");
    }

    // 2. 成员变量表
    LSAppend(@"");
    LSAppend(@"[2] 成员变量");
    for (NSString *n in @[@"MMMapMenuView", @"GPSManager", @"LSUserDefaultsManager"]) {
        Class c = NSClassFromString(n);
        if (c) LSDumpIvars(c);
    }

    // 3. 视图层级里的自定义类
    LSAppend(@"");
    LSAppend(@"[3] 视图层级（只看非系统类）");
    UIWindow *win = LSKeyWindow();
    NSMutableArray *views = [NSMutableArray array];
    LSFindViews(win, views);
    LSAppend(@"    视图总数: %lu", (unsigned long)views.count);

    NSMutableArray *custom = [NSMutableArray array];
    for (UIView *v in views) {
        NSString *cn = NSStringFromClass([v class]);
        if ([cn hasPrefix:@"UI"] || [cn hasPrefix:@"_UI"] ||
            [cn hasPrefix:@"MK"] || [cn hasPrefix:@"NS"] ||
            [cn hasPrefix:@"CAM"] || [cn hasPrefix:@"WK"]) continue;
        LSAppend(@"    %@", cn);
        [custom addObject:v];
    }

    // 4. 关键视图的实际取值
    LSAppend(@"");
    LSAppend(@"[4] 关键视图的实例值");
    for (UIView *v in custom) {
        NSString *cn = NSStringFromClass([v class]);
        if ([cn isEqualToString:@"MMMapMenuView"] ||
            [cn isEqualToString:@"MMMainView"]) {
            LSDumpObject(v, cn);
        }
    }

    // 5. GPSManager 实例
    LSAppend(@"");
    LSAppend(@"[5] GPSManager");
    Class gps = NSClassFromString(@"GPSManager");
    if (gps) {
        BOOL found = NO;
        for (NSString *selName in @[@"defaultManager", @"sharedManager",
                                    @"sharedInstance", @"shared"]) {
            SEL s = NSSelectorFromString(selName);
            if (![gps respondsToSelector:s]) {
                LSAppend(@"    + %@: 无", selName);
                continue;
            }
            LSAppend(@"    + %@: 有", selName);
            id inst = ((id(*)(id, SEL))objc_msgSend)(gps, s);
            if (inst) {
                LSDumpObject(inst, @"GPSManager 实例");
                found = YES;
            }
        }
        if (!found) LSAppend(@"    没有单例方法返回实例");
    } else {
        LSAppend(@"    类不存在");
    }

    // 6. UserDefaults 现状（最关键）
    LSAppend(@"");
    LSAppend(@"[6] UserDefaults 现状");
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    LSAppend(@"    USERDEFAULT_APP_LS_STATE_ISON = %@",
             [ud objectForKey:@"USERDEFAULT_APP_LS_STATE_ISON"]);

    id datas = [ud objectForKey:@"datas"];
    if ([datas isKindOfClass:[NSArray class]]) {
        NSArray *arr = datas;
        LSAppend(@"    datas 条数: %lu", (unsigned long)arr.count);

        NSInteger f1 = 0;
        NSMutableArray *fakingNames = [NSMutableArray array];
        for (id item in arr) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *d = item;
            if ([[d objectForKey:@"faking"] description].length &&
                [[d objectForKey:@"faking"] isEqual:@"1"]) {
                f1++;
                NSString *rm = [d objectForKey:@"remark"] ?: @"(无备注)";
                [fakingNames addObject:rm];
            }
        }
        LSAppend(@"    faking=1 的条数: %ld", (long)f1);
        for (NSString *n in fakingNames) {
            LSAppend(@"       -> %@", n);
        }
    } else {
        LSAppend(@"    datas 类型异常: %@", datas ? NSStringFromClass([datas class]) : @"nil");
    }

    // 7. 所有含 faking / state / LS 的 UserDefaults 键（找漏掉的开关）
    LSAppend(@"");
    LSAppend(@"[7] 其它可能相关的 UserDefaults 键");
    NSDictionary *all = [ud dictionaryRepresentation];
    for (NSString *k in [[all allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *lower = [k lowercaseString];
        if ([lower containsString:@"ls"] || [lower containsString:@"fake"] ||
            [lower containsString:@"simul"] || [lower containsString:@"state"] ||
            [lower containsString:@"gps"] || [lower containsString:@"location"]) {
            LSAppend(@"    %@ = %@", k, LSDescribe(all[k]));
        }
    }

    LSAppend(@"");
    LSAppend(@"[快照 %ld 结束]", (long)gSnapshotCount);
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

#pragma mark - 触发按钮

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

/// 点一次：拍快照 + 弹面板
- (void)capture {
    LSCapture(@"手动触发");
    dispatch_async(dispatch_get_main_queue(), ^{
        [self showPanel];
    });
}

- (void)showPanel {
    UIViewController *top = [self topVC];
    if (!top) return;

    LSPanel *p = [LSPanel new];
    p.text = [gLog copy];
    p.modalPresentationStyle = UIModalPresentationFullScreen;
    [top presentViewController:p animated:YES completion:nil];
}

/// 探针版也要能切位置，否则没法对比「原功能」和「插件」的差别
///
/// 用 action sheet 而不是 table，代码量小，够用。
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
        NSString *title = [NSString stringWithFormat:@"%@  (%@)", p.name, [p coordinateText]];
        [sheet addAction:[UIAlertAction actionWithTitle:title
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
            BOOL ok = [[LSLocationDriver shared] applyLatitude:p.latitude
                                                     longitude:p.longitude
                                                        remark:p.name];
            NSString *msg = ok ? [NSString stringWithFormat:@"已切到 %@", p.name]
                               : @"切换失败";
            UIAlertController *t =
                [UIAlertController alertControllerWithTitle:nil
                                                    message:msg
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
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];

    // iPad 需要锚点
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
    NSLog(@"[LSProbe] 探针 v4 已加载（定位 + 快照，都在左侧）");

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIWindow *win = LSKeyWindow();
        if (!win) {
            NSLog(@"[LSProbe] 找不到窗口");
            return;
        }

        // 两个按钮都放左侧，避开右下角原 App 的定位按钮
        CGFloat bottom = 90;
        if (@available(iOS 11.0, *)) {
            bottom = win.safeAreaInsets.bottom + 90;
        }

        // 蓝色书签：选择位置（和正式版一致）
        UIButton *place = [UIButton buttonWithType:UIButtonTypeSystem];
        place.frame = CGRectMake(0, 0, 54, 54);
        place.backgroundColor = [UIColor colorWithRed:0.11 green:0.44 blue:0.86 alpha:0.92];
        place.layer.cornerRadius = 27;
        place.layer.shadowColor = [UIColor blackColor].CGColor;
        place.layer.shadowOpacity = 0.28;
        place.layer.shadowRadius = 8;
        if (@available(iOS 13.0, *)) {
            [place setImage:[UIImage systemImageNamed:@"bookmark.fill"] forState:UIControlStateNormal];
            place.tintColor = [UIColor whiteColor];
        } else {
            [place setTitle:@"位置" forState:UIControlStateNormal];
            [place setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        }
        [place addTarget:[LSTrigger shared]
                  action:@selector(showPlaces)
        forControlEvents:UIControlEventTouchUpInside];
        place.center = CGPointMake(44, win.bounds.size.height - bottom);
        place.autoresizingMask = UIViewAutoresizingFlexibleRightMargin |
                                 UIViewAutoresizingFlexibleTopMargin;
        [win addSubview:place];

        // 红色相机：拍快照，放在书签正上方
        UIButton *snap = [UIButton buttonWithType:UIButtonTypeSystem];
        snap.frame = CGRectMake(0, 0, 54, 54);
        snap.backgroundColor = [UIColor colorWithRed:0.90 green:0.30 blue:0.20 alpha:0.92];
        snap.layer.cornerRadius = 27;
        snap.layer.shadowColor = [UIColor blackColor].CGColor;
        snap.layer.shadowOpacity = 0.28;
        snap.layer.shadowRadius = 8;
        if (@available(iOS 13.0, *)) {
            [snap setImage:[UIImage systemImageNamed:@"camera.fill"] forState:UIControlStateNormal];
            snap.tintColor = [UIColor whiteColor];
        } else {
            [snap setTitle:@"快照" forState:UIControlStateNormal];
            [snap setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        }
        [snap addTarget:[LSTrigger shared]
                 action:@selector(capture)
       forControlEvents:UIControlEventTouchUpInside];
        snap.center = CGPointMake(44, win.bounds.size.height - bottom - 66);
        snap.autoresizingMask = UIViewAutoresizingFlexibleRightMargin |
                                UIViewAutoresizingFlexibleTopMargin;
        [win addSubview:snap];

        NSLog(@"[LSProbe] 两个按钮已挂到左侧（书签=定位，相机=快照）");
    });
}
