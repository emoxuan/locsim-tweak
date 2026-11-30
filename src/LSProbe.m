//
//  LSProbe.m
//  探针版入口
//
//  目的：只验证「注入后 App 能否正常启动」，不做任何界面改动。
//  编译产物名带 -probe 后缀，和正式版分开，
//  先装探针版确认没问题，再换正式版。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

__attribute__((constructor))
static void LSProbeInit(void) {
    NSLog(@"[LSProbe] ===== 探针已加载 =====");
    NSLog(@"[LSProbe] bundle: %@", [[NSBundle mainBundle] bundleIdentifier]);
    NSLog(@"[LSProbe] version: %@",
          [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"]);

    Class sim = NSClassFromString(@"CLSimulationManager");
    NSLog(@"[LSProbe] CLSimulationManager: %@", sim ? @"找到" : @"没找到");

    if (sim) {
        // 列出所有类方法，确认可用的定位接口
        unsigned int n = 0;
        Method *list = class_copyMethodList(object_getClass(sim), &n);
        NSLog(@"[LSProbe] 类方法数: %u", n);
        for (unsigned int i = 0; i < n; i++) {
            NSLog(@"[LSProbe]   + %s", sel_getName(method_getName(list[i])));
        }
        free(list);

        // 再列实例方法
        unsigned int m = 0;
        Method *ilist = class_copyMethodList(sim, &m);
        NSLog(@"[LSProbe] 实例方法数: %u", m);
        for (unsigned int i = 0; i < m; i++) {
            NSLog(@"[LSProbe]   - %s", sel_getName(method_getName(ilist[i])));
        }
        free(ilist);
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        NSLog(@"[LSProbe] 窗口数: %lu",
              (unsigned long)UIApplication.sharedApplication.windows.count);
        NSLog(@"[LSProbe] ===== 探针结束，App 应可见 ===== ");
    });
}
