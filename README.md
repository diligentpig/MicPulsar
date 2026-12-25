<p align="center">
  <img src="https://cdn.jsdelivr.net/gh/diligentpig/MicPulsar@77efb13e2bdd18f05e9acb0955d35288d0403aba/assets/icons/MicPulsar-Color.png" width="124" alt="MicPulsar">
</p>
<h1 align="center">MicPulsar · 麦冲星</h1>
<p align="center"><strong>Check your DJI wireless mic batteries from the macOS menu bar.</strong></p>
<p align="center">macOS 14+ · Apple silicon · SwiftUI · English &amp; 简体中文</p>
<p align="center"><a href="https://github.com/diligentpig/MicPulsar/releases/latest"><strong>Download for Mac</strong></a> · <a href="README.zh-CN.md">简体中文</a> · <a href="docs/Guide.md">User guide</a> · <a href="CHANGELOG.md">Changelog</a></p>

[![MicPulsar 1.5.0 appearance settings and menu bar panel with a sample DJI Mic Mini 2 at 70%](https://cdn.jsdelivr.net/gh/diligentpig/MicPulsar@77efb13e2bdd18f05e9acb0955d35288d0403aba/docs/images/MicPulsar-EN.png)](docs/images/MicPulsar-EN.png)

Connect your DJI USB receiver and click the menu bar icon to check each transmitter. Give your mics names, choose a low battery threshold and get a notification when charging reaches the highest level.

**[New in 1.5.0](https://github.com/diligentpig/MicPulsar/releases/tag/v1.5.0)** · Click the chart icon for [Battery History](docs/Guide.md#battery-history). See when each mic ran on battery, when it charged and how your days compare. History stays on your Mac. MicPulsar never records audio.

<details>
<summary>See a sample day and 30-day overview</summary>

[![Sample timeline of usage and charging](https://cdn.jsdelivr.net/gh/diligentpig/MicPulsar@77efb13e2bdd18f05e9acb0955d35288d0403aba/docs/images/MicPulsar-Today-EN.png)](docs/images/MicPulsar-Today-EN.png)
[![Sample daily totals over 30 days](https://cdn.jsdelivr.net/gh/diligentpig/MicPulsar@77efb13e2bdd18f05e9acb0955d35288d0403aba/docs/images/MicPulsar-Overview-EN.png)](docs/images/MicPulsar-Overview-EN.png)

</details>

**Compatibility** · Tested with DJI Mic Mini 2 via USB. Mic Mini and Mini 2S have been tested with simulated data only. Mic 3 support is experimental. [Compatibility details](docs/Guide.md#compatibility)

## Install and update

- **First install** · Download the DMG from [Releases](https://github.com/diligentpig/MicPulsar/releases/latest), verify it against SHA256.txt and drag MicPulsar into Applications. The app is ad hoc signed, uses a library validation exception for Sparkle and has no Apple notarization. macOS may block first launch. [Installation guide](docs/install/README.md)
- **Already installed** · Open **Settings → General → Software Update**. MicPulsar checks automatically on new installs. Turn on **Automatically download and install** to apply updates when you quit.

[Build from source](docs/Guide.md#development-and-artwork) · [Development](docs/Development.md) · [Privacy and troubleshooting](docs/Guide.md#privacy-and-troubleshooting)

Independent of DJI. The source is public. MicPulsar has no open-source license.
