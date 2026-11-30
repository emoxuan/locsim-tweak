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

/// 把任意对象转成可读文本，控制长度
static NSString *LSProbeDescribe(id v, int depth) {
    if (!v || v == [NSNull null]) return @"(null)";

    if ([v isKindOfClass:[NSString class]]) {
        NSString *s = v;
        if (s.length > 200) s = [[s substringToIndex:200] stringByAppendingString:@"…"];
        return [NSString stringWithFormat:@"\"%@\"", s];
    }
    if ([v isKindOfClass:[NSNumber class]]) {
        return [v stringValue];
    }
    if ([v isKindOfClass:[NSData class]]) {
        NSData *d = v;
        NSString *hex = [d subdataWithRange:NSMakeRange(0, MIN((NSUInteger)48, d.length))]
            .description ?: @"";
        // 尝试当 plist 解
        id inner = [NSPropertyListSerialization propertyListWithData:d
                                                            options:NSPropertyListImmutable
                                                             format:NULL
                                                              error:nil];
        if (inner) {
            return [NSString stringWithFormat:@"<NSData %lu B，可解为 plist> %@",
                    (unsigned long)d.length, LSProbeDescribe(inner, depth + 1)];
        }
        return [NSString stringWithFormat:@"<NSData %lu B> %@", (unsigned long)d.length, hex];
    }
    if ([v isKindOfClass:[NSArray class]]) {
        NSArray *a = v;
        NSMutableString *m = [NSMutableString stringWithFormat:@"<NSArray %lu>", (unsigned long)a.count];
        NSUInteger max = MIN(a.count, (NSUInteger)12);
        for (NSUInteger i = 0; i < max; i++) {
            [m appendFormat:@"\n        [%lu] %@", (unsigned long)i, LSProbeDescribe(a[i], depth + 1)];
        }
        if (a.count > max) [m appendFormat:@"\n        …还有 %lu 项", (unsigned long)(a.count - max)];
        return m;
    }
    if ([v isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = v;
        NSMutableString *m = [NSMutableString stringWithFormat:@"<NSDictionary %lu>", (unsigned long)d.count];
        NSUInteger max = MIN(d.count, (NSUInteger)15);
        NSUInteger i = 0;
        for (id k in d) {
            if (i++ >= max) break;
            [m appendFormat:@"\n        %@ = %@", k, LSProbeDescribe(d[k], depth + 1)];
        }
        if (d.count > max) [m appendFormat:@"\n        …还有 %lu 项", (unsigned long)(d.count - max)];
        return m;
    }
    NSString *s = [v description];
    if (s.length > 200) s = [[s substringToIndex:200] stringByAppendingString:@"…"];
    return s;
}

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
    // 从顶部开始显示，别自动滚到中间
    tv.contentOffset = CGPointZero;
    [self.view addSubview:tv];

    UILabel *title = [UILabel new];
    title.text = @"LSProbe 探针结果";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:title];

    // 两个按钮：导出（存成文件）+ 关闭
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
    close.titleLabel.font = [UIFont systemFontOfSize:15];
    close.backgroundColor = [UIColor secondarySystemBackgroundColor];
    [close setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    close.layer.cornerRadius = 10;
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close addTarget:self action:@selector(dismissSelf) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:close];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [title.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [title.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [title.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],

        [close.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        [close.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [close.widthAnchor constraintEqualToConstant:88],
        [close.heightAnchor constraintEqualToConstant:48],

        [export.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        [export.leadingAnchor constraintEqualToAnchor:close.trailingAnchor constant:10],
        [export.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [export.heightAnchor constraintEqualToConstant:48],

        [tv.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:10],
        [tv.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [tv.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [tv.bottomAnchor constraintEqualToAnchor:export.topAnchor constant:-10],
    ]];
}

/// 把日志写成 txt 放进「文件」App 可见的位置
///
/// 日志太长，截图要拍好几屏。导成一个文件后，
/// 可以直接在「文件」App 里打开、复制，或者分享给我。
- (void)exportFile {
    NSString *text = self.text ?: @"";

    // 先写沙盒，保证一定成功
    NSString *docDir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                           NSUserDomainMask, YES).firstObject;
    NSString *fileName = [NSString stringWithFormat:@"lsprobe-%@.txt",
                          [[NSDate date] description]];

    // 文件名里不能有冒号空格，简单处理
    fileName = [[fileName stringByReplacingOccurrencesOfString:@":" withString:@"-"]
                stringByReplacingOccurrencesOfString:@" " withString:@"_"];

    NSString *sandboxPath = [docDir stringByAppendingPathComponent:fileName];
    NSError *err = nil;
    BOOL ok = [text writeToFile:sandboxPath
                     atomically:YES
                       encoding:NSUTF8StringEncoding
                          error:&err];

    if (!ok) {
        NSLog(@"[LSProbe] 写沙盒失败: %@", err);
    }

    // 再弹系统分享面板，可以存到「文件」或直接发出去
    NSURL *url = [NSURL fileURLWithPath:sandboxPath];
    UIActivityViewController *av =
        [[UIActivityViewController alloc] initWithActivityItems:@[url]
                                          applicationActivities:nil];

    // iPad 上必须给 popover 锚点，否则崩溃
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

    // 重点：找出原 App 把「位置列表」存在哪
    //
    // 从二进制里看到过这些名字：dataArray / totalDatas / daohangDatas
    // / LSUserDefaultsManager / RemarkVC。
    // 所以先扫 UserDefaults，再扫沙盒文件。
    LSProbeAppend(@"");
    LSProbeAppend(@"========== 位置数据探测 ==========");

    NSDictionary *ud = [[NSUserDefaults standardUserDefaults] dictionaryRepresentation];
    NSArray *keys = [[ud allKeys] sortedArrayUsingSelector:@selector(compare:)];

    LSProbeAppend(@"--- UserDefaults 全部键 (%lu) ---", (unsigned long)keys.count);
    for (NSString *k in keys) {
        id v = ud[k];
        NSString *desc = LSProbeDescribe(v, 0);
        LSProbeAppend(@"  [%@] %@", k, desc);
    }

    // 再扫沙盒里的 plist / json / sqlite
    LSProbeAppend(@"");
    LSProbeAppend(@"--- 沙盒文件 ---");
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *docDir = dirs.firstObject;
    NSString *container = [docDir stringByDeletingLastPathComponent];

    for (NSString *sub in @[@"Documents", @"Library/Preferences", @"Library/Application Support", @"Library/Caches"]) {
        NSString *p = [container stringByAppendingPathComponent:sub];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:p isDirectory:&isDir] || !isDir) continue;

        NSArray *items = [fm contentsOfDirectoryAtPath:p error:nil];
        if (items.count == 0) continue;

        LSProbeAppend(@"%@/", sub);
        for (NSString *name in items) {
            NSString *full = [p stringByAppendingPathComponent:name];
            BOOL d = NO;
            [fm fileExistsAtPath:full isDirectory:&d];
            if (d) continue;
            unsigned long long sz = [[fm attributesOfItemAtPath:full error:nil] fileSize];
            LSProbeAppend(@"   %@  (%llu B)", name, sz);

            // .plist 直接读出来展示
            if ([name hasSuffix:@".plist"] || [name hasSuffix:@".json"]) {
                NSData *data = [NSData dataWithContentsOfFile:full];
                if (data.length > 0 && data.length < 200000) {
                    id obj = [NSPropertyListSerialization propertyListWithData:data
                                                                      options:NSPropertyListImmutable
                                                                       format:NULL
                                                                        error:nil];
                    if (!obj) {
                        obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                    }
                    if (obj) {
                        LSProbeAppend(@"      -> %@", LSProbeDescribe(obj, 0));
                    }
                }
            }
        }
    }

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
