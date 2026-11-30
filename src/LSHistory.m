#import "LSHistory.h"
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - 读取原 App 的收藏夹

// LSAppPlaces 的声明在 LSHistory.h 里，这里只写实现。
@implementation LSAppPlaces {
    NSArray *_raw;
}

+ (instancetype)shared {
    static LSAppPlaces *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [LSAppPlaces new]; });
    return s;
}

- (instancetype)init {
    if (self = [super init]) {
        [self reload];
    }
    return self;
}

- (void)reload {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    id v = [ud objectForKey:@"datas"];

    // 原 App 可能存成数组，也可能存成 JSON 字符串，都兼容
    if ([v isKindOfClass:[NSArray class]]) {
        _raw = v;
    } else if ([v isKindOfClass:[NSString class]]) {
        NSData *d = [(NSString *)v dataUsingEncoding:NSUTF8StringEncoding];
        id parsed = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        _raw = [parsed isKindOfClass:[NSArray class]] ? parsed : @[];
    } else {
        _raw = @[];
    }

    LSLOG(@"读到 datas %lu 条", (unsigned long)_raw.count);
}

- (NSUInteger)totalCount {
    return _raw.count;
}

- (NSArray<LSPlace *> *)namedPlaces {
    NSMutableArray<LSPlace *> *out = [NSMutableArray array];
    NSMutableSet<NSString *> *seenCoord = [NSMutableSet set];

    for (id item in _raw) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = item;

        id laObj = d[@"la"], loObj = d[@"lo"];
        if (!laObj || !loObj) continue;

        double la = [laObj doubleValue];
        double lo = [loObj doubleValue];
        if (fabs(la) < 1e-9 && fabs(lo) < 1e-9) continue;
        if (fabs(la) > 90.0 || fabs(lo) > 180.0) continue;

        // 只保留有意义的备注
        NSString *remark = d[@"remark"];
        if (![remark isKindOfClass:[NSString class]]) remark = @"";
        remark = [remark stringByTrimmingCharactersInSet:
                  [NSCharacterSet whitespaceAndNewlineCharacterSet]];

        if (remark.length == 0 || [remark isEqualToString:@"无"]) continue;

        // 同坐标只留第一条，原 App 里重复太多
        NSString *key = [NSString stringWithFormat:@"%.6f,%.6f", la, lo];
        if ([seenCoord containsObject:key]) continue;
        [seenCoord addObject:key];

        LSPlace *p = [LSPlace placeWithName:remark latitude:la longitude:lo];
        [out addObject:p];
    }

    LSLOG(@"有备注且去重后 %lu 条", (unsigned long)out.count);
    return out;
}

/// 把指定坐标那条的 faking 置 "1"，其余置 "0"
///
/// 原 App 的图标读的是每条的 faking 字段，
/// 把指定那条记录的 faking 置 "1"，其余置 "0"
///
/// 探针 v4 的两份快照给出了确凿对比：
///   原功能操作后：faking=1 的条数 = 1
///   插件操作后  ：faking=1 的条数 = 12    ← 我的 bug
///
/// 原因：那个坐标有 12 条重复记录（1 条有备注 + 11 条备注「无」），
/// 我按坐标比对，把 12 条全置成了 1。
/// 原 App 只标记其中一条。
///
/// 所以图标（或它的状态判断）很可能要求「恰好一条 faking=1」。
///
/// 修法：优先匹配「坐标相同且备注相同」的那条，
/// 匹配不到才退回「坐标相同的第一条」。只标一条。
- (void)markFakingLatitude:(double)latitude longitude:(double)longitude {
    [self markFakingLatitude:latitude longitude:longitude remark:nil];
}

- (void)markFakingLatitude:(double)latitude
                 longitude:(double)longitude
                    remark:(NSString *)remark {
    if (![_raw isKindOfClass:[NSArray class]]) return;

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    BOOL clearAll = isnan(latitude) || isnan(longitude);

    // 第一轮：找出要标记的那一条的下标
    //
    // 优先级：备注也匹配 > 只坐标匹配的第一条
    NSInteger targetExact = -1;
    NSInteger targetCoord = -1;

    if (!clearAll) {
        for (NSUInteger i = 0; i < _raw.count; i++) {
            id item = _raw[i];
            if (![item isKindOfClass:[NSDictionary class]]) continue;

            double la = [item[@"la"] doubleValue];
            double lo = [item[@"lo"] doubleValue];
            if (fabs(la - latitude) > 1e-6 || fabs(lo - longitude) > 1e-6) continue;

            if (targetCoord < 0) targetCoord = (NSInteger)i;

            if (remark.length > 0) {
                NSString *rm = item[@"remark"];
                if ([rm isKindOfClass:[NSString class]] && [rm isEqualToString:remark]) {
                    targetExact = (NSInteger)i;
                    break;
                }
            }
        }
    }

    NSInteger target = (targetExact >= 0) ? targetExact : targetCoord;

    // 第二轮：按目标下标写 faking
    NSMutableArray *updated = [NSMutableArray arrayWithCapacity:_raw.count];
    for (NSUInteger i = 0; i < _raw.count; i++) {
        id item = _raw[i];
        if (![item isKindOfClass:[NSDictionary class]]) {
            [updated addObject:item];
            continue;
        }
        NSMutableDictionary *d = [item mutableCopy];
        d[@"faking"] = ((NSInteger)i == target && !clearAll) ? @"1" : @"0";
        [updated addObject:d];
    }

    [ud setObject:updated forKey:@"datas"];
    [ud synchronize];

    _raw = updated;

    if (clearAll || target < 0) {
        LSLOG(@"faking 已全部清空");
    } else {
        NSString *rm = updated[target][@"remark"] ?: @"(无)";
        LSLOG(@"只把第 %ld 条（备注：%@）标为 faking=1，其余 %lu 条均为 0",
              (long)target, rm, (unsigned long)(updated.count - 1));
    }
}

@end

#pragma mark - LSPlace

@implementation LSPlace

+ (BOOL)supportsSecureCoding {
    return YES;
}

+ (instancetype)placeWithName:(NSString *)name
                     latitude:(double)latitude
                    longitude:(double)longitude {
    LSPlace *p = [LSPlace new];
    p.name = name;
    p.latitude = latitude;
    p.longitude = longitude;
    p.createdAt = [NSDate date];
    return p;
}

- (NSString *)coordinateText {
    return [NSString stringWithFormat:@"%.6f, %.6f", self.latitude, self.longitude];
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.name        forKey:@"name"];
    [coder encodeDouble:self.latitude    forKey:@"lat"];
    [coder encodeDouble:self.longitude   forKey:@"lng"];
    [coder encodeObject:self.createdAt   forKey:@"at"];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if (self = [super init]) {
        _name      = [[coder decodeObjectForKey:@"name"] copy];
        _latitude  = [coder decodeDoubleForKey:@"lat"];
        _longitude = [coder decodeDoubleForKey:@"lng"];
        _createdAt = [coder decodeObjectForKey:@"at"];
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<LSPlace %@ %@>", self.name, [self coordinateText]];
}

@end

#pragma mark - 定位驱动

@implementation LSLocationDriver {
    Class _simClass;
    BOOL _isSimulating;
}

@synthesize swapCoordinates = _swapCoordinates;
@synthesize isSimulating = _isSimulating;

+ (instancetype)shared {
    static LSLocationDriver *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [LSLocationDriver new]; });
    return s;
}

- (instancetype)init {
    if (self = [super init]) {
        _simClass = NSClassFromString(@"CLSimulationManager");
        if (!_simClass) {
            LSLOG(@"找不到 CLSimulationManager");
        } else {
            LSLOG(@"CLSimulationManager 已就绪");
        }
    }
    return self;
}

- (BOOL)available {
    return _simClass != nil || NSClassFromString(@"GPSManager") != nil;
}

/// 优先走原 App 自己的 GPSManager
///
/// 为什么不直接调 CLSimulationManager：
/// 原 App 二进制里有 TQLocationConverter 和 isLocationOutOfChina:，
/// 这是 GCJ-02（火星坐标）转换的标准标志。
/// 也就是说它存的是地图坐标，喂给 locationd 之前要转成 WGS-84。
///
/// 我跳过它直接 append，等于用没转换的坐标去模拟，
/// 位置自然偏几百米，看起来就是「对不上」。
- (id)gpsManager {
    Class cls = NSClassFromString(@"GPSManager");
    if (!cls) return nil;

    // sharedInstance 优先（探针实测这个类有它）
    for (NSString *selName in @[@"sharedInstance", @"defaultManager", @"sharedManager"]) {
        SEL s = NSSelectorFromString(selName);
        if ([cls respondsToSelector:s]) {
            id m = ((id(*)(id, SEL))objc_msgSend)(cls, s);
            if (m) return m;
        }
    }
    // 不再用 [new] 兜底：
    // GPSManager 裸构造的实例可能未初始化内部连接，
    // 直接调方法有崩溃风险，拿不到单例就放弃这条路。
    LSLOG(@"GPSManager 单例都没拿到，跳过");
    return nil;
}

- (id)simulationManager {
    if (!_simClass) return nil;
    return ((id(*)(id, SEL))objc_msgSend)(_simClass, @selector(new));
}

- (BOOL)applyLatitude:(double)latitude longitude:(double)longitude {
    return [self applyLatitude:latitude longitude:longitude remark:nil];
}

- (BOOL)applyLatitude:(double)latitude
            longitude:(double)longitude
               remark:(NSString *)remark {
    double la = latitude;
    double lo = longitude;
    if (_swapCoordinates) {
        la = longitude;
        lo = latitude;
    }

    // ---- 路线 A：原 App 自己的 GPSManager ----
    //
    // 这是它点「开始定位」时走的同一条路，坐标转换、连接、
    // 场景设置都由它自己处理，我不用猜。
    id gps = [self gpsManager];
    if (gps) {
        SEL sel = NSSelectorFromString(@"startLocationSimulation:longitude:");
        if ([gps respondsToSelector:sel]) {
            Method m = class_getInstanceMethod([gps class], sel);
            const char *enc = m ? method_getTypeEncoding(m) : NULL;
            NSString *encStr = enc ? [NSString stringWithUTF8String:enc] : @"?";

            ((void(*)(id, SEL, double, double))objc_msgSend)(gps, sel, la, lo);

            _lastAttempt = [NSString stringWithFormat:
                            @"GPSManager startLocationSimulation:longitude: (%.6f, %.6f) 编码=%@",
                            la, lo, encStr];
            LSLOG(@"%@", _lastAttempt);

            // 关键：把 datas 里对应那条的 faking 置 1
            // 左上角图标读的是这个字段，不是我以为的总开关键
            [[LSAppPlaces shared] markFakingLatitude:la longitude:lo remark:remark];

            // 再同步总开关，双保险
            [self syncAppStateFlag:YES];
            _isSimulating = YES;
            return YES;
        }
        LSLOG(@"GPSManager 存在但没有 startLocationSimulation:longitude:");
    } else {
        LSLOG(@"找不到 GPSManager");
    }

    // ---- 路线 B：直接调 CLSimulationManager（兜底）----
    id mgr = [self simulationManager];
    if (!mgr) {
        _lastAttempt = @"GPSManager 和 CLSimulationManager 都拿不到";
        LSLOG(@"%@", _lastAttempt);
        return NO;
    }

    SEL clear  = NSSelectorFromString(@"clearSimulatedLocations");
    SEL append = NSSelectorFromString(@"appendSimulatedLocation:");
    SEL start  = NSSelectorFromString(@"startLocationSimulation");

    if (![mgr respondsToSelector:append] || ![mgr respondsToSelector:start]) {
        _lastAttempt = @"CLSimulationManager 缺少必要方法";
        LSLOG(@"%@", _lastAttempt);
        return NO;
    }

    if ([mgr respondsToSelector:clear]) {
        ((void(*)(id, SEL))objc_msgSend)(mgr, clear);
    }

    CLLocationCoordinate2D coord = CLLocationCoordinate2DMake(la, lo);
    CLLocation *loc = [[CLLocation alloc] initWithLatitude:la longitude:lo];

    Method m = class_getInstanceMethod([mgr class], append);
    const char *enc = m ? method_getTypeEncoding(m) : NULL;
    NSString *encStr = enc ? [NSString stringWithUTF8String:enc] : @"";
    BOOL takesStruct = [encStr containsString:@"{"];

    if (takesStruct) {
        ((void(*)(id, SEL, CLLocationCoordinate2D))objc_msgSend)(mgr, append, coord);
    } else {
        ((void(*)(id, SEL, id))objc_msgSend)(mgr, append, loc);
    }

    ((void(*)(id, SEL))objc_msgSend)(mgr, start);

    _lastAttempt = [NSString stringWithFormat:
                    @"CLSimulationManager append+start (%.6f, %.6f)", la, lo];
    LSLOG(@"%@", _lastAttempt);

    [[LSAppPlaces shared] markFakingLatitude:la longitude:lo remark:remark];
    [self syncAppStateFlag:YES];
    _isSimulating = YES;
    return YES;
}

/// 同步原 App 的「虚拟定位已开启」标记，并通知界面刷新
///
/// 探针 v5（hook NSNotificationCenter）抓到了确凿的名字：
///
///   注册 NOTIFICATION_APP_LS_STATE_ISON  [HomeVC receivedLSStateChangedNoti:]
///
/// 也就是说:
///   - 通知名是字符串常量 NOTIFICATION_APP_LS_STATE_ISON
///     （它的值就是 "NOTIFICATION_APP_LS_STATE_ISON"，不是 LSStateChanged）
///   - 监听者是 HomeVC，方法是 receivedLSStateChangedNoti:
///
/// 之前我一直发 "LSStateChanged"，收不到，所以界面不刷新。
/// 而重启后界面会重新读 UserDefaults，所以看起来「重启就对了」。
- (void)syncAppStateFlag:(BOOL)on {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setObject:(on ? @"1" : @"0") forKey:@"USERDEFAULT_APP_LS_STATE_ISON"];
    [ud synchronize];
    LSLOG(@"已同步 USERDEFAULT_APP_LS_STATE_ISON = %@", on ? @"1" : @"0");

    // 正确的通知名（探针实测）
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"NOTIFICATION_APP_LS_STATE_ISON"
                      object:nil];
    LSLOG(@"已发通知 NOTIFICATION_APP_LS_STATE_ISON");

    // 双保险：直接调一次 HomeVC 的处理方法
    // （有些实现只监听通知、有些方法也能直接触发，两边都试）
    Class homeCls = NSClassFromString(@"HomeVC");
    if (homeCls) {
        // 从窗口层级里找 HomeVC 实例
        UIWindow *win = nil;
        if (@available(iOS 13.0, *)) {
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if (![scene isKindOfClass:[UIWindowScene class]]) continue;
                for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                    if (w.isKeyWindow) { win = w; break; }
                }
                if (win) break;
            }
        }
        if (!win) win = UIApplication.sharedApplication.keyWindow;

        NSMutableArray *stack = [NSMutableArray array];
        if (win.rootViewController) [stack addObject:win.rootViewController];
        SEL notiSel = NSSelectorFromString(@"receivedLSStateChangedNoti:");
        while (stack.count) {
            id vc = stack.lastObject;
            [stack removeLastObject];
            if ([vc isKindOfClass:homeCls] && [vc respondsToSelector:notiSel]) {
                ((void(*)(id, SEL, id))objc_msgSend)(vc, notiSel, nil);
                LSLOG(@"已直接调用 HomeVC receivedLSStateChangedNoti:");
                break;
            }
            if ([vc isKindOfClass:[UINavigationController class]]) {
                for (UIViewController *c in ((UINavigationController *)vc).viewControllers) {
                    [stack addObject:c];
                }
            } else if ([vc isKindOfClass:[UITabBarController class]]) {
                for (UIViewController *c in ((UITabBarController *)vc).viewControllers) {
                    [stack addObject:c];
                }
            }
            if ([vc isKindOfClass:[UIViewController class]]) {
                UIViewController *p = ((UIViewController *)vc).presentedViewController;
                if (p) [stack addObject:p];
            }
        }
    }
}

- (void)stop {
    // 先走原来的停止接口
    id mgr = [self simulationManager];
    if (mgr) {
        SEL stop = NSSelectorFromString(@"stopLocationSimulation");
        if ([mgr respondsToSelector:stop]) {
            ((void(*)(id, SEL))objc_msgSend)(mgr, stop);
            LSLOG(@"已停止模拟");
        }
    }
    _isSimulating = NO;
    [[LSAppPlaces shared] markFakingLatitude:NAN longitude:NAN remark:nil];
    [self syncAppStateFlag:NO];
}

/// 诊断：列出定位接口的真实方法签名
///
/// 用户反馈点「诊断」会闪退。分析下来最可能的原因是
/// gpsManager 拿不到单例时走了 `[GPSManager new]` ——
/// 那个类可能要求先建连接，裸 new 出来的实例一碰就崩。
///
/// 所以这里全部按「只读、可失败」的方式写：
///   - 不 new 任何实例，只在能拿到单例时才继续
///   - 每一段都包 @try/@catch，单点失败不影响整体
///   - 最后一定有返回值，不会再因为异常往上冒而崩溃
- (NSString *)diagnostics {
    NSMutableString *out = [NSMutableString string];

    // 1. datas 概况
    @try {
        [out appendFormat:@"datas 原始条数: %lu\n",
            (unsigned long)[[LSAppPlaces shared] totalCount]];
        [out appendFormat:@"有备注且去重后: %lu\n\n",
            (unsigned long)[[LSAppPlaces shared] namedPlaces].count];
    } @catch (NSException *e) {
        [out appendFormat:@"datas 读取异常: %@\n\n", e.reason];
    }

    // 2. GPSManager（只查询，不创建实例）
    @try {
        Class gps = NSClassFromString(@"GPSManager");
        [out appendFormat:@"GPSManager: %@\n", gps ? @"找到 ✅" : @"没找到 ❌"];

        if (gps) {
            id g = nil;
            for (NSString *selName in @[@"sharedInstance", @"defaultManager", @"sharedManager"]) {
                SEL s = NSSelectorFromString(selName);
                if ([gps respondsToSelector:s]) {
                    g = ((id(*)(id, SEL))objc_msgSend)(gps, s);
                    if (g) {
                        [out appendFormat:@"单例 %@ = %@\n",
                            selName, NSStringFromClass([g class])];
                        break;
                    }
                }
            }
            if (!g) {
                [out appendFormat:@"单例: 都没拿到（不主动 new，避免崩溃）\n"];
            }

            SEL two = NSSelectorFromString(@"startLocationSimulation:longitude:");
            BOOL has2 = [gps instancesRespondToSelector:two];
            [out appendFormat:@"startLocationSimulation:longitude: %@\n",
                has2 ? @"有 ✅" : @"无 ❌"];
            if (has2) {
                Method m = class_getInstanceMethod(gps, two);
                const char *e = m ? method_getTypeEncoding(m) : NULL;
                [out appendFormat:@"    编码: %s\n", e ? e : "?"];
            }

            // 不再遍历 GPSManager 的方法列表
            //
            // 两份崩溃日志（23:04 和 00:08）堆栈完全一样，都停在
            //   class_copyMethodList → EXC_BAD_ACCESS / SIGSEGV
            // 这个类的 method list 结构异常（静态分析时看到 entsize=12 但
            // count=0），遍历会踩到无效指针。
            //
            // 而且 @try/@catch 抓不到 SIGSEGV —— 那是信号不是异常，
            // 之前加的保护完全没用。
            //
            // 所以这里只查我们真正需要的那一个方法（上面已查），
            // 不做全量遍历。
            [out appendString:@"（跳过全量方法遍历：该类的 method list 结构异常，遍历会崩溃）\n"];
        }
    } @catch (NSException *e) {
        [out appendFormat:@"GPSManager 查询异常: %@\n", e.reason];
    }

    // 3. CLSimulationManager
    @try {
        Class cls = NSClassFromString(@"CLSimulationManager");
        [out appendFormat:@"\n\nCLSimulationManager: %@\n", cls ? @"找到" : @"没找到"];
        if (cls) {
            [out appendString:@"--- 实例方法 ---\n"];
            unsigned int n = 0;
            Method *list = class_copyMethodList(cls, &n);
            if (list) {
                for (unsigned int i = 0; i < n; i++) {
                    const char *e = method_getTypeEncoding(list[i]);
                    [out appendFormat:@"  %s\n      %s\n",
                        sel_getName(method_getName(list[i])), e ? e : "?"];
                }
                free(list);
            }
        }
    } @catch (NSException *e) {
        [out appendFormat:@"CLSimulationManager 查询异常: %@\n", e.reason];
    }

    return out;
}

@end
