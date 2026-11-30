//
//  LSProbe.m
//  探针版：把探测结果直接显示在屏幕上
//
//  为什么不用 Console.app：
//  开发机是 Windows，没有 Mac 的 Console，也没有 Xcode 的 Devices 窗口。
//  所以改成「启动后 2 秒弹一个全屏文本面板」，截图就能看，
//  同时把同样的内容写一份到沙盒文件，万一界面弹不出来还有兜底。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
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

/// 把日志写到沙盒，防止界面弹不出来时看不到
static void LSProbeFlush(NSString *text) {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                        NSUserDomainMask, YES).firstObject;
    if (!dir) return;
    NSString *path = [dir stringByAppendingPathComponent:@"lsprobe.log"];
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSLog(@"[LSProbe] 日志已写入 %@", path);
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
    tv.font = [UIFont fontWithName:@"Menlo" size:11] ?: [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    tv.textColor = [UIColor labelColor];
    tv.backgroundColor = [UIColor secondarySystemBackgroundColor];
    tv.translatesAutoresizingMaskIntoConstraints = NO;
    tv.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    [self.view addSubview:tv];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭（探针正常，可以换正式版了）" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    close.backgroundColor = [UIColor systemBlueColor];
    [close setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    close.layer.cornerRadius = 10;
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close addTarget:self action:@selector(dismissSelf) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:close];

    UILabel *title = [UILabel new];
    title.text = @"LSProbe 探针结果";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:title];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [title.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [title.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [title.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],

        [close.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        [close.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [close.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [close.heightAnchor constraintEqualToConstant:48],

        [tv.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:10],
        [tv.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [tv.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [tv.bottomAnchor constraintEqualToAnchor:close.topAnchor constant:-10],
    ]];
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

static UIViewController *LSProbeTop(void) {
    UIViewController *vc = LSProbeWindow().rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if ([vc isKindOfClass:[UINavigationController class]]) {
        vc = ((UINavigationController *)vc).visibleViewController;
    } else if ([vc isKindOfClass:[UITabBarController class]]) {
        vc = ((UITabBarController *)vc).selectedViewController;
    }
    return vc;
}

__attribute__((constructor))
static void LSProbeInit(void) {
    LSProbeAppend(@"===== 探针已加载 =====");

    NSBundle *b = [NSBundle mainBundle];
    LSProbeAppend(@"bundle: %@", [b bundleIdentifier]);
    LSProbeAppend(@"version: %@ (%@)",
                  [b objectForInfoDictionaryKey:@"CFBundleShortVersionString"],
                  [b objectForInfoDictionaryKey:@"CFBundleVersion"]);
    LSProbeAppend(@"device: %@", UIDevice.currentDevice.systemVersion);

    Class sim = NSClassFromString(@"CLSimulationManager");
    LSProbeAppend(@"");
    LSProbeAppend(@"CLSimulationManager: %@", sim ? @"找到 ✅" : @"没找到 ❌");

    if (sim) {
        unsigned int n = 0;
        Method *list = class_copyMethodList(object_getClass(sim), &n);
        LSProbeAppend(@"--- 类方法 (%u) ---", n);
        for (unsigned int i = 0; i < n; i++) {
            LSProbeAppend(@"  + %s", sel_getName(method_getName(list[i])));
        }
        free(list);

        unsigned int m = 0;
        Method *ilist = class_copyMethodList(sim, &m);
        LSProbeAppend(@"--- 实例方法 (%u) ---", m);
        for (unsigned int i = 0; i < m; i++) {
            LSProbeAppend(@"  - %s", sel_getName(method_getName(ilist[i])));
        }
        free(ilist);

        // 探测拿单例的方法
        LSProbeAppend(@"");
        LSProbeAppend(@"--- 单例探测 ---");
        for (NSString *selName in @[@"defaultManager", @"sharedManager", @"sharedInstance"]) {
            SEL s = NSSelectorFromString(selName);
            BOOL has = [sim respondsToSelector:s];
            LSProbeAppend(@"  %@: %@", selName, has ? @"有" : @"无");
        }
    }

    // 顺便看看原 App 自己的存储键，方便对齐
    LSProbeAppend(@"");
    LSProbeAppend(@"--- 本 App UserDefaults 键（前 30 个）---");
    NSDictionary *ud = [[NSUserDefaults standardUserDefaults] dictionaryRepresentation];
    NSArray *keys = [[ud allKeys] sortedArrayUsingSelector:@selector(compare:)];
    NSUInteger shown = MIN(keys.count, 30);
    for (NSUInteger i = 0; i < shown; i++) {
        NSString *k = keys[i];
        id v = ud[k];
        NSString *vs = [v isKindOfClass:[NSData class]]
            ? [NSString stringWithFormat:@"<NSData %lu B>", (unsigned long)[(NSData *)v length]]
            : [NSString stringWithFormat:@"%@", v];
        if (vs.length > 60) vs = [[vs substringToIndex:60] stringByAppendingString:@"…"];
        LSProbeAppend(@"  %@ = %@", k, vs);
    }
    LSProbeAppend(@"(共 %lu 个键)", (unsigned long)keys.count);

    LSProbeAppend(@"");
    LSProbeAppend(@"===== 探针结束，App 可正常使用 =====");

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        NSString *text = [gLog copy];
        LSProbeFlush(text);

        UIViewController *top = LSProbeTop();
        if (!top) {
            NSLog(@"[LSProbe] 找不到 ViewController，只能看沙盒里的 lsprobe.log");
            return;
        }

        LSProbePanel *p = [LSProbePanel new];
        p.text = text;
        p.modalPresentationStyle = UIModalPresentationFullScreen;
        [top presentViewController:p animated:YES completion:nil];
        NSLog(@"[LSProbe] 面板已弹出");
    });
}
