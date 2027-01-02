# MacBatteryGuard (简体中文)

[English](../README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · **简体中文**

**无需 root 或 `pmset disablesleep`，即可让编码代理在 MacBook 合盖时继续运行，同时防止长时间插电满电与高温加速电池老化。**

专为 **Apple Silicon MacBook（`arm64`，M1–M4+，macOS 14+ / Sequoia / Tahoe / 27+）** 打造的免费开源（MIT）原生 SwiftUI 菜单栏应用与 JSON CLI。默认 100% 离线、无遥测，支持 English、한국어、日本語、简体中文实时切换。

<p align="center">
  <img src="../Assets/screenshots/zh-awake.png" alt="MacBatteryGuard 防休眠页 (简体中文)" width="340" />
  <img src="../Assets/screenshots/zh-battery.png" alt="MacBatteryGuard 电池页 (简体中文)" width="340" />
</p>

---

## 安装方式

### 通过编码代理安装（应用 + 内置技能）

将以下指令粘贴到 Codex、Claude Code、OpenCode、Antigravity 或 Kiro：

```text
Install MacBatteryGuard and its bundled agent skill on my Mac. Follow https://raw.githubusercontent.com/bunnyloop7/MacBatteryGuard/main/docs/install-agent.md
```

### 通过 Homebrew 安装（推荐）

```zsh
brew install --cask bunnyloop7/tap/macbatteryguard
```

### 手动安装（`.dmg`）或源码编译

1. 前往 [GitHub Releases](https://github.com/bunnyloop7/MacBatteryGuard/releases/latest) 下载 `MacBatteryGuard-*-arm64.dmg`，将 `MacBatteryGuard.app` 拖入 `/Applications/`。
2. 当前发布包为 ad-hoc 签名（尚未接入付费 Apple Developer ID 公证），首次打开如遇 Gatekeeper 拦截，可在 **系统设置 → 隐私与安全性 → 仍要打开**，或在终端执行一次：
   ```zsh
   xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
   ```
3. **安装内置代理技能（可选）：**
   ```zsh
   npx skills add /Applications/MacBatteryGuard.app/Contents/Resources/Skills/macbatteryguard --skill macbatteryguard -g -a '*'
   ```
4. **源码编译（仅需 Command Line Tools，无需完整 Xcode）：**
   ```zsh
   swift run macbatteryguardd probe
   swift run macbatteryguardd selftest
   bash scripts/build-app.sh
   cp -R dist/MacBatteryGuard.app /Applications/
   ```

---

## 合盖防休眠与编码代理（无需管理员权限）

- **无特权合盖运行:** 使用 `caffeinate -ims` 与 IOKit 合盖休眠保持（`kPMSetClamshellSleepState`）及守护子进程，不修改全局 `pmset disablesleep`，停止或退出后自动恢复正常休眠。
- **自动检测代理活动:** 仅在 **Codex、Claude Code、Antigravity、OpenCode、Kiro** 真正运行任务时阻止休眠，忽略空闲窗口；同时支持监视应用、CPU 阈值（`30/50/70%`）、音频/通话及外接显示器触发。
- **过热与低电量自动保护:** 达到临界高温或低电量阈值（默认 `20%`）时自动停止防休眠。切勿将仍在运行的 MacBook 放入密闭包中。
- **实验功能 — 合盖屏幕常亮 + 0% 调暗（默认关闭、未经全机型实测）:** 供 GUI/浏览器代理按需开启；调暗前会将原亮度与显示器 UUID 写入磁盘，开盖、停止或重新打开应用时自动恢复（若用户已手动调高亮度则不覆盖；若崩溃后未重新启动应用，可按亮度加键手动恢复）。

### `awake` JSON CLI

通过当前用户专属套接字（`~/Library/Caches/com.bunnyloop7.mbg/app.sock`）与菜单栏应用通信，无需 Helper 或 root：

```zsh
CLI="/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd"

$CLI awake status --json
$CLI awake ensure 2h --json
$CLI awake preflight --json
$CLI awake stop --session <id> --json
$CLI awake schema
```

---

## 电池长寿命保护

| 一键护电方案 | 常驻电源 (60%) *(需 Helper)* | 移动兼顾 (80%) *(默认推荐)* |
| :--- | :--- | :--- |
| 充电上限 / Sailing | `60%`（`50–60%` Sailing） | `80%`（`70–80%` Sailing） |
| 温度保护 | 过热 `36°C` 暂停 / `33°C` 恢复（+ 可选低温保护 `<5°C`） | 同左 |
| Top Up（`100%`） | 一键临时充满，4小时后或拔电自动恢复 | 同左 |
| 休眠时充电 | 休眠期间暂停充电 | macOS 27+/固件安全上限维持 |

### 系统支持矩阵

| 功能 | macOS 27+（无 Helper） | macOS 27+ + Helper | macOS 26 及以下 + Helper |
| :--- | :--- | :--- | :--- |
| 合盖防休眠 · 代理自动检测 · `awake` CLI | 支持 | 支持 | 支持 |
| 充电上限 | `80%–100%` | `50%–100%` | `50%–100%`（SMC 直接控制） |
| Top Up（自动恢复） | 支持 | 支持 | 支持 |
| Sailing · 温度保护 · 暂停 · 放电 · 校准 · 电源模式 | 不支持 | 支持 | 支持 |

---

## 隐私、路线图与卸载

- **默认离线:** 无遥测、无后台联网。设置页的 **检查更新** 仅在点击时查询一次 GitHub Releases。
- **签名与控制中心路线图:** 当前使用 CLT 独立编译与 ad-hoc 签名；付费 Apple Developer ID 签名公证、调用方代码签名校验 IPC 与 macOS 27+ 控制中心开关（需要 Team ID 与 App Groups 权限）计划在后续正式签名版本中提供。
- **完全卸载:** 如安装了可选 Helper，请先在 **设置 → 扩展控制 (Helper) → 卸载** 中移除，然后执行 `brew uninstall --cask macbatteryguard`（或将应用移至废纸篓）；可选清理 `rm -rf ~/Library/Application\ Support/MacBatteryGuard ~/Library/Caches/com.bunnyloop7.mbg`。
