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

- (BOOL)applyLatitude:(double)latitude longitude:(double)longitude {
    id mgr = [self simulationManager];
    if (!mgr) {
        LSLOG(@"拿不到模拟管理器");
        return NO;
    }

    SEL twoDouble = NSSelectorFromString(@"startLocationSimulation:longitude:");
    SEL oneStruct = NSSelectorFromString(@"startLocationSimulation:");

    // 某些版本会先清空再追加，重复调用更稳
    SEL clear = NSSelectorFromString(@"clearSimulatedLocations");
    if ([mgr respondsToSelector:clear]) {
        ((void(*)(id, SEL))objc_msgSend)(mgr, clear);
    }

    if ([mgr respondsToSelector:twoDouble]) {
        // 按 selector 名，「:longitude:」是第二个 double
        ((void(*)(id, SEL, double, double))objc_msgSend)(mgr, twoDouble, latitude, longitude);
        LSLOG(@"已切换到 %.6f, %.6f（两参签名）", latitude, longitude);
        return YES;
    }

    if ([mgr respondsToSelector:oneStruct]) {
        CLLocationCoordinate2D coord = CLLocationCoordinate2DMake(latitude, longitude);
        ((void(*)(id, SEL, CLLocationCoordinate2D))objc_msgSend)(mgr, oneStruct, coord);
        LSLOG(@"已切换到 %.6f, %.6f（结构体签名）", latitude, longitude);
        return YES;
    }

    LSLOG(@"找不到可用的定位方法，列出方法：");
    unsigned int n = 0;
    Method *list = class_copyMethodList(object_getClass(mgr), &n);
    (void)list;
    free(list);
    LSLOG(@"CLSimulationManager 类方法数：%u", n);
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

- (NSValue *)currentCoordinate {
    // 原 App 把当前坐标存在自己的 UserDefaults 里，
    // 这里不侵入它，返回 nil 表示"未知"，由界面自己决定怎么显示
    return nil;
}

@end
