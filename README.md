# 虚拟定位 · 多位置历史记录插件

给「虚拟定位」（`com.mika.LocationSimulation`）加一个**位置收藏夹**：
把常用坐标存下来，点一下直接切过去，不用每次重新在地图上选。

用 TrollFools 注入，**不改原 App，不改 IPA**。

---

## 一、解决什么问题

原 App 每次模拟定位都要重新操作：

```
长按地图 → 选点 → 确认 → 开始模拟
```

如果上班、回家、出差几个位置来回切，每次都要重复一遍。

**装上这个插件后**：

```
点右下角蓝色按钮 → 点「公司」→ 立刻切过去
```

---

## 二、两个产物

| 文件 | 用途 |
| --- | --- |
| `LSProbe-<提交号>.dylib` | **探针版**。启动后弹出诊断面板，不改原界面 |
| `LSHistory-<提交号>.dylib` | **正式版**。悬浮按钮 + 位置列表 |

**直接下载 dylib 就行，不用解压。** TrollFools 是从「文件」里挑 dylib 注入的。

**先装探针版**，确认 App 能正常启动，再换正式版。出问题好定位。

> **不需要连电脑看日志。** 探针版启动 2 秒后会在手机上直接弹出一个全屏文本面板，
> 把探测结果全列出来，截图就行。内容同时写一份到 App 沙盒的 Documents/lsprobe.log。

---

## 三、怎么用

### 1. 装探针版验证

TrollFools → 选「虚拟定位」→ 注入 `LSProbe-arm64.dylib` → 打开 App

**App 应该正常启动、界面和原来完全一样。**

然后看日志（TrollFools 里有，或者连 Console.app 过滤 `[LSProbe]`）：

```
===== 探针已加载 =====
bundle: com.mika.LocationSimulation
version: 1.3.7 (3)
device: 16.5.1

CLSimulationManager: 找到 ✅
--- 类方法 (N) ---
  + defaultManager
  + ...
--- 实例方法 (M) ---
  - startLocationSimulation:longitude:
  - stopLocationSimulation
  ...
===== 探针结束，App 可正常使用 =====
```

**这一步会顺便告诉我这个类的真实方法列表**，比我静态分析更准。

看到「探针结束」这几个字，说明注入完全正常，可以换正式版了。

如果面板没弹出来，App 沙盒里还有一份 Documents/lsprobe.log，用 Filza 打开：
/var/mobile/Containers/Data/Application/<UUID>/Documents/lsprobe.log

### 2. 换成正式版

TrollFools 里先卸载探针，再注入 `LSHistory-arm64.dylib`。

打开 App，右下角出现蓝色圆形按钮：

```
                          ╭──╮
                          │ ★│   ← 点这里
                          ╰──╯
```

点开是位置列表，右上角 + 进入地图选点：

`
在地图上点一下 → 放下大头针 → 点「用这个位置」
→ 自动反查地名作为默认名称 → 保存
`

点开是位置列表：

```
┌────────────────────────────┐
│ 关闭        我的位置        + │
├────────────────────────────┤
│ 公司                       │
│   31.230400, 121.473700    │
├────────────────────────────┤
│ 家                         │
│   30.274100, 120.155100    │
└────────────────────────────┘
```

### 3. 增删改

| 操作 | 做法 |
| --- | --- |
| **添加** | 右上角 `+` → **在地图上点选位置** → 起个名字 |
| **切换** | 点某一行，立刻模拟到该位置 |
| **改名** | 左滑那一行 → 「改名」 |
| **删除** | 左滑那一行 → 「删除」 |

---

## 四、数据存在哪

`NSUserDefaults`，key 是 `lsHistory.places.v1`，**和原 App 的存储分开**。

- 卸载 App 会一起清掉
- 不联网，不上传
- 原 App 自己的记录不受影响

---

## 五、已知限制

| 限制 | 原因 |
| --- | --- |
| 添加位置要靠地图选点 | 读不到原 App 的当前坐标，所以不能「一键收藏当前位置」 |
| 只能存点，不能存路线 | 路线模拟要另做 |
| 不支持 iOS 13 以下的图标 | 用 SF Symbol，13 以下退化成 ★ |

---

## 六、编译

推到 `main` 自动编译，产物发到 Releases。

本地编译需要 macOS + Xcode：

```bash
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun --sdk iphoneos clang -arch arm64 \
  -miphoneos-version-min=14.0 -isysroot "$SDK" \
  -dynamiclib -fobjc-arc -O2 \
  -framework Foundation -framework UIKit -framework CoreLocation \
  -install_name "@rpath/LSHistory.dylib" \
  -o LSHistory-arm64.dylib src/LSHistory.m src/LSHistoryHook.m
```

**不需要签名**，TrollFools / TrollStore 会处理。

---

## 七、原理

这个 App 用私有类 `CLSimulationManager` 做定位模拟：

```objc
[startLocationSimulation:longitude:]   // 传经纬度
[stopLocationSimulation]               // 停止
[appendSimulatedLocation:]             // 追加路径点
[clearSimulatedLocations]              // 清空
```

它靠 `com.apple.locationd.simulation` 这个 entitlement 拿到权限——普通 App 拿不到，只有 TrollStore 装的才行。

插件只是**复用它已经拿到的权限**，调用同一个方法，没有提权行为。

---

## 八、免责

个人使用。**不分发、不商用。**

原 App 是别人的付费软件，本插件只在你自有授权范围内补充功能。
