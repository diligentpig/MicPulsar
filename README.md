<p align="center">
  <img src="assets/icons/MicPulsar-Color.png" width="124" alt="MicPulsar">
</p>
<h1 align="center">MicPulsar · 麦冲星</h1>
<p align="center"><strong>Check your DJI wireless mic batteries from the macOS menu bar.</strong></p>
<p align="center">macOS 14+ · Apple silicon · SwiftUI · English &amp; 简体中文</p>
<p align="center"><a href="README.zh-CN.md">简体中文</a> · <a href="#compatibility">Compatibility</a> · <a href="#get-started">Get started</a> · <a href="docs/Development.md">Development</a></p>

When two people are wearing mics, the battery that matters is the one about to run out. MicPulsar shows the battery and charging status of each transmitter in the menu bar. A warning appears at about 5% when a transmitter is off the charger. Click it to see each transmitter’s model, battery estimate and charging status.

![Appearance settings and live battery preview with sample data](docs/images/MicPulsar-EN.png)

## Compatibility

You need an Apple silicon Mac running macOS 14 or later, a compatible DJI receiver connected over USB and at least one paired transmitter.

| Transmitter | Verification |
| --- | --- |
| DJI Mic Mini 2 | Tested on hardware with a USB receiver |
| DJI Mic Mini | Model and battery parsing tested with simulated reports |
| DJI Mic Mini 2S | Model and battery parsing tested with simulated reports |
| DJI Mic 3 | Experimental. Parser tests only, USB transport unverified |

MicPulsar monitors **one receiver** and can display multiple transmitters. It does not read a charging case or connect over Bluetooth. Older receiver firmware may lack the necessary status reports.

## Get started

[Download the Apple silicon preview](https://github.com/diligentpig/MicPulsar/releases) · [Changelog](CHANGELOG.md) · [Installation guide](docs/install/README.md)

The preview is ad hoc signed and has not been notarized by Apple. It uses a library validation exception for testing Sparkle. macOS may block first launch. Review the source and verify the DMG checksum before installing. If your Mac requires notarized software, use the source build below or wait for a notarized release.

Quit any earlier copy. Open the DMG and drag **MicPulsar.app** into **Applications** in Finder. Eject the DMG and launch the installed app. In 1.4.0 and later, open **Settings → General → Software Update → Check for Updates…**. In 1.3.3, open **Settings → Software Update**. In 1.3.1 and 1.3.2, check under **About MicPulsar** instead. New installations of 1.4.0 and later check automatically. Downloads require a separate opt-in. A downloaded update installs when you quit or choose **Install and Relaunch**.

**Building from source?** Install the Xcode Command Line Tools and run these commands in a macOS desktop session. The default build uses only Apple frameworks. See [Development](docs/Development.md) for the separate Sparkle preview build.

```sh
git clone https://github.com/diligentpig/MicPulsar.git
cd MicPulsar
bash build.sh
open build/MicPulsar.app
```

1. Connect your USB receiver and turn on the paired transmitter. Allow a few seconds for the first reading.
2. Click the menu bar icon to inspect the transmitters. Use **↻** to refresh immediately. Click a device name or transmitter card to see its details.
3. Open the gear button and select **Appearance** to preview **Ring**, **Percent** or **Stacked**. Choose Solid, Wave, Outline, Wireless or Pulsar. You can also change the transmitter artwork.
4. Choose **Low battery alerts** and **Top battery level** independently under **Notifications**. Simultaneous alerts of the same type appear in one notification.
5. Open **Devices** to check serial numbers and firmware versions. Nicknames apply immediately on this computer and require a reliable device identifier.

**Low battery alerts** notify you once at or below about 5%, 20% (default) or 40% while the mic is unplugged from power. The threshold leaves the menu bar warning colors unchanged.

**Top battery level** is off by default. It sends one alert when the microphone’s battery gauge rises to its highest level (about 100%) during charging. A mic that disconnects in its charging case and reconnects at 100% will not trigger this alert.

**Battery History** automatically saves battery readings and connection times for microphones with a reliable identifier. The app never accesses or records microphone audio. The local device table stores the transmitter’s original serial number so this computer can recognize it across backup versions. On a shared computer, this history stays in the current user account.

Usage time includes only periods when the microphone is connected to the receiver and running on battery power. Timing pauses when battery readings are unavailable.

Every successful refresh updates the current duration. When the battery level and charging state stay the same, history saves a reading about every two minutes, or every five minutes if you chose five-minute refreshes. Level and charging changes are saved as soon as they are detected. A record covers a continuous period of usage or charging. Switching between the two, disconnecting, missing a reading, putting the computer to sleep or quitting the app ends the record at the last successful reading. Time between the last reading in one state and the first in another is excluded. A higher reading after reconnection is listed separately with unknown charging time. An abrupt shutdown can lose the latest unsaved reading.

Select **Total usage** or **Total charging** to switch charts. For longer ranges, the list summarizes each day. Select a day or choose **Today** to see the battery curve and usage and charging periods. The start label uses the previous period’s end reason when available. Times reflect successful readings, so a disconnect can be detected later than the time shown. Short interruptions can appear within one period. Missing time is excluded. Typical durations use the median of at least three complete records in the selected range.

Choose **Manage data…** at the bottom of Battery History, then **Export…** or **Import…**. A preview shows the changes before you confirm an import. Keep JSON backups private. They contain nicknames, battery readings, timestamps and device IDs calculated from each transmitter’s serial number alone using SHA-256. The serial number field stays on this computer. Import keeps local nicknames and merges overlapping records in the same charging state. It counts shared time once. If two readings disagree at the same instant or the charging states conflict, local readings take precedence. The other readings are saved separately and included in future exports. New backups use JSON format 3. Older files remain readable. Older IDs stay marked as legacy until the original microphone is recognized. Reconnect the microphone to match older records with newer ones. The file size limit is 256 MB.

The default refresh interval is two minutes. Choose 30 seconds, 1, 2 or 5 minutes in Settings. Opening the panel reuses valid readings within the selected interval and can retry missing or expired readings. Click ↻ to refresh immediately. A complete manual or panel refresh starts a new polling interval. The panel shows the last successful reading time when available. The app follows your system language unless you select English or Chinese.

## Why does the percentage jump?

The receiver reports seven levels. MicPulsar uses the following estimates, so a change from 70% to 55% is one step in the gauge. It does not mean the mic suddenly consumed 15% of its battery.

| Receiver value | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Display estimate | 100% | 85% | 70% | 55% | 40% | 20% | 5% |

A value of 0 means unknown. The last two levels trigger the low-battery indicator when the transmitter is not charging. The readings cannot predict remaining recording time.

## Privacy and troubleshooting

Public builds do not create developer diagnostic files or send diagnostic reports. Battery history stays on this computer unless you export and share it.

MicPulsar reads the receiver’s USB status interface. It does not record audio or upload microphone readings. For supported transmitters, it saves serial numbers locally. Receiver serial numbers and firmware versions stay in memory. Serial numbers are omitted from logs and command-line readings. Preferences stay on your Mac. Notifications are optional. The preview contacts GitHub for update checks and downloads when requested or enabled. GitHub receives network metadata including your IP address and app version. The default source build has no updater.

- **No reading?** Check pairing, close other tools using the receiver’s status interface and click **↻**. Wait until recording ends before unplugging a receiver.
- **Audio works but the battery is missing?** Audio and battery reports use separate USB interfaces. On the tested DJI receiver (USB product ID 0x4011), MicPulsar retries three seconds after the first timeout. After two timeouts it automatically reconnects once, waiting until it can verify that the microphone is idle. If reports resume on their own, no reconnect is needed. If recovery fails, click **↻** to retry. Manual retries also wait for an idle microphone. Reconnecting briefly disconnects the USB device and may change the default input. For other models or if the problem persists, replug the receiver after recordings or calls.
- **Missing icon?** Reopen MicPulsar or reconnect the receiver if you enabled automatic hiding.
- **Debugging a device?** Quit the app and run `build/MicPulsar.app/Contents/MacOS/MicPulsar --read` from the repository root. [See the status codes and test instructions](docs/Development.md).

## Development and artwork

Run `bash scripts/test.sh` after building. No physical receiver is needed for these tests. For a hardware report, include the Mac and macOS version, receiver and transmitter models, firmware if known, and the observed status. Omit serial numbers and personal data.

| Core Echo | Two-star line art | Pulsar |
| :---: | :---: | :---: |
| [<img src="assets/icons/MicPulsar-Color.png" width="200" alt="Blue and violet pulsar above three signal arcs">](assets/icons/MicPulsar-Color.png) | [<img src="assets/icons/MicPulsar-Monochrome.svg" width="200" alt="White line drawing with two stars on a black tile">](assets/icons/MicPulsar-Monochrome.svg) | [<img src="assets/icons/MicPulsar-Pulsar.png" width="200" alt="Monochrome pulsar with diagonal beams and three arcs">](assets/icons/MicPulsar-Pulsar.png) |

Core Echo appears on the app icon and in About. The two-star drawing is an alternate illustration. Pulsar is the menu bar symbol. The [artwork folder](assets/icons/) includes all three PNGs and SVG versions of the [two-star drawing](assets/icons/MicPulsar-Monochrome.svg) and [Pulsar](assets/icons/MicPulsar-Pulsar.svg).

Created by **diligentpig & Codex**. MicPulsar is independent and unaffiliated with DJI. The source is public. No open-source license has been granted for MicPulsar. The preview includes [Sparkle](https://sparkle-project.org/) under its own license, included in the app bundle.
