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

@end

/// 定位调用封装
///
/// 探针实测的方法列表：
///   - startLocationSimulation        （无参数）
///   - appendSimulatedLocation:       （一个坐标）
///   - clearSimulatedLocations
///   - stopLocationSimulation
///
/// 正确顺序：clear → append(坐标) → start。
@interface LSLocationDriver : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) BOOL available;
@property (nonatomic, copy, readonly) NSString *lastAttempt;

- (BOOL)applyLatitude:(double)latitude longitude:(double)longitude;
- (void)stop;

- (NSString *)diagnostics;

@end

NS_ASSUME_NONNULL_END
