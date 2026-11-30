//
//  LSHistory.h
//  虚拟定位 —— 多位置历史记录插件
//
//  目标 App：com.mika.LocationSimulation（虚拟定位 1.3.7）
//
//  设计取舍：
//
//  1. 不改原 App 的界面文件，也不 hook 它的业务方法。
//     只在自己的窗口层上加一个悬浮按钮，出问题删掉插件即恢复。
//
//  2. 不依赖 CydiaSubstrate。
//     原包虽然带了 Substrate，但 TrollFools 注入时可能不加载它；
//     这里统一用 Objective-C runtime 的 method_exchangeImplementations，
//     少一个外部依赖，少一处失败点。
//
//  3. 坐标存 NSUserDefaults，跟原 App 的 LSUserDefaultsManager 分开命名空间，
//     互不干扰。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreLocation/CoreLocation.h>
#import <math.h>

NS_ASSUME_NONNULL_BEGIN

/// 日志前缀，方便在 Console.app 里过滤
#define LSLOG(fmt, ...) NSLog(@"[LSHistory] " fmt, ##__VA_ARGS__)

/// 一条坐标记录
@interface LSPlace : NSObject <NSSecureCoding>

@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) double latitude;
@property (nonatomic, assign) double longitude;
@property (nonatomic, strong) NSDate *createdAt;

+ (instancetype)placeWithName:(NSString *)name
                     latitude:(double)latitude
                    longitude:(double)longitude;

/// "31.2304, 121.4737"
- (NSString *)coordinateText;

@end

/// 读取原 App 的收藏夹
///
/// 不自己另存一份：直接读 UserDefaults 的 `datas` 键。
/// 你在原 App 里的位置，这里立刻就能看到。
@interface LSAppPlaces : NSObject

+ (instancetype)shared;

/// 有备注的位置（remark 不是「无」），同类坐标自动去重
- (NSArray<LSPlace *> *)namedPlaces;

/// 原始记录总条数，用于提示
- (NSUInteger)totalCount;

- (void)reload;

/// 把指定那条记录的 faking 标成「正在模拟」
///
/// 探针 v4 两份快照对比：
///   原功能操作后 faking=1 的条数 = 1
///   插件操作后   faking=1 的条数 = 12（我当时按坐标准确匹配的 bug）
/// 那个坐标有 12 条重复记录，原 App 只标其中一条。
///
/// 所以这里优先按「坐标 + 备注」匹配，匹配不到才按坐标取第一条。
/// 只标一条。
- (void)markFakingLatitude:(double)latitude longitude:(double)longitude;

/// 同上，但额外用备注精确匹配
- (void)markFakingLatitude:(double)latitude
                 longitude:(double)longitude
                    remark:(NSString *)remark;

@end

/// 定位调用封装
///
/// 这里放弃「自己调系统私有类」的做法，改成优先调用原 App 自己的
/// GPSManager startLocationSimulation:longitude: ——
/// 那是它点「开始定位」时走的同一条路径，参数语义、坐标转换
/// 都由它自己处理，不用我猜。
///
/// 之前的教训：CLSimulationManager 只有无参数的 startLocationSimulation
/// 和 appendSimulatedLocation:，我按方法名猜了个 startLocationSimulation:longitude:
/// 去调，虽然编译通过，但行为和数据都对不上。
@interface LSLocationDriver : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) BOOL available;
@property (nonatomic, copy, readonly) NSString *lastAttempt;

/// 经纬度是否互换再传
///
/// 原 App 存的是 lo（经度）在前、la（纬度）在后，
/// 它的方法签名是 startLocationSimulation:longitude: ——
/// 第一个参数名没写，有可能是经度。留个开关实测。
@property (nonatomic, assign) BOOL swapCoordinates;

- (BOOL)applyLatitude:(double)latitude longitude:(double)longitude;

/// 同上，但带上备注名 —— 用于在 datas 里精确匹配那一条
///
/// 同一个坐标在原 App 里可能有多条重复记录（备注「无」的那些），
/// 只按坐标匹配会把它们全标成 faking=1，原 App 只标一条。
- (BOOL)applyLatitude:(double)latitude
            longitude:(double)longitude
               remark:(NSString *)remark;
- (void)stop;

/// 是否正在模拟（自己维护，供界面显示）
@property (nonatomic, readonly) BOOL isSimulating;

- (NSString *)diagnostics;

@end

NS_ASSUME_NONNULL_END
