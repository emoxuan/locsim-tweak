#import "LSHistory.h"
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - 读取原 App 的收藏夹

/// 原 App 把位置列表存在 UserDefaults 的 `datas` 键里
///
/// 探针实测出来的结构（48 条示例）：
///   datas = [
///     { la = 32.877135, lo = 120.161367, faking = "1",
///       remark = "梓辛村村委会", uid = "074D28D5-...", date = "" },
///     ...
///   ]
///
/// 注意：原 App 每模拟一次就追加一条，从不按坐标去重，
/// 所以大量记录的坐标完全相同、remark 都是「无」。
///
/// 本插件不再自己存一份，直接读它 ——
/// 你在原 App 里加的位置，这里立刻能看到。
@interface LSAppPlaces : NSObject

+ (instancetype)shared;

/// 有备注的位置（remark 不是「无」且非空），按原顺序
- (NSArray<LSPlace *> *)namedPlaces;

/// 全部记录条数，用于界面提示
- (NSUInteger)totalCount;

- (void)reload;

@end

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
            LSLOG(@"找不到 CLSimulationManager");
        } else {
            LSLOG(@"CLSimulationManager 已就绪");
        }
    }
    return self;
}

- (BOOL)available {
    return _simClass != nil;
}

/// CLSimulationManager 没有 defaultManager/sharedManager，
/// 实例是这个点号类自己 new 出来的（探针确认三个单例方法都不存在）。
- (id)simulationManager {
    if (!_simClass) return nil;
    return ((id(*)(id, SEL))objc_msgSend)(_simClass, @selector(new));
}

/// 按真实 API 顺序切位置
///
/// 探针打出来的方法列表说明真相：
///   - startLocationSimulation      ← 无参数
///   - appendSimulatedLocation:     ← 收一个坐标
///   - clearSimulatedLocations
///   - stopLocationSimulation
///
/// 所以正确顺序是：clear → append(坐标) → start。
/// 之前我调的 startLocationSimulation:longitude: 根本不存在，
/// 属于凭方法名猜测，是错的。
- (BOOL)applyLatitude:(double)latitude longitude:(double)longitude {
    id mgr = [self simulationManager];
    if (!mgr) {
        _lastAttempt = @"拿不到 CLSimulationManager 实例";
        LSLOG(@"%@", _lastAttempt);
        return NO;
    }

    SEL clear  = NSSelectorFromString(@"clearSimulatedLocations");
    SEL append = NSSelectorFromString(@"appendSimulatedLocation:");
    SEL start  = NSSelectorFromString(@"startLocationSimulation");

    if (![mgr respondsToSelector:append] || ![mgr respondsToSelector:start]) {
        _lastAttempt = @"缺少 appendSimulatedLocation: 或 startLocationSimulation";
        LSLOG(@"%@", _lastAttempt);
        return NO;
    }

    // 1. 清掉旧点
    if ([mgr respondsToSelector:clear]) {
        ((void(*)(id, SEL))objc_msgSend)(mgr, clear);
    }

    // 2. 追加新坐标
    CLLocationCoordinate2D coord = CLLocationCoordinate2DMake(latitude, longitude);
    CLLocation *loc = [[CLLocation alloc] initWithLatitude:coord.latitude
                                                 longitude:coord.longitude];

    // 看类型编码确认它要 CLLocation 还是结构体
    Method m = class_getInstanceMethod([mgr class], append);
    const char *enc = m ? method_getTypeEncoding(m) : NULL;
    NSString *encStr = enc ? [NSString stringWithUTF8String:enc] : @"";
    BOOL takesStruct = [encStr containsString:@"{"];

    if (takesStruct) {
        ((void(*)(id, SEL, CLLocationCoordinate2D))objc_msgSend)(mgr, append, coord);
        _lastAttempt = @"append(结构体)";
    } else {
        ((void(*)(id, SEL, id))objc_msgSend)(mgr, append, loc);
        _lastAttempt = @"append(CLLocation)";
    }
    LSLOG(@"%@ 编码=%@", _lastAttempt, encStr);

    // 3. 启动
    ((void(*)(id, SEL))objc_msgSend)(mgr, start);
    LSLOG(@"已启动模拟 %.6f, %.6f", latitude, longitude);

    _lastAttempt = [NSString stringWithFormat:@"已切换（%@）", _lastAttempt];
    return YES;
}

- (void)stop {
    id mgr = [self simulationManager];
    if (!mgr) return;
    SEL stop = NSSelectorFromString(@"stopLocationSimulation");
    if ([mgr respondsToSelector:stop]) {
        ((void(*)(id, SEL))objc_msgSend)(mgr, stop);
        LSLOG(@"已停止");
    }
}

- (NSString *)diagnostics {
    NSMutableString *out = [NSMutableString string];
    Class cls = NSClassFromString(@"CLSimulationManager");
    [out appendFormat:@"CLSimulationManager: %@\n\n", cls ? @"找到" : @"没找到"];
    if (!cls) return out;

    [out appendFormat:@"datas 原始条数: %lu\n",
        (unsigned long)[[LSAppPlaces shared] totalCount]];
    [out appendFormat:@"有备注且去重后: %lu\n\n",
        (unsigned long)[[LSAppPlaces shared] namedPlaces].count];

    [out appendString:@"--- 实例方法（含类型编码）---\n"];
    unsigned int n = 0;
    Method *list = class_copyMethodList(cls, &n);
    for (unsigned int i = 0; i < n; i++) {
        const char *e = method_getTypeEncoding(list[i]);
        [out appendFormat:@"  %s\n      %s\n", sel_getName(method_getName(list[i])), e ? e : "?"];
    }
    free(list);
    return out;
}

@end
