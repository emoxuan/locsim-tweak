//
//  LSCrashLog.m
//  崩溃日志查看与导出
//
//  为什么能做：
//  目标 App 的 entitlements 里有
//    com.apple.private.security.container-required = false
//    platform-application = true
//  所以注入的 dylib 实际不受沙盒限制，可以直接读系统崩溃日志目录。
//
//  崩溃日志位置（iOS 15/16）：
//    /var/mobile/Library/Logs/CrashReporter/*.ips
//    /var/mobile/Library/Logs/CrashReporter/DiagnosticLogs/**
//
//  .ips 文件第一行是 JSON 元数据，后面才是可读文本。
//  导出时原样给出，Apple 和 Xcode 都能解析。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#pragma mark - 日志条目

@interface LSCrashEntry : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, assign) unsigned long long size;
@end

@implementation LSCrashEntry
@end

#pragma mark - 日志收集

@interface LSCrashStore : NSObject
+ (instancetype)shared;
/// 扫描崩溃日志，按时间倒序
- (NSArray<LSCrashEntry *> *)scan;
/// 可读取的目录列表，用于诊断
- (NSArray<NSString *> *)searchedPaths;
@end

@implementation LSCrashStore

+ (instancetype)shared {
    static LSCrashStore *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [LSCrashStore new]; });
    return s;
}

- (NSArray<NSString *> *)searchDirs {
    return @[
        @"/var/mobile/Library/Logs/CrashReporter",
        @"/private/var/mobile/Library/Logs/CrashReporter",
        @"/var/mobile/Library/Logs/CrashReporter/DiagnosticLogs",
        @"/private/var/mobile/Library/Logs/CrashReporter/DiagnosticLogs",
        @"/var/mobile/Library/Logs/CrashReporter/DiagnosticLogs/symptoms",
    ];
}

- (NSArray<NSString *> *)searchedPaths {
    return [self searchDirs];
}

- (NSArray<LSCrashEntry *> *)scan {
    NSMutableArray<LSCrashEntry *> *out = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];

    for (NSString *dir in [self searchDirs]) {
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:dir isDirectory:&isDir] || !isDir) continue;

        NSArray *items = [fm contentsOfDirectoryAtPath:dir error:nil];
        for (NSString *name in items) {
            if (![name hasSuffix:@".ips"] && ![name hasSuffix:@".crash"]) continue;

            NSString *full = [dir stringByAppendingPathComponent:name];
            NSDictionary *attr = [fm attributesOfItemAtPath:full error:nil];
            if (!attr) continue;

            LSCrashEntry *e = [LSCrashEntry new];
            e.path = full;
            e.name = name;
            e.size = [attr[NSFileSize] unsignedLongLongValue];
            e.date = attr[NSFileModificationDate] ?: [NSDate date];
            [out addObject:e];
        }
    }

    [out sortUsingComparator:^NSComparisonResult(LSCrashEntry *a, LSCrashEntry *b) {
        return [b.date compare:a.date];
    }];

    NSLog(@"[LSHistory] 扫描到 %lu 个崩溃日志", (unsigned long)out.count);
    return out;
}

@end

#pragma mark - 列表页

@interface LSCrashListVC : UITableViewController
@property (nonatomic, strong) NSArray<LSCrashEntry *> *entries;
@property (nonatomic, strong) NSArray<NSString *> *paths;
@end

@implementation LSCrashListVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"崩溃日志";
    self.tableView.rowHeight = 66;

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                      target:self
                                                      action:@selector(reload)];
    [self reload];
}

- (void)reload {
    self.entries = [[LSCrashStore shared] scan];
    self.paths = [[LSCrashStore shared] searchedPaths];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return (NSInteger)self.entries.count;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return [NSString stringWithFormat:@"共 %lu 个", (unsigned long)self.entries.count];
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (self.entries.count > 0) {
        return @"点任意一条查看内容，右上角可分享导出。";
    }

    NSMutableString *m = [NSMutableString stringWithString:
        @"没找到崩溃日志。\n\n检查过这些目录：\n"];
    for (NSString *p in self.paths) {
        BOOL d = NO;
        BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:p isDirectory:&d];
        [m appendFormat:@"%@ %@\n", exists ? @"有" : @"无", p];
    }
    [m appendString:@"\n若都为「无」，说明系统没留日志或权限不足。"];
    return m;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"crash";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:cid];
    }

    if (ip.row < (NSInteger)self.entries.count) {
        LSCrashEntry *e = self.entries[ip.row];

        // 文件名形如 LocationSimulation-2026-11-30-143000.ips
        // 取前半段当标题更直观
        NSString *title = e.name;
        if (title.length > 44) title = [[title substringToIndex:44] stringByAppendingString:@"…"];
        cell.textLabel.text = title;
        cell.textLabel.font = [UIFont systemFontOfSize:13];

        NSDateFormatter *f = [NSDateFormatter new];
        f.dateFormat = @"MM-dd HH:mm:ss";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  ·  %.1f KB",
                                     [f stringFromDate:e.date],
                                     e.size / 1024.0];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.row >= (NSInteger)self.entries.count) return;

    LSCrashEntry *e = self.entries[ip.row];
    NSString *text = [NSString stringWithContentsOfFile:e.path
                                               encoding:NSUTF8StringEncoding
                                                  error:nil];
    if (text.length == 0) {
        NSData *d = [NSData dataWithContentsOfFile:e.path];
        text = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
    }
    if (text.length == 0) text = @"（文件为空或不是文本格式）";

    UIViewController *vc = [UIViewController new];
    vc.title = e.name;
    vc.view.backgroundColor = [UIColor systemBackgroundColor];

    UITextView *tvv = [UITextView new];
    tvv.text = text;
    tvv.editable = NO;
    tvv.selectable = YES;
    tvv.font = [UIFont monospacedSystemFontOfSize:9 weight:UIFontWeightRegular];
    tvv.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    tvv.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:tvv];

    UILayoutGuide *safe = vc.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [tvv.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [tvv.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor],
        [tvv.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor],
        [tvv.bottomAnchor constraintEqualToAnchor:vc.view.bottomAnchor],
    ]];

    // 分享按钮：把原文件发出去
    //
    // 这里原来有两个工具栏项，其中一个 action 写成了 noop，
    // 是多余的。只留分享这一个。
    NSURL *url = [NSURL fileURLWithPath:e.path];
    UIBarButtonItem *share = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAction
                             target:self
                             action:@selector(shareURL:)];
    objc_setAssociatedObject(share, @selector(shareURL:), url, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    vc.navigationItem.rightBarButtonItem = share;

    [self.navigationController pushViewController:vc animated:YES];
}

- (void)shareURL:(UIBarButtonItem *)item {
    NSURL *url = objc_getAssociatedObject(item, @selector(shareURL:));
    if (!url) return;

    UIActivityViewController *av =
        [[UIActivityViewController alloc] initWithActivityItems:@[url]
                                          applicationActivities:nil];
    if (av.popoverPresentationController) {
        av.popoverPresentationController.barButtonItem = item;
    }
    [self presentViewController:av animated:YES completion:nil];
}

@end
