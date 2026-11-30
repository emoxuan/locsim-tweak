#import "LSHistory.h"
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - LSPlace

@implementation LSPlace

/// 走 NSSecureCoding 要求实现这个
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

#pragma mark - LSPlaceStore

static NSString *const kLSPlacesKey = @"lsHistory.places.v1";

@implementation LSPlaceStore {
    NSMutableArray<LSPlace *> *_cache;
}

+ (instancetype)shared {
    static LSPlaceStore *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [LSPlaceStore new]; });
    return s;
}

- (instancetype)init {
    if (self = [super init]) {
        _cache = [self loadFromDisk];
    }
    return self;
}

- (NSArray<LSPlace *> *)loadFromDisk {
    NSData *data = [[NSUserDefaults standardUserDefaults] objectForKey:kLSPlacesKey];
    if (![data isKindOfClass:[NSData class]]) return [NSMutableArray array];

    // 先尝试新版（NSSecureCoding 的 LSPlace），失败再退回属性列表
    NSError *err = nil;
    NSSet *classes = [NSSet setWithObjects:[NSArray class], [LSPlace class], nil];
    NSArray *arr = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes
                                                       fromData:data
                                                          error:&err];
    if (arr) return [arr mutableCopy];

    LSLOG(@"读取失败：%@", err.localizedDescription);
    return [NSMutableArray array];
}

- (void)persist {
    NSError *err = nil;
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:_cache
                                        requiringSecureCoding:NO
                                                        error:&err];
    if (data) {
        [[NSUserDefaults standardUserDefaults] setObject:data forKey:kLSPlacesKey];
    } else {
        LSLOG(@"保存失败：%@", err.localizedDescription);
    }
}

- (NSArray<LSPlace *> *)allPlaces {
    return [_cache copy];
}

- (void)addPlace:(LSPlace *)place {
    if (!place) return;

    // 同名同坐标不重复添加
    for (LSPlace *p in _cache) {
        if (fabs(p.latitude - place.latitude) < 1e-7 &&
            fabs(p.longitude - place.longitude) < 1e-7) {
            p.name = place.name;
            [self persist];
            return;
        }
    }
    [_cache insertObject:place atIndex:0];
    [self persist];
}

- (void)removePlaceAtIndex:(NSUInteger)index {
    if (index >= _cache.count) return;
    [_cache removeObjectAtIndex:index];
    [self persist];
}

- (void)renamePlaceAtIndex:(NSUInteger)index to:(NSString *)name {
    if (index >= _cache.count) return;
    _cache[index].name = name;
    [self persist];
}

- (void)clearAll {
    [_cache removeAllObjects];
    [self persist];
}

@end

#pragma mark - LSLocationDriver

@implementation LSLocationDriver {
    Class _simClass;
    BOOL _useCoordinateStruct;   // startLocationSimulation:longitude: 的签名变体
    BOOL _detected;
}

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
            LSLOG(@"找不到 CLSimulationManager，定位功能不可用");
        } else {
            LSLOG(@"CLSimulationManager 已就绪");
        }
    }
    return self;
}

- (BOOL)available {
    return _simClass != nil;
}

- (id)simulationManager {
    if (!_simClass) return nil;
    // 这个类通常用 defaultManager 拿单例
    if ([_simClass respondsToSelector:NSSelectorFromString(@"defaultManager")]) {
        id m = ((id(*)(id, SEL))objc_msgSend)(_simClass,
                                             NSSelectorFromString(@"defaultManager"));
        if (m) return m;
    }
    // 退而求其次：sharedManager / new
    for (NSString *sel in @[@"sharedManager", @"sharedInstance"]) {
        if ([_simClass respondsToSelector:NSSelectorFromString(sel)]) {
            id m = ((id(*)(id, SEL))objc_msgSend)(_simClass, NSSelectorFromString(sel));
            if (m) return m;
        }
    }
    return ((id(*)(id, SEL))objc_msgSend)(_simClass, @selector(new));
}

/// 按真实类型编码调用定位
///
/// 这是关键改动：不再靠 selector 名字猜参数。
/// method_getTypeEncoding 会返回类似
///   "v40@0:8d16d24"                       → 两个 double
///   "v48@0:8{CLLocationCoordinate2D=dd}16" → 一个结构体
/// 从编码里的字符就能确定该怎么调。
- (BOOL)applyLatitude:(double)latitude longitude:(double)longitude {
    id mgr = [self simulationManager];
    if (!mgr) {
        _lastAttempt = @"拿不到 CLSimulationManager 实例";
        LSLOG(@"%@", _lastAttempt);
        return NO;
    }

    // 先清空旧点，避免叠加
    SEL clear = NSSelectorFromString(@"clearSimulatedLocations");
    if ([mgr respondsToSelector:clear]) {
        ((void(*)(id, SEL))objc_msgSend)(mgr, clear);
    }

    // 候选方法，按优先级
    NSArray<NSString *> *candidates = @[
        @"startLocationSimulation:longitude:",
        @"setLocationWithLatitude:longitude:",
        @"startLocationSimulation:",
        @"setSimulatedLocation:"
    ];

    for (NSString *name in candidates) {
        SEL sel = NSSelectorFromString(name);
        if (![mgr respondsToSelector:sel]) continue;

        Method m = class_getInstanceMethod([mgr class], sel);
        const char *enc = m ? method_getTypeEncoding(m) : NULL;
        NSString *encStr = enc ? [NSString stringWithUTF8String:enc] : @"(无编码)";

        // 数一下参数里的 double 和结构体
        NSString *argPart = encStr;
        NSRange colon = [encStr rangeOfString:@":"];
        if (colon.location != NSNotFound) {
            argPart = [encStr substringFromIndex:colon.location + 1];
        }

        BOOL hasStruct = [argPart containsString:@"{"];
        NSUInteger dCount = 0;
        for (NSUInteger i = 0; i < argPart.length; i++) {
            if ([argPart characterAtIndex:i] == 'd') dCount++;
        }

        LSLOG(@"尝试 %@，编码 %@（double=%lu 结构体=%@）",
              name, encStr, (unsigned long)dCount, hasStruct ? @"有" : @"无");

        // 两个参数的情况
        if ([name isEqualToString:@"startLocationSimulation:longitude:"] ||
            [name isEqualToString:@"setLocationWithLatitude:longitude:"]) {

            if (hasStruct) {
                // 少见：两个结构体参数，按第一个是坐标处理
                CLLocationCoordinate2D c = CLLocationCoordinate2DMake(latitude, longitude);
                ((void(*)(id, SEL, CLLocationCoordinate2D, CLLocationCoordinate2D))
                    objc_msgSend)(mgr, sel, c, c);
                _lastAttempt = [NSString stringWithFormat:@"%@ (结构体×2)", name];
            } else {
                ((void(*)(id, SEL, double, double))
                    objc_msgSend)(mgr, sel, latitude, longitude);
                _lastAttempt = [NSString stringWithFormat:@"%@ (double×2)", name];
            }
            LSLOG(@"已调用 %@", _lastAttempt);
            return YES;
        }

        // 单参数的情况
        if ([name isEqualToString:@"startLocationSimulation:"] ||
            [name isEqualToString:@"setSimulatedLocation:"]) {

            if (hasStruct) {
                CLLocationCoordinate2D c = CLLocationCoordinate2DMake(latitude, longitude);
                ((void(*)(id, SEL, CLLocationCoordinate2D))objc_msgSend)(mgr, sel, c);
                _lastAttempt = [NSString stringWithFormat:@"%@ (结构体)", name];
            } else if (dCount >= 1) {
                // 只有一个 double，可能只收纬度，经度另想办法 —— 仍按一个 double 调
                ((void(*)(id, SEL, double))objc_msgSend)(mgr, sel, latitude);
                _lastAttempt = [NSString stringWithFormat:@"%@ (单 double，可能不完整)", name];
            } else {
                continue;
            }
            LSLOG(@"已调用 %@", _lastAttempt);
            return YES;
        }
    }

    _lastAttempt = @"没有匹配的定位方法";
    LSLOG(@"%@", _lastAttempt);
    return NO;
}

- (void)stop {
    id mgr = [self simulationManager];
    if (!mgr) return;
    SEL stop = NSSelectorFromString(@"stopLocationSimulation");
    if ([mgr respondsToSelector:stop]) {
        ((void(*)(id, SEL))objc_msgSend)(mgr, stop);
        LSLOG(@"已停止模拟");
    }
}

/// 诊断：把 CLSimulationManager 的方法和类型编码全列出来
- (NSString *)diagnostics {
    NSMutableString *out = [NSMutableString string];

    Class cls = NSClassFromString(@"CLSimulationManager");
    [out appendFormat:@"CLSimulationManager: %@\n", cls ? @"找到" : @"没找到"];
    if (!cls) return out;

    id mgr = [self simulationManager];
    [out appendFormat:@"实例: %@\n\n", mgr ? NSStringFromClass([mgr class]) : @"nil"];

    [out appendString:@"--- 实例方法（含类型编码）---\n"];
    unsigned int n = 0;
    Method *list = class_copyMethodList(cls, &n);
    for (unsigned int i = 0; i < n; i++) {
        SEL s = method_getName(list[i]);
        const char *e = method_getTypeEncoding(list[i]);
        [out appendFormat:@"  %s\n      %s\n",
            sel_getName(s), e ? e : "?"];
    }
    free(list);

    [out appendString:@"\n--- 类方法 ---\n"];
    unsigned int m = 0;
    Method *clist = class_copyMethodList(object_getClass(cls), &m);
    for (unsigned int i = 0; i < m; i++) {
        SEL s = method_getName(clist[i]);
        [out appendFormat:@"  %s\n", sel_getName(s)];
    }
    free(clist);

    return out;
}

@end
