//
//  LSProbe.m  （第二版：抓运行时对象状态）
//
//  目的变了：
//  前两版只 dump 类的方法列表，但我需要的是「运行时那个实例里存了什么」。
//  具体要查：
//    1. MMMainViewController / MMMapMenuView 的成员变量 —— 图标状态从哪来
//    2. LSUserDefaultsManager 的成员变量 —— 内存里那份 datas 在哪
//    3. GPSManager 的成员变量 —— 是否有 isFaking 之类的标记
//
//  重点：如果原 App 在内存里维护状态、落盘时覆盖 UserDefaults，
//  那我改 UserDefaults 就会被冲掉，必须改内存里那份。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <stdarg.h>

static NSMutableString *gLog = nil;

static void LSProbeAppend(NSString *fmt, ...) {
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
        if (s.length > 120) s = [[s substringToIndex:120] stringByAppendingString:@"…"];
        return [NSString stringWithFormat:@"\"%@\"", s];
    }
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    if ([v isKindOfClass:[NSArray class]]) {
        NSArray *a = v;
        NSMutableString *m = [NSMutableString stringWithFormat:@"<NSArray %lu>", (unsigned long)a.count];
        for (NSUInteger i = 0; i < MIN(a.count, (NSUInteger)3); i++) {
            [m appendFormat:@"\n          [%lu] %@", (unsigned long)i, LSDescribe(a[i])];
        }
        return m;
    }
    if ([v isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = v;
        NSMutableString *m = [NSMutableString stringWithFormat:@"<NSDictionary %lu>", (unsigned long)d.count];
        NSUInteger i = 0;
        for (id k in d) {
            if (i++ >= 6) break;
            [m appendFormat:@"\n          %@ = %@", k, LSDescribe(d[k])];
        }
        return m;
    }
    if ([v isKindOfClass:[NSData class]]) {
        return [NSString stringWithFormat:@"<NSData %lu B>", (unsigned long)[(NSData *)v length]];
    }
    return [v description];
}

/// dump 一个类的实例变量名 + 类型
static void LSDumpIvars(Class cls) {
    unsigned int n = 0;
    Ivar *ivars = class_copyIvarList(cls, &n);
    LSProbeAppend(@"  -- %@ 的成员变量 (%u) --", NSStringFromClass(cls), n);
    for (unsigned int i = 0; i < n; i++) {
        const char *name = ivar_getName(ivars[i]);
        const char *type = ivar_getTypeEncoding(ivars[i]);
        LSProbeAppend(@"     %s   %s", name ? name : "?", type ? type : "?");
    }
    free(ivars);
}

/// dump 一个存活对象的实例变量值
static void LSDumpObject(id obj, NSString *label) {
    if (!obj) return;
    Class cls = object_getClass(obj);
    LSProbeAppend(@"");
    LSProbeAppend(@"=== %@ (%@) ===", label, NSStringFromClass(cls));

    unsigned int n = 0;
    Ivar *ivars = class_copyIvarList(cls, &n);
    for (unsigned int i = 0; i < n; i++) {
        const char *name = ivar_getName(ivars[i]);
        const char *type = ivar_getTypeEncoding(ivars[i]);
        if (!name || !type) continue;

        // 只读对象类型（@），基本类型跳过
        if (type[0] != '@') {
            LSProbeAppend(@"   %s (%s) = <基本类型>", name, type);
            continue;
        }
        @try {
            id v = [obj valueForKey:[NSString stringWithUTF8String:name]];
            LSProbeAppend(@"   %s = %@", name, LSDescribe(v));
        } @catch (NSException *e) {
            LSProbeAppend(@"   %s = <读取失败>", name);
        }
    }
    free(ivars);
}

/// 递归找视图层级里指定类的实例
static void LSFindViews(UIView *root, NSMutableArray *out) {
    if (!root) return;
    [out addObject:root];
    for (UIView *sub in root.subviews) {
        LSFindViews(sub, out);
    }
}

@interface LSProbePanel : UIViewController
@property (nonatomic, strong) NSString *text;
@end

@implementation LSProbePanel

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UITextView *tv = [[UITextView alloc] initWithFrame:CGRectZero];
    tv.text = self.text;
    tv.editable = NO;
    tv.selectable = YES;
    tv.font = [UIFont fontWithName:@"Menlo" size:10]
        ?: [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];
    tv.textColor = [UIColor labelColor];
    tv.backgroundColor = [UIColor secondarySystemBackgroundColor];
    tv.translatesAutoresizingMaskIntoConstraints = NO;
    tv.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    tv.contentOffset = CGPointZero;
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
        [close.widthAnchor constraintEqualToConstant:88],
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
    NSString *fileName = [NSString stringWithFormat:@"lsprobe-%@.txt", [[NSDate date] description]];
    fileName = [[fileName stringByReplacingOccurrencesOfString:@":" withString:@"-"]
                stringByReplacingOccurrencesOfString:@" " withString:@"_"];
    NSString *path = [docDir stringByAppendingPathComponent:fileName];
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

static UIWindow *LSProbeWindow(void) {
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

__attribute__((constructor))
static void LSProbeInit(void) {
    LSProbeAppend(@"===== 探针 v2 已加载（运行时对象检查） =====");

    // 等界面完全起来
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{

        // ---------- 1. 找关键类 ----------
        NSArray *classNames = @[@"MMMainViewController", @"MMMapMenuView", @"MMMapView",
                                @"GPSManager", @"LSUserDefaultsManager", @"HomeVC"];
        LSProbeAppend(@"");
        LSProbeAppend(@"========== 1. 类是否存在 ==========");
        for (NSString *n in classNames) {
            Class c = NSClassFromString(n);
            LSProbeAppend(@"  %@: %@", n, c ? @"有" : @"无");
        }

        // ---------- 2. dump 关键类的成员变量 ----------
        LSProbeAppend(@"");
        LSProbeAppend(@"========== 2. 关键类的成员变量 ==========");
        for (NSString *n in @[@"MMMapMenuView", @"MMMainViewController",
                              @"GPSManager", @"LSUserDefaultsManager"]) {
            Class c = NSClassFromString(n);
            if (c) {
                LSProbeAppend(@"");
                LSDumpIvars(c);
            }
        }

        // ---------- 3. 找视图层级里的实例 ----------
        LSProbeAppend(@"");
        LSProbeAppend(@"========== 3. 视图层级 ==========");
        UIWindow *win = LSProbeWindow();
        NSMutableArray *views = [NSMutableArray array];
        LSFindViews(win, views);
        LSProbeAppend(@"视图总数: %lu", (unsigned long)views.count);

        for (UIView *v in views) {
            NSString *cn = NSStringFromClass([v class]);
            // 只打印非系统类
            if ([cn hasPrefix:@"UI"] || [cn hasPrefix:@"_UI"] ||
                [cn hasPrefix:@"MK"] || [cn hasPrefix:@"NS"]) continue;
            LSProbeAppend(@"  %@", cn);
        }

        // ---------- 4. dump 关键视图实例的值 ----------
        LSProbeAppend(@"");
        LSProbeAppend(@"========== 4. 关键实例的值 ==========");
        for (UIView *v in views) {
            NSString *cn = NSStringFromClass([v class]);
            if ([cn isEqualToString:@"MMMapMenuView"] ||
                [cn isEqualToString:@"MMMainView"] ||
                [cn isEqualToString:@"MMMapView"]) {
                LSDumpObject(v, [NSString stringWithFormat:@"视图 %@", cn]);
            }
        }

        // ---------- 5. 找 GPSManager 的实例 ----------
        LSProbeAppend(@"");
        LSProbeAppend(@"========== 5. GPSManager 单例探测 ==========");
        Class gps = NSClassFromString(@"GPSManager");
        if (gps) {
            for (NSString *selName in @[@"defaultManager", @"sharedManager",
                                        @"sharedInstance", @"shared"]) {
                SEL s = NSSelectorFromString(selName);
                BOOL has = [gps respondsToSelector:s];
                LSProbeAppend(@"  + %@: %@", selName, has ? @"有" : @"无");
                if (has) {
                    id inst = ((id(*)(id, SEL))objc_msgSend)(gps, s);
                    LSProbeAppend(@"      -> %@", inst ? NSStringFromClass([inst class]) : @"nil");
                    if (inst) LSDumpObject(inst, @"GPSManager 实例");
                }
            }
        }

        // ---------- 6. 当前 UserDefaults 里的关键值 ----------
        LSProbeAppend(@"");
        LSProbeAppend(@"========== 6. 当前 UserDefaults 状态 ==========");
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        LSProbeAppend(@"  USERDEFAULT_APP_LS_STATE_ISON = %@",
                      [ud objectForKey:@"USERDEFAULT_APP_LS_STATE_ISON"]);

        id datas = [ud objectForKey:@"datas"];
        if ([datas isKindOfClass:[NSArray class]]) {
            LSProbeAppend(@"  datas 条数: %lu", (unsigned long)[(NSArray *)datas count]);
            NSInteger faking1 = 0;
            for (id item in datas) {
                if ([item isKindOfClass:[NSDictionary class]]) {
                    if ([[item objectForKey:@"faking"] isEqual:@"1"]) faking1++;
                }
            }
            LSProbeAppend(@"  其中 faking=1 的: %ld 条", (long)faking1);
        }

        LSProbeAppend(@"");
        LSProbeAppend(@"===== 探针 v2 结束 =====");

        NSString *text = [gLog copy];
        NSString *docDir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                               NSUserDomainMask, YES).firstObject;
        [text writeToFile:[docDir stringByAppendingPathComponent:@"lsprobe.log"]
               atomically:YES encoding:NSUTF8StringEncoding error:nil];

        UIWindow *w = LSProbeWindow();
        UIViewController *top = w.rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;

        LSProbePanel *p = [LSProbePanel new];
        p.text = text;
        p.modalPresentationStyle = UIModalPresentationFullScreen;
        [top presentViewController:p animated:YES completion:nil];
    });
}
