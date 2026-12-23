<p align="center">
  <img src="assets/icons/MicPulsar-Color.png" width="124" alt="麦冲星">
</p>
<h1 align="center">麦冲星 · MicPulsar</h1>
<p align="center"><strong>在 Mac 菜单栏查看 DJI 无线麦克风的剩余电量。</strong></p>
<p align="center">macOS 14 及以上 · Apple 芯片 · SwiftUI · 简体中文与英语</p>
<p align="center"><a href="README.md">English</a> · <a href="#兼容性">兼容性</a> · <a href="#快速开始">快速开始</a> · <a href="docs/Development.md">开发指南</a></p>

双人采访时，哪支麦克风最先需要充电？麦冲星会把**可读电量最低的那一支**显示在菜单栏。点一下，就能看到每支发射器的型号、估算电量和充电状态。

![麦冲星外观设置与电量面板预览，使用模拟数据](docs/images/MicPulsar-ZH.png)

## 兼容性

使用搭载 Apple 芯片、运行 macOS 14 或更高版本的 Mac。将兼容的 DJI 接收器通过 USB 接入电脑，并准备至少一支已配对的发射器。

| 发射器 | 验证情况 |
| --- | --- |
| DJI Mic Mini 2 | 已通过 USB 接收器实机验证 |
| DJI Mic Mini 初代 | 已用模拟数据验证型号和电量解析 |
| DJI Mic Mini 2S | 已用模拟数据验证型号和电量解析 |
| DJI Mic 3 | 实验性支持，仅验证了解析逻辑，未实测 USB 通信 |

麦冲星一次读取**一个接收器**，可同时显示多支发射器。暂不支持蓝牙直连和充电盒电量。部分旧固件可能缺少所需的状态数据。

## 快速开始

[下载 Apple 芯片预览版](https://github.com/diligentpig/MicPulsar/releases) · [更新日志](CHANGELOG.zh-CN.md) · [安装说明](docs/install/README.zh-CN.md)

预览版采用本地临时签名，未经 Apple 公证。为测试 Sparkle，预览版放宽了动态库验证。macOS 可能阻止首次启动。请先确认来源并核对 DMG 的 SHA-256 校验值。如果设备要求软件必须经过公证，请遵循设备的安全策略。

先退出旧版。打开 DMG，在 Finder 中将 **MicPulsar.app** 拖入「应用程序」，推出磁盘映像，再从「应用程序」启动。在 1.4.0 的「设置 → 通用 → 软件更新」点「检查更新…」。1.3.3 的入口在「设置 → 软件更新」。1.3.1 和 1.3.2 的入口在「设置 → 关于麦冲星」。首次安装 1.4.0 时默认自动检查，自动下载并安装需要单独开启。下载完成后选择「安装并重新启动」，或在退出时安装。

**从源码构建**，请先安装 Xcode 命令行工具，在已登录 macOS 桌面的终端里运行以下命令。默认构建仅使用系统框架。带 Sparkle 的预览版构建步骤见[开发指南](docs/Development.md)。

```sh
git clone https://github.com/diligentpig/MicPulsar.git
cd MicPulsar
bash build.sh
open build/MicPulsar.app
```

1. 插入 USB 接收器，打开已配对的发射器。首次读取通常需要几秒钟。
2. 点菜单栏图标查看每支发射器。点 **↻** 立即刷新，也可以开启「低电量提醒」接收本地通知。
3. 点齿轮进入「外观」，预览「微型光环」「极简数字」「双行仪表」。可选剪影、声波、线框、无线或星脉，也能更换展开后的发射器插图。

默认每 2 分钟刷新一次，可选 30 秒、1 分钟、2 分钟或 5 分钟。界面语言默认跟随系统，也可手动切换中文或英语。

## 为什么电量会跳着变化？

接收器只上报七档电量。麦冲星按下表换算，所以从 70% 跳到 55% 表示电量降了一档，并不意味着麦克风刚刚消耗了 15% 的电。

| 接收器原始值 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 估算电量 | 100% | 85% | 70% | 55% | 40% | 20% | 5% |

原始值 0 表示未知。发射器未充电且处于最后两档时，应用会显示低电量状态。请勿用估算百分比推算还能录制多久。

## 隐私与常见问题

麦冲星读取接收器的 USB 状态接口，不录音，不上传麦克风读数。偏好设置保存在本机，通知按需开启。手动检查更新或启用自动更新后，预览版会访问 GitHub 获取更新信息和安装包，GitHub 可收到 IP 地址、应用版本等请求信息。默认源码构建不含更新器。

- **读不到电量**，请检查配对状态，退出可能占用接收器状态接口的工具，再点 **↻**。如需重新插拔接收器，请等录音结束后再操作。
- **唤醒后有声音却没有电量**，接收器的音频和电量使用不同的 USB 接口。麦冲星会在唤醒后重新读取，若超时，3 秒后再试一次。若仍收不到电量数据，请等录音或通话结束后，拔下 USB 接收器再插回。
- **菜单栏图标消失了**，如果开启了拔下接收器后自动隐藏，重新打开麦冲星或插入接收器即可恢复。
- **排查设备兼容性**，退出应用，在仓库根目录运行 `build/MicPulsar.app/Contents/MacOS/MicPulsar --read`。状态码和测试步骤见[开发指南](docs/Development.md)。

## 开发与图标

构建后运行 `bash scripts/test.sh` 即可测试，无需连接麦克风。反馈设备问题时，请附上 Mac 型号、macOS 版本、接收器和发射器型号、已知的固件版本及实际状态。请去掉设备序列号和个人信息。

| 原核回声 | 双星线稿 | 星脉 |
| :---: | :---: | :---: |
| [<img src="assets/icons/MicPulsar-Color.png" width="200" alt="蓝紫色脉冲星和三道无线回声">](assets/icons/MicPulsar-Color.png) | [<img src="assets/icons/MicPulsar-Monochrome.svg" width="200" alt="黑底白色线稿，左上和右下各有一颗星">](assets/icons/MicPulsar-Monochrome.svg) | [<img src="assets/icons/MicPulsar-Pulsar.png" width="200" alt="星核、斜向喷流和三道弧线">](assets/icons/MicPulsar-Pulsar.png) |

「原核回声」用于 App 和关于页，「双星线稿」是黑白插画，「星脉」用于菜单栏。[图标目录](assets/icons/)收录了三张高清 PNG，另有[「双星线稿」](assets/icons/MicPulsar-Monochrome.svg)和[「星脉」](assets/icons/MicPulsar-Pulsar.svg)的 SVG 矢量版。

作者 **diligentpig & Codex**。麦冲星是独立项目，与 DJI 无隶属关系。项目源码公开，尚未授予开源许可。预览版包含 [Sparkle](https://sparkle-project.org/)，其许可文件随应用提供。
