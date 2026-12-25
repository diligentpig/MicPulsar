<p align="center">
  <img src="https://cdn.jsdelivr.net/gh/diligentpig/MicPulsar@77efb13e2bdd18f05e9acb0955d35288d0403aba/assets/icons/MicPulsar-Color.png" width="124" alt="麦冲星">
</p>
<h1 align="center">麦冲星 · MicPulsar</h1>
<p align="center"><strong>在 Mac 菜单栏查看 DJI 无线麦克风的剩余电量。</strong></p>
<p align="center">macOS 14 及以上 · Apple 芯片 · SwiftUI · 简体中文与英语</p>
<p align="center"><a href="https://github.com/diligentpig/MicPulsar/releases/latest"><strong>下载 Mac 版</strong></a> · <a href="README.md">English</a> · <a href="docs/Guide.zh-CN.md">使用指南</a> · <a href="CHANGELOG.zh-CN.md">更新日志</a></p>

[![麦冲星 1.5.0 外观设置与菜单栏面板，示例 DJI Mic Mini 2 电量为 70%](https://cdn.jsdelivr.net/gh/diligentpig/MicPulsar@77efb13e2bdd18f05e9acb0955d35288d0403aba/docs/images/MicPulsar-ZH.png)](docs/images/MicPulsar-ZH.png)

插入 DJI USB 接收器，点菜单栏图标就能查看每支发射器的电量。你可以给麦克风起昵称，设置低电量提醒，也可以在充电达到最高档时收到通知。

**[1.5.0 新功能](https://github.com/diligentpig/MicPulsar/releases/tag/v1.5.0)** · 点图表按钮打开[电量历史](docs/Guide.zh-CN.md#电量历史)，查看每支麦克风什么时候在用电、什么时候在充电，还能比较每天的用量。记录保存在本机，麦冲星不采集音频。

<details>
<summary>查看单日曲线和近 30 天汇总示例</summary>

[![使用与充电时段示例](https://cdn.jsdelivr.net/gh/diligentpig/MicPulsar@77efb13e2bdd18f05e9acb0955d35288d0403aba/docs/images/MicPulsar-Today-ZH.png)](docs/images/MicPulsar-Today-ZH.png)
[![近 30 天每日用量示例](https://cdn.jsdelivr.net/gh/diligentpig/MicPulsar@77efb13e2bdd18f05e9acb0955d35288d0403aba/docs/images/MicPulsar-Overview-ZH.png)](docs/images/MicPulsar-Overview-ZH.png)

</details>

**兼容性** · DJI Mic Mini 2 已通过 USB 实机验证。Mic Mini 初代和 Mini 2S 仅验证了数据解析，Mic 3 为实验性支持。[查看兼容性详情](docs/Guide.zh-CN.md#兼容性)

## 安装与更新

- **首次安装** · 从[最新版本页面](https://github.com/diligentpig/MicPulsar/releases/latest)下载 DMG，核对 SHA256.txt 后将麦冲星拖入「应用程序」。应用采用本地临时签名，为 Sparkle 放宽了动态库验证，未经 Apple 公证，macOS 可能阻止首次启动。[安装说明](docs/install/README.zh-CN.md)
- **已安装** · 打开「设置 → 通用 → 软件更新」。首次安装默认自动检查更新，开启「自动下载并安装」后，已下载的更新会在退出时安装。

[从源码构建](docs/Guide.zh-CN.md#开发与图标) · [开发指南](docs/Development.md) · [隐私与常见问题](docs/Guide.zh-CN.md#隐私与常见问题)

麦冲星是独立项目，与 DJI 无隶属关系。源码公开，尚未授予开源许可。
