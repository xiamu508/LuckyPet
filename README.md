<div align="center">

# LuckyPet

**macOS 原生桌宠 + 定时久坐提醒**

Swift / AppKit 原生实现 · Apple Liquid Glass 界面 · 106 段透明动画 · 全程本地运行、不联网

<img src="docs/status-panel.png" width="420" alt="LuckyPet 菜单栏控制面板">

</div>

---

## 这是什么

一只常驻桌面的小女仆，到点会喊你起来活动。

和常见的桌宠实现不同，本项目**不是**打包 Electron 或 Python 运行时，而是用 Swift + AppKit
直接写成原生 `.app`：透明无边框非激活面板、AVFoundation 硬件解码带 Alpha 通道的 HEVC 动画、
自绘气泡、Apple Liquid Glass 风格状态栏浮层与设置窗口。当前发布版本使用 **1280×720** 动画素材，安装包约 **373 MiB**。

在原版桌宠之上，本项目完整集成了：
- **定时久坐提醒**：固定间隔循环、可编辑文案池、午休/夜间免打扰、锁屏自动静默与超时重置、临时暂停、今日计数
- **跨空间与全屏窗口跟随（v1.5.3 修复增强）**：基于非激活浮动 `NSPanel`，支持隐藏/重新显示、长时间锁屏解锁、休眠唤醒与多 Space / 全屏应用切换后的自动重附着与动画恢复
- **外设与蓝牙电量监控**：支持鼠标、蓝牙键盘、手柄、耳机电量展示与低电量提醒
- **本地账号槽位与凭证保留**：支持 Antigravity 与 Gemini 桌面版快捷切换与本地备份防掉登

## 功能

### 提醒

- 固定间隔循环，默认 **45 分钟**，可调 1–240 分钟（另有 25 / 45 / 60 / 90 快捷按钮）
- 提醒文案池，每行一条，每次随机显示一条，可自行增删
- 免打扰时段：午休 + 夜间，各自独立开关与起止时间
- 锁屏 / 息屏 / 休眠期间自动静默暂停计时，离开达到 5 分钟后解锁自动重新计时
- 临时暂停 15 / 30 / 60 / 120 分钟，或「本轮重新计时」
- 触发时：桌宠自动附着到当前活跃桌面/全屏空间，放大并移动到当前屏幕中央播放随机动作；动作播放完毕后回到原位，头顶气泡默认显示 25 秒，并可同时发送系统通知和提示音
- 菜单栏实时显示「下次提醒 X:XX 后」「今日已提醒 N 次」

### 桌宠与桌面跟随

| 操作 | 效果 |
|---|---|
| 单击 | 摸头：回应动画 + 随机傲娇台词（点击不抢占当前应用焦点） |
| 按住拖动 | 拎起来，窗口跟随鼠标，支持跨屏拖动 |
| 快速甩动后松手 | 抛物线飞出，撞屏幕边缘反弹，落地恢复待机 |
| 拖到屏幕四边后松手 | 可把角色放在屏幕边缘或角落，持续显示，不自动吸入隐藏 |
| 右键 | 摸头 / 立即提醒 / 暂停 30 分钟 / 账号切换 / 设置 / 分配显示器 / 隐藏 / 退出 |
| 空闲 22–45 秒 | 随机表演一段动作（89 段素材） |
| 菜单栏浮层 / 设置 | 一键「隐藏桌宠 / 显示桌宠」、缩放大小、始终置顶、分配显示器 |
| 隐藏后显示 / 锁屏恢复 | 隐藏时自动暂停解码节省资源；重新显示或锁屏唤醒、切换 Space / 全屏窗口时自动重附着至当前活跃界面并恢复播放 |
| 多显示器分配 | 可固定到指定显示器，或选择「跟随桌宠当前屏幕」（隐藏后显示时自动跟随当前鼠标所在屏幕） |

### 设备与电量（可选）

- 从菜单栏浮层、右键菜单的「设备与电量…」或设置里的「选择 / 连接设备…」打开统一面板，查看鼠标、蓝牙键盘、手柄、耳机等设备，点击「显示电量」选择菜单栏显示的设备并自动记住选择。
- 已配对蓝牙设备可以点击「连接」；附近 BLE 外设可以主动扫描后连接，扫描 12 秒后自动结束。新耳机、经典蓝牙键盘和手柄的配对、音频 / HID 服务由面板中的「系统蓝牙设置…」完成。
- 电量来源包括 macOS 蓝牙报告、系统 HID 电量、标准 BLE 电池服务（180F / 2A19）及 GameController 手柄电量。设备不提供电量时明确显示未知，不伪造为 0%。
- 耳机支持分别显示左耳、右耳、充电盒电量；菜单栏取左右耳较低值，只有充电盒电量时不会冒充耳机读数。仅通过 GameController 识别的手柄会标注「本次连接」，重新连接后可能需要重新选择。
- 保留 MCHOSE A5 Pro Max 有线 / 2.4G 鼠标与 MCHOSE G87 V3 键盘专用 HID 读取；专用设备按周期刷新，通用蓝牙每分钟同步，支持通知的 BLE 设备自动推送。
- 开启电量后菜单栏鱼形图标下方显示所选设备的百分比；悬停可查看设备名、更新时间和错误原因。断连后已有读数变浅并标注「上次读数」，新选设备没有读数时显示「—」。
- 默认开启「所有已连接设备电量 ≤30% 时通知」（不限于菜单栏选中设备）：任一已连接且未充电的设备电量降至 30% 及以下时，菜单栏图标会变为红色，并发送系统通知同时弹出桌宠提醒；电量回升至 35% 以上（或充电超过 30%）后再重新触发，避免临界值抖动刷屏。
- 同时关闭菜单栏电量显示、低电量通知且关闭设备面板后停止刷新和扫描；仅使用原有专用鼠标且关闭低电量通知时不会初始化蓝牙。

### 账号与登录状态（可选）

- **Antigravity**：保留本地登录凭证、自动备份与恢复，支持在 App / IDE / CLI 目标间快速切换账号；可关闭 AM 后台运行，不查询额度。
- **Gemini 桌面版**：识别本地登录槽位，使用 `0600` 权限快照防止掉登，支持槽位切换、改名、启动与恢复；不读取钥匙串、不查询额度。
- 所有账号数据仅保存在本机，不随源码或安装包分发。

## 系统要求

- macOS 13 或更高
- Apple Silicon（arm64）**已实机验证**；Intel 未验证，理论上可自行编译
- 系统通知需手动授权（首次启动会弹窗）

## 安装

### 方式一：下载预编译版本

从 [GitHub Releases（v1.5.3）](https://github.com/xiamu508/LuckyPet/releases/tag/v1.5.3) 下载 720p 单文件安装包：

```text
LuckyPet-1.5.3-arm64-720p.zip
```

ZIP 约 **373 MiB**，无需分卷：

```bash
unzip LuckyPet-1.5.3-arm64-720p.zip
```

ZIP SHA-256（可选核对）：

```text
364021bb9ccf7a8de4e5edb423ba81f7287a42182dbd07961c79e7479898da87
```

把解压出的 `LuckyPet.app` 拖到「应用程序」文件夹。首次打开需 **右键 → 打开**（本项目使用 ad-hoc 签名，未做 Apple 公证）。

### 方式二：从源码构建（v1.5.3）

仓库包含最新 **v1.5.3**（Build 11）完整 Swift 源码。构建需要：

- Xcode 命令行工具（Swift 5 / Swift 6+）
- 本地准备 `Assets/clips/`（或通过环境变量 `LUCKY_PET_CLIPS_DIR` 指定），内容为 1280×720 的 HEVC with Alpha 动画素材
- 可选准备 `Assets/hd_manifest.json`（素材安全边界清单，用于气泡避让）
- 图标资源已包含在 `icon_work/`

然后执行：

```bash
./build.sh
# 若复用本机已安装应用中的动画素材：
# LUCKY_PET_CLIPS_DIR=/Applications/LuckyPet.app/Contents/Resources/clips ./build.sh
```

产物：`dist/LuckyPet.app`。仓库不包含动画素材、Python 环境或缓存。

## 测试与回归验证

所有测试均使用隔离配置目录或模拟数据，不触碰真实用户配置、账号库或蓝牙配对：

```bash
# 桌宠非激活面板、跨 Space 附着、隐藏/显示恢复与点击交互测试
bash scripts/test_pet_window_space.sh

# 外设与蓝牙电量管理测试（模拟设备，输出到 inspection/device-battery/）
bash scripts/test_device_battery.sh

# MCHOSE 鼠标电量与调度回归测试（输出到 inspection/mouse-battery/）
bash scripts/test_mouse_battery.sh

# Antigravity 账号凭证与切号测试（Mock CLI）
bash scripts/test_antigravity_accounts.sh

# Gemini 桌面版槽位与快照测试（隔离目录）
bash scripts/test_gemini_desktop.sh
```

## 配置

配置文件：`~/Library/Application Support/LuckyPet/config.json`

可以直接编辑，也可以在设置窗口修改（改完即时生效并写回）。主要字段：

| 字段 | 默认 | 说明 |
|---|---|---|
| `intervalMinutes` | 45 | 提醒间隔（分钟） |
| `reminderMessages` | 6 条 | 提醒文案池 |
| `breakSeconds` | 25 | 气泡停留秒数 |
| `quietHoursEnabled` / `quietStart` / `quietEnd` | 开 / 12:00 / 13:30 | 午休免打扰 |
| `nightSilenceEnabled` / `nightStart` / `nightEnd` | 开 / 23:00 / 08:00 | 夜间免打扰 |
| `petScale` | 0.70 | 桌宠大小 |
| `alwaysOnTop` | true | 始终置顶 |
| `randomActionsEnabled` | true | 空闲随机动作 |
| `preferredDisplayID` | null | 指定桌宠显示器；`null` 表示跟随当前屏幕 |
| `showMouseBattery` | false | 菜单栏显示所选设备电量（沿用旧字段兼容配置） |
| `batteryDeviceID` / `batteryDeviceName` | null | 所选电量设备及显示名称；`null` 时使用原有 MCHOSE 鼠标 |
| `lowBatteryAlertEnabled` | true | 所有已连接设备电量降至 30% 及以下时发送通知 |

## 项目结构

```text
LuckyPet/
├── src/                                  Swift / AppKit 源码
│   ├── main.swift                        程序入口
│   ├── AppDelegate.swift                 生命周期、菜单栏、空间/锁屏监听、提醒投递
│   ├── PetWindow.swift                   透明非激活浮动面板、跨 Space 重附着、动画与物理、气泡
│   ├── PetVideoView.swift                AVPlayerLooper 双层过渡视频视图与 Retina 像素同步
│   ├── BubbleOverlay.swift               气泡视图（CALayer 卡片 + Core Text 排版）
│   ├── ClipLibrary.swift                 动画素材与安全边界索引
│   ├── ReminderEngine.swift              久坐提醒计时、免打扰与锁屏/休眠静默引擎
│   ├── StatusPopover.swift               菜单栏 Apple Liquid Glass 控制浮层
│   ├── SettingsWindow.swift              独立设置窗口（纯 AppKit）
│   ├── GlassDesignSystem.swift           Liquid Glass 视觉组件库
│   ├── PetStatusIcon.swift               菜单栏鱼形与电量图标绘制
│   ├── Preferences.swift                 配置模型与 JSON 持久化
│   ├── BatteryDevice.swift               外设电量数据模型
│   ├── BatteryDevicesWindow.swift        设备与电量管理窗口
│   ├── DeviceBatteryMonitor.swift        多来源外设电量统一调度与低电量告警
│   ├── BluetoothBatteryService.swift     CoreBluetooth / IOBluetooth 电量与扫描服务
│   ├── KeyboardBattery.swift             MCHOSE 键盘 HID 电量读取
│   ├── MouseBattery.swift                MCHOSE 鼠标 HID 电量读取
│   ├── MouseBatteryMonitor.swift         HID 电量轮询封装
│   ├── HIDReportDescriptor.swift         HID 报告描述符解析
│   ├── AntigravityAccountManager.swift   Antigravity 凭证保留与快捷切号
│   └── GeminiDesktopAccountManager.swift Gemini 桌面版槽位切换与 0600 快照防掉登
├── scripts/                              测试脚本与素材检查工具
│   ├── test_pet_window_space.sh          桌宠跨空间与显示恢复回归脚本
│   ├── test_device_battery.sh            设备电量模块测试脚本
│   ├── test_mouse_battery.sh             鼠标电量测试脚本
│   ├── test_antigravity_accounts.sh      Antigravity 账号管理测试脚本
│   ├── test_gemini_desktop.sh            Gemini 桌面版槽位测试脚本
│   ├── run_render_test.py                原生渲染与几何自检脚本
│   ├── fetch_assets.py                   上游动画素材拉取脚本
│   ├── assets_manifest.json              动画素材清单
│   ├── VideoProbe.swift                  AVFoundation 视频解码探测工具
│   └── ComparisonPreview.swift           渲染对比预览工具
├── tests/                                Swift 自动化测试源码
│   ├── PetWindowSpaceTests.swift
│   ├── DeviceBatteryTests.swift
│   ├── MouseBatteryTests.swift
│   ├── MouseBatteryIntegrationTests.swift
│   ├── MouseBatteryProbe.swift
│   ├── AntigravityAccountTests.swift
│   └── GeminiDesktopTests.swift
├── docs/status-panel.png                 菜单栏控制面板截图
├── icon_work/                            应用图标资源（AppIcon.icns / icon_1024.png）
├── build.sh                              一键编译、组装与 ad-hoc 签名
├── Info.plist                            Bundle 元信息（当前 v1.5.3 / Build 11）
├── LICENSE                               MIT（仅覆盖源代码）
└── NOTICE.md                             素材与角色形象的来源和许可说明
```

## 实现要点

几个在 macOS 上踩过的坑，记录在此以免后来者重复：

1. **`contentView.wantsLayer = true` 会让子视图/子图层的合成失效**
   表现为子视图 `draw` 正常调用、frame 正确、`isVisible == true`，但屏幕上什么都不显示；
   而直接设置 `contentView.layer.backgroundColor` 却能看见。
   → 解决：`contentView` 不启用图层，视频层与气泡各自 layer-backed。

2. **borderless 窗口动态 `setFrame` 不会提交到 WindowServer**
   `NSWindow.frame` 已是 313，`CGWindowListCopyWindowInfo` 仍报 217。
   → 解决：顶部常驻预留 280pt 气泡空间，不随气泡的显示和隐藏改变窗口尺寸；
   提醒放大与缩小时同步重算文字布局，并核对 WindowServer 的实际窗口尺寸。

3. **独立透明气泡窗口在 `LSUIElement` 应用下不上屏**
   `windowNumber` 有效、`CGWindowList` 查不到；试过 `NSPanel`、
   `becomesKeyOnlyIfNeeded` 均无效。
   → 解决：气泡内嵌主窗口，不做第二个窗口。

4. **`LSUIElement` 应用未激活时 Core Animation 淡入不推进**
   `alphaValue` 停在 0 → 不要用 `NSAnimationContext` 做首次显示。

5. **SwiftUI 的宏在命令行 `swiftc` 下不可用**（`swift-plugin-server` 报 malformed response）
   → 设置窗口与浮层全部用纯 AppKit 实现，避免依赖宏插件。

6. **普通 `NSWindow` 在隐藏、锁屏唤醒或全屏空间切换后不跟随到当前窗口**
   仅调用 `orderFrontRegardless()` 无法清除 SkyLight 的过期空间绑定，且 `NSPanel` 设置 `isFloatingPanel = true` 会将 `level` 重置为 `.floating`（3）。
   → 解决：使用 `[.borderless, .nonactivatingPanel]` 的 `NSPanel`（`hidesOnDeactivate = false`），先设 `isFloatingPanel` 再设 `level = .statusBar`；隐藏后重新显示或锁屏/空间恢复时先以 `.moveToActiveSpace` 附着到当前活跃空间再切回 `.canJoinAllSpaces` + `.fullScreenAuxiliary`，并监听 `activeSpaceDidChangeNotification` 与锁屏/唤醒通知自动恢复窗口与视频播放。

## 许可与来源

**本仓库的源代码**采用 [MIT 许可](LICENSE)。

**动画素材不是本项目的原创**，来自开源项目
[MerZlin/dsh-pet-indesktop](https://github.com/MerZlin/dsh-pet-indesktop)（MIT，Copyright (c) 2026 Merzlin），
其素材又可追溯至 [PC2005-cloud/dsh-pet](https://github.com/PC2005-cloud/dsh-pet) 与
[zhiyou-conder/deepseek-pet](https://github.com/zhiyou-conder/deepseek-pet)（Unlicense）。

**角色形象「DeepSeek 娘」源自百度贴吧社区创作**，不是 DeepSeek 官方形象，
本项目与深度求索公司无任何关联。详见 [NOTICE.md](NOTICE.md)。

分发本项目（含二进制包）时请一并保留 `NOTICE.md`——MIT 许可要求保留版权声明。

## 免责

这是一个技术演示与个人自用项目。角色形象的权利归原作者所有；若相关权利人认为
使用方式不妥，请提 Issue，会立即移除相关内容。
