# ActionButtonPlus

[English](#english) | [简体中文](#简体中文)

---

<a id="english"></a>

## English

**ActionButtonPlus** is a lightweight jailbreak tweak for Action Button devices (iPhone 15 Pro and newer, **iOS 17.0–17.3.1**, compatible with **iOS 18.x**), supporting both **rootless** and **roothide** (Dopamine / Bootstrap) jailbreaks.

While keeping Apple's native **Long Press** behavior intact, it adds **Double Press** and **Triple Press** triggers (no single press, avoiding accidental triggers) and executes actions directly through iOS's native `WFConfiguredStaccatoAction` catalog and `SBSystemActionControl` / `SBLinkSystemAction` pipeline — giving you the exact same Dynamic Island animations, haptics, sound, and screen-wake behavior as stock iOS.

### Features

- **Native Long Press + Double Press + Triple Press**:
  - Preserves your native Long Press action and all system behaviors.
  - Independent Double Press and Triple Press bindings (Double Press fires immediately on release if no Triple Press action is set).
  - Automatic pass-through when Camera capture or system physical-button override is active (zero shutter lag).
  - Configurable preview delay (default `120 ms`) to prevent the Dynamic Island preview from flashing during rapid multi-taps.
- **Integrated into Native Settings → Action Button**:
  - Embeds a frosted `Long Press | Double Press | Triple Press` segmented switcher and settings gear button directly in the native 3D Action Button settings screen.
  - Pick any native action (Silent Mode, Focus, Camera, Flashlight, Voice Memos, Translate, Magnifier, Shortcuts, Accessibility, etc.) using Apple's 3D carousel without touching your Long Press setup.
- **Dedicated PreferenceLoader Page (`Settings → ActionButtonPlus`)**:
  - Live SpringBoard injection & hardware button status, plus current Long / Double / Triple action summaries.
  - Quick jump to the corresponding slot in the native 3D Action Button page.
  - Adjustable multi-tap window, preview delay, custom Long Press duration, pocket suppression respect, screen-off/lock-screen execution rules, coaching suppression, and haptic feedback.

### Build (rootless & roothide)

Zero hardcoded `/var/jb` paths (`jbroot()` for roothide, `ROOT_PATH_NS()` for rootless).

- **roothide**:
  ```bash
  THEOS=~/theos-roothide make clean
  THEOS=~/theos-roothide make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide
  ```
- **rootless**:
  ```bash
  THEOS=~/theos make clean
  THEOS=~/theos make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
  ```

### Installation (Sileo / Zebra)

1. Install the `.deb` matching your jailbreak (`roothide` or `rootless`) via Sileo, Zebra, or `dpkg -i` followed by `sbreload`.
2. The tweak only injects into `com.apple.springboard` and `com.apple.Preferences`.
3. Configure in **Settings → Action Button** (top `Long | Double | Triple` switcher) or **Settings → ActionButtonPlus**.

### Project Structure

```text
ActionButtonPlus/
├── Tweak.x                         # SpringBoard multi-press state machine & SBLinkSystemAction executor
├── ActionButtonPlusSettings.x      # Native 3D Action Button settings integration & slot defaults routing
├── ActionButtonPlusPrefs.m         # PreferenceLoader bundle controller & runtime status UI
├── ABPCommon.h                     # Cross-process prefs, notifications & roothide/rootless path macros
├── ABPLoc.h                        # Bilingual UI localization (en / zh-Hans)
├── ABPLog.h                        # On-demand os_log / file logging helper
├── ABPPSSpec.h                     # Dynamic PSSpecifier builders
├── layout/                         # PreferenceLoader & PreferenceBundle resources
├── control                         # Debian / Sileo package metadata
└── Makefile                        # Dual roothide / rootless Theos build configuration
```

### License

Released under the [MIT License](LICENSE).

---

<a id="简体中文"></a>

## 简体中文

**ActionButtonPlus（动作多击）** 是一款面向配备物理动作按钮设备（iPhone 15 Pro 及更新机型，支持 **iOS 17.0–17.3.1**，兼容 **iOS 18.x**）的轻量越狱插件，同时支持 **rootless** 与 **roothide**（Dopamine / Bootstrap）越狱环境。

插件在完整保留苹果原生**长按**行为的基础上，新增**双击**与**三击**触发（刻意不提供单击，避免日常误触），并通过复用系统原生动作库（`WFConfiguredStaccatoAction`）与 `SBSystemActionControl` / `SBLinkSystemAction` 原生执行管线，实现与原生长按完全一致的灵动岛动画、音效、触感反馈与唤醒体验。

### 特性

- **原生长按 + 双击 + 三击**：
  - 完整保留原生长按操作与系统既有特性；
  - 支持双击、三击独立绑定；未设置三击时，双击抬手零等待即刻触发；
  - 前台相机接管或系统场景覆盖时自动直通，保持零快门延迟；
  - 可调预览延迟（默认 `120 ms`），避免快速连按时误闪出原生灵动岛预览。
- **深度融合原生「设置 → 动作按钮」3D 界面**：
  - 顶部导航栏嵌入毛玻璃分段控制器（`长按 | 双击 | 三击`）与设置入口图标；
  - 在「双击」或「三击」分页下使用苹果原生 3D 转盘挑选任意原生动作（静音模式、专注模式、相机、手电筒、语音备忘录、翻译、放大器、快捷指令、辅助功能等），独立持久化保存，绝不覆盖原生长按配置。
- **独立偏好设置页（`设置 → 动作多击` / `ActionButtonPlus`）**：
  - 实时展示 SpringBoard 注入与按钮探测状态，以及长按 / 双击 / 三击当前绑定动作；
  - 支持直接跳转至原生动作按钮对应配置分页；
  - 支持调整连击判定窗口、预览延迟、自定义长按时长、口袋防误触尊重、熄屏/锁屏执行策略、提示语抑制与触感反馈。

### 构建（同时支持 rootless 与 roothide）

代码中无任何硬编码 `/var/jb` 路径（roothide 使用 `jbroot()`，rootless 使用 `ROOT_PATH_NS()`）。

- **roothide**：
  ```bash
  THEOS=~/theos-roothide make clean
  THEOS=~/theos-roothide make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide
  ```
- **rootless**：
  ```bash
  THEOS=~/theos make clean
  THEOS=~/theos make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
  ```

### 安装（Sileo / Zebra）

1. 根据你的越狱环境选择对应的 `.deb`（`roothide` 或 `rootless`），通过 Sileo / Zebra 安装，或使用 `dpkg -i` 安装后执行 `sbreload`。
2. 本插件仅注入 `com.apple.springboard` 与 `com.apple.Preferences`，无需开启额外应用注入。
3. 前往 **设置 → 动作按钮**（顶部切换 `长按 | 双击 | 三击`）或 **设置 → 动作多击** 即可完成配置。

### 开源协议

基于 [MIT License](LICENSE) 开源。
