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

### Panel refresh

Use the selected polling interval as the lifetime of a complete healthy reading. While the USB session is unchanged, suppress panel requests during a read and within five seconds of an attempt. Recovery failures still allow explicit retries. A complete on-demand read moves the next regular poll one interval past completion. Sleep, wake, USB changes and recovery retries retain their own triggers.

### Receiver events

Register IOKit first-match and termination notifications for each supported vendor interface before the initial snapshot. Drain each iterator to arm it and rearm after delivery. Coalesce notices over 80 ms, then compare the live registry session. A changed session clears the old display and ends the old history segment. No concurrent USB read is started during an existing read or reset. Its completion checks the session again. A newly enumerated receiver can need one delayed retry before its reports stabilize. A timeout still follows the existing idle and reset limits.

Reinstall subscriptions on wake. Registration failure enables a temporary four-second registry check. Retry subscriptions at the next scheduled poll or wake. A separate short-lived timer can check notification permission for up to three minutes after a request. Wireless transmitter link changes are detected through receiver reports, independently of USB interface notifications.

With developer logging on, look for `usbSubscribed`, then `usbEvent`, an attachment or detachment and a read with trigger `usb`. A fallback check uses trigger `fallback`. Verify a real detach and attach without panel clicks, a fresh valid gauge, and no unintended reset. An initial successful subscription alone does not verify event delivery.

Keep the last reading time in the layout across the refresh. The anchor test uses a simulated old reading and an imminent scheduled poll to check the window height and the next poll time for both panel and manual reads.

### Check menu bar startup on multiple displays

After the standard tests, build and test the private Trial separately to exercise file logging and recovery verification.

```sh
bash scripts/package-trial.sh
trial="build/trial/MicPulsar Trial.app/Contents/MacOS/MicPulsar"
"$trial" --test-ui
"$trial" --test-anchor
```

Use `/Applications/MicPulsar Trial.app` for every iteration. Keep the historical trial identifier `local.micbar.phasetwo` unchanged to preserve settings and menu bar placement. Leave the release app in place.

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

When developer Trial diagnostics are enabled, the Receiver log records status transitions, wake reads, USB session changes and reconnect results. It omits device identifiers, model names and battery levels.

On a 0x4011 receiver after a Mac restart, the audio input worked while endpoint 0x86 repeatedly returned zero bytes. Longer reads, changing buffer sizes, clearing the endpoint and reselecting alternate setting 0 on interface 6 did not restore reports. A single [USB device reset](https://developer.apple.com/documentation/iousbhost/iousbhostdevice/reset%28%29) re-enumerated the receiver and restored reports. This observation does not distinguish host driver behavior from firmware behavior.

The app retries a silent 0x4011 read after three seconds, including at login and on wake. Two consecutive timeouts in one session allow automatic recovery. A normal report, including `unlinked`, cancels recovery. Busy, unsupported, malformed and absent devices cannot trigger a reset. The public `--read` path remains passive.

Before the second read, check that exactly one matching USB audio device is idle. While activity is detected or unknown, check Core Audio again every five seconds. Once idle, read battery data again before reconnecting. Recheck audio activity before opening the USB device and immediately before resetting it. Resolve the parent of the same interface registry entry and never seize the device. A reset briefly disconnects the device and may change the default audio input.

Allow one automatic attempt per continuous outage and at least five minutes between automatic resets. Only an `ok` or `unlinked` report ends the outage, so re-enumeration alone cannot create a reset loop. Explicit refresh can retry after 30 seconds and uses the same idle checks. An early retry waits for the remaining cooldown. These limits are in memory. The test suite injects simulated activity, time and reconnect results. For a hardware check, verify a new USB session, a fresh reading and the default input. Trial builds show “Trial” in the panel, menu bar tooltip and About.

```sh
/usr/bin/log show --last 2h --style compact --predicate 'subsystem == "local.micbar.djiusb" AND category == "Receiver"'
```

### Review local diagnostics

Only the private developer Trial includes the file writer and Settings → General → Local diagnostics. The packaging script builds with `--developer-trial` and `DEVELOPER_TRIAL`. The app also checks the Trial bundle identifier. Do not distribute this build. Standard and Sparkle builds omit this feature. Automatic recovery and battery history work independently in all builds.

For a Trial-only settings section use `SettingsGroup(..., availability: .trialOnly(l))`. For a shared section mark only the specific `SettingsRow` with that argument. Keep implementation code for private features inside `#if DEVELOPER_TRIAL`. Each availability marker controls both visibility and its localized badge.

Developer logging defaults to on. It writes newline-delimited JSON to `~/Library/Logs/local.micbar.phasetwo/MicPulsar-YYYY-MM-DD.log`. Files rotate on write at 14 days or 8 MiB. Filenames use local dates, timestamps use UTC. A random run tag groups events within a launch. Turning it off stops new writes and clears the last recovery indicator. Existing files can be removed manually. No audio, serials, nicknames or battery levels are logged. There is no upload or reporting mechanism.

Run `python3 scripts/review-diagnostics.py --days 3` locally. Check the switch and the observation window before drawing conclusions. Never commit logs or the history database.

- Compare read triggers and states with sleep, wake, stale reads and storage failures. `recoveredWithoutReset` means a fresh battery reading arrived without an accepted USB reset.
- A `reconnectRequested` may be blocked by a last-minute activity check. A `reconnectAccepted` means macOS accepted a reset request. Only `batteryRestored` confirms a usable gauge on a new USB session within 60 seconds. Its `ms` field is the delay since acceptance. The `manual` flag separates explicit retries from automatic ones.
- `reportsOnly` records an intermediate status report without verified recovery. A missing, interrupted or expired verification is inconclusive. Check subsequent reads and session changes. Do not infer a successful fix from a quiet log.
- Reproduce observed defects with isolated fixtures, add regression tests, and rerun standard and Trial tests. Keep the operating microphone connected during investigation.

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

The UI uses half-open local calendar ranges. Multi-day lists show daily totals. Selecting a date opens that day’s curve and periods. Short interruptions (quit, restart, timeout, busy or unknown) of up to 120 seconds can join adjacent periods of the same type when the battery direction is consistent. Exclude unobserved time, preserve separate curve segments, and keep explicit disconnects, sleep and charging transitions separate. Closed single readings add no duration and do not appear as standalone periods. Raw samples and interruption reasons stay in storage and backups. Runtime medians still use complete original sessions.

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

The localized feeds have been available since 1.4.0. Each update check resolves the current language directly. For a private Trial use `bash scripts/package-trial.sh` in its separate build directory. Do not distribute trial builds.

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
