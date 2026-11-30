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

/// 记录存储（NSUserDefaults）
@interface LSPlaceStore : NSObject

+ (instancetype)shared;

- (NSArray<LSPlace *> *)allPlaces;
- (void)addPlace:(LSPlace *)place;
- (void)removePlaceAtIndex:(NSUInteger)index;
- (void)renamePlaceAtIndex:(NSUInteger)index to:(NSString *)name;
- (void)clearAll;

@end

/// 定位调用封装
///
/// 这个 App 用 CLSimulationManager（私有类）模拟定位，
/// 关键方法名是 startLocationSimulation:longitude:。
///
/// 之前靠 selector 名字猜参数类型（两个 double 还是一个结构体），
/// 这个做法不可靠。现在改成运行时读 method_getTypeEncoding，
/// 从编码里直接看出参数是 d（double）还是 {...}（结构体），
/// 按真实签名调用。
@interface LSLocationDriver : NSObject

+ (instancetype)shared;

/// 是否可用的定位驱动
@property (nonatomic, readonly) BOOL available;

/// 最近一次调用的说明，失败时展示给用户
@property (nonatomic, copy, readonly) NSString *lastAttempt;

/// 切到指定坐标
- (BOOL)applyLatitude:(double)latitude longitude:(double)longitude;

/// 停止模拟
- (void)stop;

/// 诊断文本：CLSimulationManager 的全部方法与类型编码
- (NSString *)diagnostics;

@end

/// 地图选点
///
/// 手填经纬度对普通用户不友好——大部分人根本不知道自己的坐标。
/// 这里提供一个地图界面，点击或长按地图放置大头针，直接取坐标。
@interface LSMapPickerController : UIViewController

/// 选完回调，取消时不调用
@property (nonatomic, copy) void (^onPick)(double latitude, double longitude);

@end

NS_ASSUME_NONNULL_END
