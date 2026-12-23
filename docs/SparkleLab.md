# Local Sparkle verification

Run this experiment on an Apple silicon Mac with a logged-in desktop. It exercises two standalone test hosts with no USB access, a unique bundle ID and a disposable signing key. The version numbers below are test fixtures. The host is compiled separately and never linked into MicPulsar. Never distribute the lab builds.

## Reproduce

Use the extracted **Sparkle 2.11.1** Swift Package Manager archive. Its SHA-256 is `a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628`. Set `sdk` to the directory containing `Sparkle.xcframework` and `bin/sign_update`. Run these commands from the project root.

```bash
(
    set -e
    bash scripts/build-sparkle-lab.sh "$sdk"
    python3 scripts/test_sparkle.py "$sdk" --debug-signing
    python3 scripts/test_sparkle.py "$sdk" --debug-signing --tamper
)
```

The harness hosts the feed and ZIP on 127.0.0.1 for the test duration. It signs the archive via a temporary CryptoKit key passed to Sparkle over stdin. No keychain entry is needed. Each run writes an event log under `build/lab-run-*/events.log`. Sparkle reports code 1001 after the final check when the new app is current.

The harness launches the source once. Sparkle performs the background download and installation. The test invokes Sparkle’s immediate installation callback as soon as the archive is ready. Only Sparkle relaunches the target. The test checks the new process, path, executable hash, signature, version, and follow-up request. The tamper test changes a byte after signing and requires a signature rejection plus the original executable and valid bundle signature.

## Original experiment on macOS 27.3

| Configuration | Result |
| --- | --- |
| Ad hoc, Hardened Runtime, default library validation | dyld rejects the embedded framework because the Team IDs do not match |
| Ad hoc, no Hardened Runtime, isolated first trial | 1.4.0 upgraded to 1.4.1 and relaunched |
| Ad hoc, Hardened Runtime, Debug library validation exception | 1.4.0 upgraded to 1.4.1 and relaunched |
| Same Debug configuration with a modified ZIP | Sparkle rejected the archive and 1.4.0 remained installed |

The [Sparkle setup guide](https://sparkle-project.org/documentation/) limits the library validation exception to Debug builds. The ad hoc preview also uses this exception. Do not use it for Developer ID distribution.

## First launch after a browser download

The following tests require write access to a new subdirectory of `/Applications`. They use a dedicated app named `MicPulsarLab.app` and a random identifier for each run. Leave the regular MicPulsar running.

```bash
python3 scripts/test_sparkle.py "$sdk" --debug-signing --installed-control
python3 scripts/test_sparkle.py "$sdk" --debug-signing --installed-control --tamper
python3 scripts/test_sparkle.py "$sdk" --debug-signing --first-install
```

The control tests copy a local build. The first-install test asks Chrome to download a DMG from a loopback server. If prompted, save the suggested name in Downloads. The script verifies the bytes, checks the download quarantine attribute and mounts the disk image read-only. Drag the lab app in Finder from that volume to the empty test directory opened alongside it. The script checks the copied signature, ejects the volume and requires the copied app to have a quarantine attribute before attempting launch. It never clears quarantine or changes the system’s security settings.

The harness captures the output of `syspolicy_check distribution` and `spctl` in its run directory. It opens the installed copy via Launch Services and waits up to ten minutes for the first launch and upgrade. An exit status of zero from `open` only means that the request was submitted. The process must write a source event to establish that it ran. An approval decision belongs to the person testing on the Mac. Only consider the [per-app prompt](https://support.apple.com/102445) for a build whose identity and origin you have verified. After the run the script moves the test installation into the ignored build directory.

### Results on macOS 27.3 with Gatekeeper enabled

* Chrome marked the DMG as downloaded. The installed app carried the same quarantine event identifier.
* The app passed the deep signature integrity check. The distribution check warned about ad hoc signing and reported a missing notarization ticket as fatal. Gatekeeper rejected the first launch. The system displayed an alert that Apple could not verify the lab app was free of malware.
* The existing 1.3.1 build without Sparkle received the same two distribution findings. That comparison only used the static distribution check. The running production copy stayed open.
* After the user approved the downloaded lab app, macOS launched the initial command-line copy under App Translocation. The original lab logger assumed a writable file beside the app and crashed before the updater could start. The revised logger writes to a unique file under the user cache directory, and the harness now requests a Finder installation and detects translocated launches.
* The successful download test used the same already-approved app moved by Finder, retaining its quarantine event ID. After restarting the original loopback feed with its original ZIP and signature, 1.4.0 launched in place, downloaded the ZIP once and relaunched as 1.4.1. The new executable matched the target bytes and passed deep signature verification. A separate cold start also ran 1.4.1 and fetched only the feed. No second user approval was required on this machine.
* The revised logger passed both local controls and the workspace update. The complete browser test above used the original binaries with the Finder move after approval. The revised drag-before-launch procedure has not been repeated on a fresh Mac.
* Both local controls ran in writable subdirectories of `/Applications`. The valid update replaced the executable and relaunched 1.4.1. The modified update failed signature verification and left 1.4.0 in place.

The harness preconfigures automatic updates and requests immediate installation through Sparkle. It does not simulate a managed account, a read-only destination, public hosting, manual update UI or a clean second Mac.
