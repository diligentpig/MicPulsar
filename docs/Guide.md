# MicPulsar user guide

[MicPulsar](../README.md) · [简体中文](Guide.zh-CN.md) · [Installation](install/README.md)

## Compatibility

You need an Apple silicon Mac running macOS 14 or later, a compatible DJI receiver connected over USB and at least one paired transmitter.

| Transmitter | Verification |
| --- | --- |
| DJI Mic Mini 2 | Tested on hardware with a USB receiver |
| DJI Mic Mini | Model and battery parsing tested with simulated reports |
| DJI Mic Mini 2S | Model and battery parsing tested with simulated reports |
| DJI Mic 3 | Experimental. Parser tests only, USB transport unverified |

MicPulsar monitors **one receiver** and can display multiple transmitters. It does not read a charging case or connect over Bluetooth. Older receiver firmware may lack the necessary status reports.

## Using MicPulsar

1. Connect your USB receiver and turn on the paired transmitter. Allow a few seconds for the first reading.
2. Click the menu bar icon to inspect the transmitters. Use **↻** to refresh immediately. Click a device name or transmitter card to see its details.
3. Open the gear button and select **Appearance** to preview **Ring**, **Percent** or **Stacked**. Choose Solid, Wave, Outline, Wireless or Pulsar. You can also change the transmitter artwork.
4. Choose **Low battery alerts** and **Top battery level** independently under **Notifications**. Simultaneous alerts of the same type appear in one notification.
5. Open **Devices** to check serial numbers and firmware versions. Nicknames apply immediately on this computer and require a reliable device identifier.

**Low battery alerts** notify you once at or below about 5%, 20% (default) or 40% while the mic is unplugged from power. The threshold leaves the menu bar warning colors unchanged.

**Top battery level** is off by default. It sends one alert when the microphone’s battery gauge rises to its highest level (about 100%) during charging. A mic that disconnects in its charging case and reconnects at 100% will not trigger this alert.

## Battery History

Click the **chart button** between Refresh and Settings in the menu bar panel. History starts with the first valid reading from a recognized transmitter. It stays on your Mac. MicPulsar never captures audio.

**Today** shows the battery curve and the reason each period started or ended, when known. Blue shows time on battery and green shows charging. In this example, the mic charged from 11:20 to 12:15 and reached about 100%.

[![Sample day with 4 hours 40 minutes on battery and 55 minutes of charging](https://cdn.jsdelivr.net/gh/diligentpig/MicPulsar@77efb13e2bdd18f05e9acb0955d35288d0403aba/docs/images/MicPulsar-Today-EN.png)](images/MicPulsar-Today-EN.png)

**Compare days** by selecting 7 or 30 days. Switch between **Total usage** and **Total charging**, then click a day to see its timeline.

[![Sample 30-day usage chart and daily totals for battery use and charging](https://cdn.jsdelivr.net/gh/diligentpig/MicPulsar@77efb13e2bdd18f05e9acb0955d35288d0403aba/docs/images/MicPulsar-Overview-EN.png)](images/MicPulsar-Overview-EN.png)

### How time is counted

- **Usage** counts time connected to the receiver and running on battery power. It includes quiet time. Charging is tracked separately.
- Each successful refresh advances the current period. Changes are saved as soon as detected. Unchanged readings are saved about every two minutes, or every five minutes with a five-minute refresh interval.
- If a mic disconnects, a reading fails, your Mac sleeps or the app quits, timing stops at the last valid reading. Brief interruptions may be grouped visually. Gaps between periods are excluded. A higher reading after reconnection cannot tell us how long charging took.
- Start labels use the previous period’s end reason when available. A disconnect can be detected later than the timestamp shown. An abrupt shutdown can lose the last unsaved reading. Typical durations use the median of at least three complete records in the selected range.

### Backups

MicPulsar stores each recognized transmitter’s original serial number in the local user account to match the same mic across backup versions.

Choose **Manage data…** at the bottom of Battery History, then **Export…** or **Import…**. A preview shows the changes before you confirm an import. Keep JSON backups private. They contain nicknames, battery readings, timestamps and device IDs calculated from each transmitter’s serial number alone using SHA-256. The serial number field stays on this computer. Import keeps local nicknames and merges overlapping records in the same charging state. It counts shared time once. If two readings disagree at the same instant or the charging states conflict, local readings take precedence. The other readings are saved separately and included in future exports. New backups use JSON format 3. Older files remain readable. Older IDs stay marked as legacy until the original microphone is recognized. Reconnect the microphone to match older records with newer ones. The file size limit is 256 MB.

## Refresh and language

The default refresh interval is two minutes. Choose 30 seconds, 1, 2 or 5 minutes in Settings. Opening the panel reuses valid readings within the selected interval and can retry missing or expired readings. Click ↻ to refresh immediately. A complete manual or panel refresh starts a new polling interval. The panel shows the last successful reading time when available. The app follows your system language unless you select English or Chinese.

## Why does the percentage jump?

The receiver reports seven levels. MicPulsar uses the following estimates, so a change from 70% to 55% is one step in the gauge. It does not mean the mic suddenly consumed 15% of its battery.

| Receiver value | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Display estimate | 100% | 85% | 70% | 55% | 40% | 20% | 5% |

A value of 0 means unknown. The last two levels trigger the low-battery indicator when the transmitter is not charging. The readings cannot predict remaining recording time.

## Privacy and troubleshooting

Public builds do not create developer diagnostic files or send diagnostic reports. Battery history stays on this computer unless you export and share it.

MicPulsar reads the receiver’s USB status interface. It does not record audio or upload microphone readings. For supported transmitters, it saves serial numbers locally. Receiver serial numbers and firmware versions stay in memory. Serial numbers are omitted from logs and command-line readings. Preferences stay on your Mac. Notifications are optional. The downloaded app contacts GitHub for update checks and downloads when requested or enabled. GitHub receives network metadata including your IP address and app version. The default source build has no updater.

- **No reading?** Check pairing, close other tools using the receiver’s status interface and click **↻**. Wait until recording ends before unplugging a receiver.
- **Audio works but the battery is missing?** Audio and battery reports use separate USB interfaces. On the tested DJI receiver (USB product ID 0x4011), MicPulsar retries three seconds after the first timeout. After two timeouts it automatically reconnects once, waiting until it can verify that the microphone is idle. If reports resume on their own, no reconnect is needed. If recovery fails, click **↻** to retry. Manual retries also wait for an idle microphone. Reconnecting briefly disconnects the USB device and may change the default input. For other models or if the problem persists, replug the receiver after recordings or calls.
- **Missing icon?** Reopen MicPulsar or reconnect the receiver if you enabled automatic hiding.
- **Debugging a device?** Quit the app and run `build/MicPulsar.app/Contents/MacOS/MicPulsar --read` from the repository root. [See the status codes and test instructions](Development.md).

## Development and artwork

**Building from source?** Install the Xcode Command Line Tools and run these commands in a macOS desktop session. The default build uses only Apple frameworks. See [Development](Development.md) for the build with Sparkle updates.

```sh
git clone https://github.com/diligentpig/MicPulsar.git
cd MicPulsar
bash build.sh
open build/MicPulsar.app
```

Run `bash scripts/test.sh` after building. No physical receiver is needed for these tests. For a hardware report, include the Mac and macOS version, receiver and transmitter models, firmware if known, and the observed status. Omit serial numbers and personal data.

| Core Echo | Two-star line art | Pulsar |
| :---: | :---: | :---: |
| [<img src="../assets/icons/MicPulsar-Color.png" width="200" alt="Blue and violet pulsar above three signal arcs">](../assets/icons/MicPulsar-Color.png) | [<img src="../assets/icons/MicPulsar-Monochrome.svg" width="200" alt="White line drawing with two stars on a black tile">](../assets/icons/MicPulsar-Monochrome.svg) | [<img src="../assets/icons/MicPulsar-Pulsar.png" width="200" alt="Monochrome pulsar with diagonal beams and three arcs">](../assets/icons/MicPulsar-Pulsar.png) |

Core Echo appears on the app icon and in About. The two-star drawing is an alternate illustration. Pulsar is the menu bar symbol. The [artwork folder](../assets/icons/) includes all three PNGs and SVG versions of the [two-star drawing](../assets/icons/MicPulsar-Monochrome.svg) and [Pulsar](../assets/icons/MicPulsar-Pulsar.svg).

Created by **diligentpig & Codex**. MicPulsar is independent and unaffiliated with DJI. The source is public. No open-source license has been granted for MicPulsar. The downloaded app includes [Sparkle](https://sparkle-project.org/) under its own license, included in the app bundle.
