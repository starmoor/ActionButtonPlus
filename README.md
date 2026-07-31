# ActionButtonPlus

[English](#english) · [截图](#截图--screenshots)

为 iPhone 动作按钮新增**双击**与**三击**触发，保留原生长按并深度融入系统原生 3D 设置界面。

### 兼容环境

- **设备**：iPhone 15 Pro 及更新配备动作按钮机型
- **系统**：iOS 17.0–17.3.1（兼容 iOS 18.x）
- **越狱**：roothide（`arm64e`）与 rootless（`arm64`）

### 特性

- **双击与三击触发** — 原生动作按钮仅支持单一长按；ActionButtonPlus 在保留原生长按的基础上，新增双击与三击，可分别绑定任意系统原生动作与快捷指令。
- **融入原生 3D 设置与体验** — 直接在「设置 → 动作按钮」顶部切换 `长按 | 双击 | 三击`，用系统原生 3D 转盘独立配置各槽位；触发时保持与原生长按一致的灵动岛动画、音效、触感与唤醒体验。
- **场景直通与手感微调** — 相机快门等系统接管场景自动直通，保持零延迟；预览延迟、自定义长按时长及熄屏/锁屏/口袋策略可在「设置 → 动作多击」中按习惯细调。

### 安装

- **Sileo / Zebra 源**：添加 `https://repo.rusti.cc/ios/`，按越狱类型安装 `ActionButtonPlus (roothide)` 或 `ActionButtonPlus (rootless)`。
- **GitHub Releases**：前往 [Releases](https://github.com/starmoor/ActionButtonPlus/releases) 下载对应架构的 `.deb`。

### 构建

架构与开发说明见 [ARCHITECTURE.md](ARCHITECTURE.md)。

```bash
export THEOS=~/theos-roothide
make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide   # 或 rootless
```

---

## English

[Screenshots](#截图--screenshots)

Adds **Double Press** and **Triple Press** triggers to the iPhone Action Button while preserving native Long Press and integrating seamlessly into Apple's 3D Action Button settings.

### Compatibility

- **Devices**: iPhone 15 Pro and newer (Action Button models)
- **iOS**: 17.0–17.3.1 (compatible with iOS 18.x)
- **Jailbreak**: roothide (`arm64e`) & rootless (`arm64`)

### Features

- **Double & Triple Press** — Stock iOS limits the Action Button to a single Long Press; ActionButtonPlus keeps Long Press intact and adds independent Double Press and Triple Press bindings for any native action or Shortcut.
- **Native 3D Settings & Execution** — Switch `Hold | Double | Triple` right at the top of **Settings → Action Button** using Apple's 3D carousel, with stock Dynamic Island animations, sound, haptics, and screen wake on every trigger.
- **Tuned for Everyday Use** — Automatic zero-lag pass-through for Camera shutter and system overrides, plus adjustable preview delay, Long Press duration, and screen-off/lock-screen/pocket controls in **Settings → ActionButtonPlus**.

### Installation

- **Sileo / Zebra**: Add `https://repo.rusti.cc/ios/` and install `ActionButtonPlus (roothide)` or `ActionButtonPlus (rootless)`.
- **GitHub Releases**: Download the `.deb` for your jailbreak from [Releases](https://github.com/starmoor/ActionButtonPlus/releases).

### Build

See [ARCHITECTURE.md](ARCHITECTURE.md) for developer documentation.

```bash
export THEOS=~/theos-roothide
make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide   # or rootless
```

---

## 截图 / Screenshots

<p align="center">
  <img src="screenshots/action-button-3d.png" width="280" alt="原生 3D 动作按钮界面" />
  &nbsp;&nbsp;
  <img src="screenshots/settings.png" width="280" alt="动作多击设置界面" />
</p>

## License

[MIT License](LICENSE) · [starmoordev@gmail.com](mailto:starmoordev@gmail.com)
