# ActionButtonPlus Architecture & Developer Guide

本文档面向后续开发者与 AI 助手，用于快速定位代码、排查 Hook 冲突、理解跨进程边界与真机排障入口。

---

## 1. 进程与产物边界

打包为一个 `.deb`，按进程职责拆分为两个独立 dylib 与一个 PreferenceBundle：

| 产物 | Filter / 加载目标 | 职责 |
| --- | --- | --- |
| `ActionButtonPlus.dylib` | `Bundles: com.apple.springboard` | 硬件动作按钮多击状态机、原生长按/双击/三击执行、场景接管直通、自定义长按时长、状态位掩码广播与按需诊断快照 |
| `ActionButtonPlusSettings.dylib` | `Bundles: com.apple.Preferences` | 原生 3D「动作按钮」界面导航栏融合（`长按 \| 双击 \| 三击` + 齿轮入口）及槽位偏好透明路由 |
| `ActionButtonPlusPrefs.bundle` | `com.apple.Preferences`（PreferenceLoader） | 独立设置页：SpringBoard 注入状态轮询、槽位摘要与直达跳转、多击参数与防误触调节 |

---

## 2. 目录地图与模块职责

```text
actiontap/
├── Makefile                                  # Theos 构建配置（双 scheme 自动识别，头文件搜索路径含 src/*）
├── control                                   # Debian 包元数据（roothide 打包阶段自动派生 .roothide 包名）
├── diag.sh                                   # 真机诊断与控制脚本（运行快照、远程开关 debugLog、拉取日志）
├── ActionButtonPlus.plist                    # SpringBoard Filter
├── ActionButtonPlusSettings.plist            # Preferences Filter
├── ARCHITECTURE.md                           # 本文件（架构地图、Hook 清单与数据边界）
├── README.md                                 # 面向用户的功能、截图与安装说明
├── screenshots/
│   └── action-button-3d.jpg                  # 原生 3D「动作按钮」融合界面截图
├── layout/                                   # PreferenceBundle Info.plist/图标与 PreferenceLoader 入口
└── src/
    ├── Shared/                               # 跨进程共享协议、编解码与本地化
    │   ├── ATCommon.{h,m}                    # 域名/通知名/偏好键/状态位、CFPreferences 跨进程读写、安全 Ivar 探测、WFConfiguredStaccatoAction 编解码
    │   ├── ATLog.h                           # 轻量 os_log([ActionButtonPlus]) + 按需滚动文件日志（仅 debugLog 开启时输出）
    │   └── ATLoc.{h,m}                       # 中英本地化（ATLoc）、语言切换器与关于弹窗（仅 Preferences 侧编译）
    ├── SpringBoard/                          # SpringBoard 多击引擎与薄胶水 Hook
    │   ├── ATMultiTapEngine.{h,m}            # 多击状态机、SBSystemAction 构造/缓存、场景/熄屏/锁屏守卫、原子重放、按需诊断快照
    │   └── Tweak.x                           # 薄胶水：SBRingerHardwareButton / SBHIDButtonStateArbiter / SBSystemActionControl / SBSystemAction / DataSource Hook
    ├── Settings/                             # 原生 3D「动作按钮」设置融合与槽位路由
    │   ├── ATSlotStoreRouter.{h,m}           # 双击/三击槽位 ↔ com.apple.springboard Staccato 键透明读写路由
    │   ├── ATNativeOverlayController.{h,m}   # 导航栏分段控制器、齿轮跳转、槽位安全切换与退出延迟归位
    │   └── SettingsHooks.x                   # 薄胶水：NSUserDefaults / CFPreferences / ActionButtonSettings Bundle Hook
    └── Prefs/                                # PreferenceLoader 独立设置页
        ├── ATPSSpecHelper.h                  # Preferences.framework 私有运行时安全封装（PSSpecifier 构造、属性读写、Super IMP）
        └── ActionButtonPlusPrefsController.{h,m} # 主设置页控制器（NSPrincipalClass = ActionButtonPlusPrefsListController）
```

---

## 3. Hook 清单（冲突排查表）

### `ActionButtonPlus.dylib` → `com.apple.springboard`

| 源文件 | 目标类 / 运行时对象 | Hook 方法 | 方式 |
| --- | --- | --- | --- |
| `Tweak.x` | `SBRingerHardwareButton` | `-initWithSystemActionControl:suppressionManager:`, `-setHardwareButtonCoordinator:`, `-performActionsForButtonDown:`, `-performActionsForButtonLongPress:`, `-performActionsForButtonUp:`, `-cancelHardwareButtonPress` | `MSHookMessageEx` |
| `Tweak.x` | `SBHIDButtonStateArbiter` | `-setLongPressTimeout:`, `-downTime` | `MSHookMessageEx` |
| `Tweak.x` | `SBSystemActionControl` | `-systemActionCoachingController:canPresentCoachingForAction:` | `MSHookMessageEx` |
| `Tweak.x` | `SBSystemAction` | `-shouldBePerformedWhenSuppressed` | `MSHookMessageEx` |
| `Tweak.x` | `SBSystemActionAbstractDataSource`（运行时实际实现子类） | `-selectedSystemAction` | 动态定位声明类后 `MSHookMessageEx` |

### `ActionButtonPlusSettings.dylib` → `com.apple.Preferences`

| 源文件 | 目标类 / C 符号 | Hook 方法 / 函数 | 方式 |
| --- | --- | --- | --- |
| `SettingsHooks.x` | `NSUserDefaults` | `-initWithSuiteName:`, `-objectForKey:`, `-dataForKey:`, `-stringForKey:`, `-setObject:forKey:`, `-setURL:forKey:`, `-setValue:forKey:`, `-removeObjectForKey:` | `MSHookMessageEx` |
| `SettingsHooks.x` | CoreFoundation C API | `CFPreferencesCopyAppValue`, `CFPreferencesCopyValue`, `CFPreferencesSetAppValue`, `CFPreferencesSetValue`, `CFPreferencesSetMultiple` | `MSHookFunction` |
| `SettingsHooks.x` | `ActionButtonSettings`（Bundle 加载后） | `-viewDidLoad`, `-viewWillAppear:`, `-viewWillDisappear:` | `MSHookMessageEx` |

---

## 4. 快速定位表（改什么去哪找）

| 修改场景 | 直接打开的文件 |
| --- | --- |
| 偏好键、参数范围/默认值、跨进程通知名、状态位掩码 | `src/Shared/ATCommon.h` |
| Staccato 动作归档编解码、动作展示名与回退翻译 | `src/Shared/ATCommon.m` |
| 多击状态机、预览延迟、场景/相机直通、熄屏/锁屏守卫、原子重放、诊断快照 | `src/SpringBoard/ATMultiTapEngine.m` |
| SpringBoard 目标类与动态 DataSource Hook 安装 | `src/SpringBoard/Tweak.x` |
| 双击/三击槽位读写重定向、防覆盖与 `CFPreferencesSetMultiple` 分流 | `src/Settings/ATSlotStoreRouter.m` |
| 原生 3D 界面分段栏样式、切槽重建子控制器、延迟归位逻辑 | `src/Settings/ATNativeOverlayController.m` |
| Preferences 侧 `NSUserDefaults` / `CFPreferences` / Bundle Hook 安装 | `src/Settings/SettingsHooks.x` |
| 独立设置页条目、滑块步进、状态轮询、原生界面跳转 | `src/Prefs/ActionButtonPlusPrefsController.m` |
| 语言切换器与关于弹窗 | `src/Shared/ATLoc.m` |
| 真机状态诊断与日志控制 | `diag.sh`、`src/Shared/ATLog.h` |

---

## 5. 数据、隔离与 Hook 安全边界

1. **原生长按配置零污染**：双击与三击动作全部持久化在独立域 `com.starmoor.actionbuttonplus` 中；仅当原生 3D 界面处于「双击 / 三击」分段时，`ATSlotStoreRouter` 才拦截 `com.apple.springboard` 下的 `SBSystemActionConfiguredActionArchive` 与 `SBSystemActionSelectedSectionIdentifier`。
2. **异步落盘防串写**：系统原生 `ActionStore` 的保存任务是异步的。切槽时必须先在旧槽位下卸载旧子控制器再切换槽位；退出页面（pop/dismiss）时延迟 `1.2s` 再归位至 `ATSlotLong`，避免未落盘的写入串回原生长按。
3. **无覆盖选区返回 `nil`**：读取未设置槽位的 `SBSystemActionSelectedSectionIdentifier` 时必须返回 `nil` 而非 `@"Nothing"`，否则系统 `ActionStore` 会覆写已保存的 Archive。
4. **原子重放防重入**：触发双击/三击时，先清理残留的 `_systemActionPreviewingAssertion`，在 `gBypassHook + gTemporaryOverrideAct` 保护下按序重放 `Down → LongPress → Up` 并在 `@finally` 还原，复用系统原生灵动岛动画、音效与触感。
5. **roothide / rootless 路径统一**：全程不硬编码 `/var/jb`，统一通过 `AT_JBROOT()`（roothide 走 `jbroot()`，rootless 走 `ROOT_PATH_NS()`）；偏好读取先查 `cfprefsd` 内存并按需回退 jbroot plist，规避 SpringBoard 与 Preferences 间 `HOME` 路径差异。
6. **UI 零入 SpringBoard**：`ATLoc.{h,m}` 仅编译进 `ActionButtonPlusSettings` 与 `ActionButtonPlusPrefs`，不进入 `SpringBoard` 进程。

---

## 6. 诊断与真机观测

- **零磁盘常驻状态位**：Darwin 通道 `com.starmoor.actionbuttonplus.state` 实时广播 64-bit 状态位（存活/总开关/硬件按钮挂载/双击与三击就绪）。
- **按需 JSON 快照**：发送 `com.starmoor.actionbuttonplus.diag`，SpringBoard 立即导出当前内存生效配置、双击/三击已解析动作名、Hook 挂载状态、状态机变量及最近一次按键决策原因（如 `exec_double`、`passthrough_scene_override`、`blocked_locked`）至 `AT_JBROOT("/tmp/actionbuttonplus_diag.json")`。

```bash
# 查看 Darwin 状态位与 SpringBoard 内存运行快照
bash /Users/natexu/MyProjects/iOS/tweaks/actiontap/diag.sh

# 远程开关调试日志并触发热重载
bash /Users/natexu/MyProjects/iOS/tweaks/actiontap/diag.sh --debug on
bash /Users/natexu/MyProjects/iOS/tweaks/actiontap/diag.sh --debug off

# 拉取滚动文件日志与最近 5 分钟 os_log
bash /Users/natexu/MyProjects/iOS/tweaks/actiontap/diag.sh --logs
```

---

## 7. 构建

```bash
export THEOS=~/theos-roothide
make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide   # arm64e
make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless   # arm64
```
