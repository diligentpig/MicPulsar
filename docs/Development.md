# Developing MicPulsar

[Project overview](../README.md) · [中文简介](../README.zh-CN.md) · [Artwork](../assets/icons/)

## Release version

Set `CFBundleShortVersionString` in `Sources/Info.plist` to `MAJOR.MINOR.PATCH`. Increment the patch for fixes, the minor for compatible features and the major for incompatible changes. Reset lower components to zero when incrementing the major or minor. The About view and both disk image scripts read this value.

## Build and test

Run these commands from the repository root on an Apple silicon Mac with macOS 14 or later, a recent Xcode Command Line Tools installation and a logged-in desktop session.

```sh
bash build.sh
bash scripts/test.sh
```

The build produces an ad hoc signed app in `build/MicPulsar.app`. The bundle identifier `local.micbar.djiusb` preserves preferences across earlier app names. Keep the identifier and persisted enum values stable when changing the UI.

The test script runs the Objective-C parser suite, simulates a wake during a read, checks localized SwiftUI layouts and menu bar images, then opens a test panel to check toggle actions, panel geometry and the rendered arrow position. It uses sample data. If AppKit gives the status item a zero-height window, the test reports simulated menu bar placement and anchors the real panel to a button in a resizable test window. For the parser alone, run `bash scripts/test.sh --parser-only` without building the app first.

### Check menu bar startup on multiple displays

For local acceptance builds, run `bash build.sh build/trial`, `bash scripts/test.sh build/trial` and `bash scripts/package-trial.sh`. Use `/Applications/MicPulsar Trial.app` for every iteration. Keep the historical trial identifier `local.micbar.phasetwo` unchanged to preserve settings and menu bar placement. Leave the release app in place.

On macOS 27.3, accessing `NSStatusItem.button` immediately can trigger a recursive AppKit layout while the system creates per-display snapshots. This also occurred in a minimal status item with no panel. The app waits 250 ms before the first button access on macOS 27 and later. USB polling starts immediately. This is a timing workaround and should be rechecked on new macOS versions.

For this regression, run the installed test build with multiple displays connected. A copy outside Applications can get only a presentation scene and miss this path entirely. Run this from a logged-in desktop session after quitting the regular instance.

```sh
/Applications/MicPulsar.app/Contents/MacOS/MicPulsar --test-anchor &
pid=$!
wait "$pid"
/usr/bin/log show --last 30s --style compact --info --predicate "processIdentifier == $pid AND (eventMessage CONTAINS 'NSStatusItemVariantScene' OR eventMessage CONTAINS 'layoutSubtreeIfNeeded')"
```

Look for active and inactive snapshots on each display and no layout recursion warning. A run with simulated menu bar placement does not verify multi-display startup.

For repeated manual trials, keep one separate test bundle identifier and one path in `/Applications`. Quit the previous instance before starting the next one. Check icon visibility after a cold launch **before** reopening the app. A rendered image, `isVisible`, and a working panel are insufficient to verify placement. If a menu bar manager is running, check its new-item destination and the actual section assigned to the trial. A separate trial can be hidden even when the release is visible. Preserve the user's layout.

To render new screenshots, run the following command. The preview uses sample readings. The files ending in `-ZH-Appearance.png` and `-EN-Appearance.png` are the source images for the two README pages.

```sh
build/MicPulsar.app/Contents/MacOS/MicPulsar --preview "$PWD/build/MicPulsar"
```

## Inspect a receiver

Quit any running copy first to avoid contention. This command prints a single JSON reading and exits. It returns exit code 0 for `ok` and 1 otherwise.

```sh
build/MicPulsar.app/Contents/MacOS/MicPulsar --read
```

This example shows one transmitter at approximately 70%.

```json
{
  "state": "ok",
  "tx": [
    { "id": 1, "model": "DJI Mic Mini 2", "gauge": 3, "charging": false }
  ]
}
```

| State | Meaning |
| --- | --- |
| `ok` | Two matching battery reports include at least one transmitter. A gauge of zero is unknown. |
| `absent` | No supported USB status interface was found. |
| `unlinked` | The receiver reported no active transmitters. |
| `busy` | The interface could not be opened. Another tool may be using it. |
| `timeout` | No data arrived during the sampling window. |
| `legacy` | Only legacy reports were recognized. Check receiver firmware. |
| `unknown` | The USB pipe was unavailable or a stable reading could not be decoded. |

For a sleep or reconnect issue, the Receiver log records status transitions, wake reads and USB session changes. It omits device identifiers, model names and battery levels. A persistent `timeout` while audio works can indicate a silent status interface. Wait for recording or calls to finish before reconnecting the USB receiver.

```sh
/usr/bin/log show --last 2h --style compact --predicate 'subsystem == "local.micbar.djiusb" AND category == "Receiver"'
```

## How a reading reaches the menu bar

1. [Receiver.m](../Sources/Receiver.m) looks for a matching USB vendor interface. It reads incoming reports and validates frame lengths, checksums and channel masks. Some receiver variants require a temporary alternate interface setting. The app restores it before closing the interface.
2. The parser matches model names to transmitter addresses. It waits for two matching battery reports. A missing identity yields a generic label. A receiver product ID alone does not identify a transmitter model.
3. [Model.swift](../Sources/Model.swift) schedules refreshes, checks the USB registry for reconnects, tracks notification state and keeps readings in transmitter slot order. On wake it discards any in-flight result and reads again, even if the USB registry ID is unchanged. A wake read that returns `timeout`, `busy`, `unknown` or `unlinked` gets one retry after three seconds. Any intervening refresh cancels that retry.
4. [Art.swift](../Sources/Art.swift) maps the gauge to a display estimate. [Panel.swift](../Sources/Panel.swift) renders the panel content. [main.swift](../Sources/main.swift) keeps the natural icon width when opening either window. Rapid style changes hold the widest recent menu icon for 550 ms. [Settings.swift](../Sources/Settings.swift) hosts one reusable window with General, Appearance, Notifications, Battery History, Devices and About. Its controls share the live monitor. [Appearance.swift](../Sources/Appearance.swift) uses the live transmitters or a single sample if none are available. [MenuPanel.swift](../Sources/MenuPanel.swift) keeps the top-left corner fixed and tracks the button center independently for the arrow. A second click closes the panel from any page.

### Device identity and notification checks

On the tested 0x4011 receiver, the type 1 record contains a four-byte firmware version followed by a 14-character serial. Address zero identifies the receiver. The private display path only attaches transmitter identities to recognized Mini 2 models with matching active addresses. Conflicting or placeholder identifiers cannot be used for persistent identification. The public `--read` path skips identity decoding. Never log the private reading dictionary.

Battery alerts follow a recognized transmitter across slot swaps. Without identity, a slot is only a temporary aid for deduplication. A confirmed disappearance ends the episode. A timeout or unknown gauge does not. Only a successful system submission suppresses further requests during the episode. After three failures, retries are spaced at least 15 minutes apart, with one earlier retry if the gauge drops to 5%.

The low alert threshold uses the bottom three reported levels. The top-level alert requires a lower reading while charging, followed by the highest level while still charging. A failed read, wake, missing level or loss of connection breaks this sequence. Simultaneous events of one kind share a notification request. Its completion applies only to transmitters that still belong to that request. The two switches share system permission and retain independent preferences.

### Battery history

The running app opens `~/Library/Application Support/<bundle identifier>/BatteryHistory.sqlite3`. Release and trial builds have separate databases. UI tests use temporary databases. Recording is automatic and follows the existing USB refresh cadence. The earlier trial's `recordHistory` preference is ignored.

Schema version 3 uses SQLite `user_version`, Unix milliseconds in UTC and the same hashed transmitter key as nicknames. A newer schema is left untouched. For each refresh that needs persistence, a single transaction on a serial queue writes the selected samples and updates the sessions. Neither serial numbers nor receiver slot numbers are used as database keys. The receiver alone cannot identify a microphone.

The v1 migration separates device metadata, valid samples and interruptions in a single transaction and checks row counts before dropping the old table. A large free list can be reclaimed once after migration. Samples use a WITHOUT ROWID primary key on the local integer device ID and the exact millisecond timestamp. Each saved reading retains the original gauge, estimated percentage and charging flag. WAL uses synchronous FULL on the background queue. Use JSON for transfer because copying a live main file alone can miss recent WAL commits. Older builds cannot open a migrated database.

Keep the latest successful poll per transmitter in memory. For stable readings the first poll at about 120 seconds since the last save (2 seconds of timer tolerance) becomes a checkpoint. Five-minute polls save every time. No additional timer runs. Level changes are saved immediately. Before a charging transition, disconnect, invalid reading, gap, sleep or quit, save the last successful endpoint at its actual timestamp. Export and import preview also flush pending endpoints. A new pending reading invalidates the preview. In-progress charts and details include the latest real reading. An abrupt exit can lose that pending endpoint and the next launch closes the record at the last durable sample.

Only successive readings in the same state contribute time. Measure continuity between consecutive polls even when a poll does not trigger a write. A gap longer than 1.5 times the refresh interval plus five seconds closes the previous session at its last confirmed sample. Explicit failures, pauses, sleep, session changes and restarts also end a session. Cross-midnight sessions keep one identity. Split at calendar day boundaries when calculating totals. A `rise` row represents two readings separated by a disconnect. Exclude these rows from all duration and charge counts.

The UI uses half-open local calendar ranges. Single readings remain inspectable but add no duration or session count. The chart and the list both clip durations to the selected interval. Drill-down changes the range. Selecting a bar narrows the list without changing the overall totals.

JSON version 3 uses `format: MicPulsar`, a `names` dictionary indexed by device key and a `devices` array. Each device holds its hashed key, model, session records with ordered raw readings and gap markers. Timestamps are UTC Unix milliseconds. Omitted optional values are unknown. The export omits SQLite row IDs. The loader validates the version, key format, battery levels, chronology and endpoints before preview. At confirmation it rechecks conflicts inside a SQLite transaction. Imported active sessions become closed snapshots. Existing local names win.

Version 3 uses `identityScheme` set to `serial-sha256-v1`. Compute the lowercase hexadecimal SHA-256 digest of the exact UTF-8 transmitter serial, preserving case and leading zeros. Do not add a newline, vendor, model or other bytes. Only a trusted, unambiguous hardware reading populates the local `devices.serial` column. Raw serial fields never enter the JSON, logs or nickname preferences.

Versions 1 and 2 accept the old scheme `family-serial-sha256-v1` or a missing scheme. The Mini 2 legacy digest used UTF-8 `DJI/MicMini2/<serial>`. The database upgrade tags old keys with `legacy:` until a local serial resolves them. Preserve this tag in a new backup if a legacy transmitter has yet to reconnect. A reconnect rekeys old history or merges both generations in a transaction. Reject unsupported schemes before import.

[HistoryMerge.swift](../Sources/HistoryMerge.swift) takes the union of overlapping same-state intervals and their measured samples. A verified overlap is required to join spans. Conflicting samples stay outside the totals in a separate table. JSON versions 2 and 3 support the optional conflicts array. The import preview checks the connection change count and SQLite data version at confirmation. A refresh during preview requires a new preview.

Opening the panel checks the age of the last successful reading. Failed reads do not advance that timestamp. Reopening within five seconds of a read does not issue another request on the same receiver. The manual refresh button remains available.

[DeviceSettings.swift](../Sources/DeviceSettings.swift) keeps device selection linked to a known transmitter across slot changes. Nicknames are stored locally under the hashed identity key. A missing or ambiguous identity disables editing. Never include actual serial numbers or names in screenshots, test fixtures or bug reports.

When adding a device, include a synthetic fixture in [Test.m](../Tests/Test.m). Report parser coverage and physical verification separately. Include firmware versions when available and remove identifying details from reports.

## Sparkle preview

The preview uses Sparkle 2.11.1. The build downloads the official archive and checks its SHA-256 digest. Set `SPARKLE_ARCHIVE` to a local copy of the same archive for offline builds. Keep preview and normal output directories separate.

```sh
bash build.sh build/preview --sparkle-preview
bash scripts/test.sh build/preview
```

The preview uses an ad hoc signature with a Debug library validation exception. Do not use this exception for a production build. The app verifies both the signed feed and the ZIP using the embedded public key. The preview mirrors the semantic version into both bundle version fields. Automatic checks default to on. Automatic downloads default to off. Users can change both in Settings → General → Software Update. The standard Sparkle driver reports byte counts during interactive downloads. When a background transfer has no byte counts, the view shows indeterminate progress. Local forks should use their own app identifier, signing key and feed before distribution.

For a local trial before the localized feeds are published, use `MIC_PULSAR_LOCAL_TRIAL=1 bash build.sh build/trial --sparkle-preview`. Only the trial checks for the selected feed with an HTTP HEAD request and uses the original signed feed until it sees a successful response. Do not distribute trial builds.

See the [isolated Sparkle lab](SparkleLab.md) to exercise replacement, relaunch and rejection of a modified ZIP with disposable test keys.

### Localized release notes

For each release, add a `## MAJOR.MINOR.PATCH` section with plain `- ` bullets to both changelogs. Run `bash scripts/package-preview.sh` to sign the update ZIP and generate three signed feeds for the same download.

- `appcast.en.xml` and `appcast.zh.xml` each include one language. MicPulsar resolves the current app language on each new check, including scheduled checks.
- `appcast.xml` keeps the original URL for older clients. Separate descriptions tagged with `xml:lang` let Sparkle choose by macOS language preferences. Older versions cannot pass their internal language setting to Sparkle.

Publish the DMG, ZIP and SHA256.txt first. Verify the public download, then copy **all three signed XML files** from the release output to the repository root and publish them in one commit. Test the English and Chinese choices on a Mac set to the opposite language.

## Local packaging

```sh
bash PackageLocal.sh
(cd build && shasum -a 256 -c SHA256.txt)
```

The DMG includes an Applications shortcut and the short [English](install/README.md) and [Chinese](install/README.zh-CN.md) installation notes. Keep those separate from the project home pages. Choose a fresh output directory for a repeat build, for example `bash PackageLocal.sh build/MicPulsar.app build/repack`.

The optional [release script](../Release.sh) handles Developer ID signing and notarization. It requires credentials and an explicit submission flag. The local build and test commands do not submit anything. See the [distribution guide in Chinese](Distribution.zh-CN.md) for details.

## Protocol references

- [DJI Mic Control protocol notes](https://github.com/ShadowBitBasher/DJI-Mic-Control/blob/main/PROTOCOL.md)
- [dji-mic-mo](https://github.com/usokawa/dji-mic-mo)
- [Mic Control on the Mic 3 USB protocol](https://miccontrol.app/blog/reverse-engineering-dji-mic-3-usb-protocol/)
- [Mic Control on battery levels](https://miccontrol.app/blog/dji-mic-3-battery-seven-levels/)
- [DJI Mic Mini Monitor protocol notes](https://github.com/hogancv/dji-mic-mini-monitor/blob/main/docs/PROTOCOL.md)
