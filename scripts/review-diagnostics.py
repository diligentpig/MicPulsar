#!/usr/bin/env python3
"""Read local MicPulsar diagnostics. Print aggregate counts, never raw records."""
import argparse
from collections import Counter
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
from statistics import median


def summarize(folder, start, stop):
    states, triggers, events, results = Counter(), Counter(), Counter(), Counter()
    times, restored, runs = [], [], set()
    invalid = 0
    for path in sorted(folder.glob("MicPulsar-????-??-??.log")):
        if not path.is_file() or path.is_symlink():
            continue
        with path.open("rb") as stream:
            for line in stream:
                try:
                    row = json.loads(line)
                    stamp = datetime.fromisoformat(row["time"].replace("Z", "+00:00"))
                    if not start <= stamp <= stop:
                        continue
                    event = row["event"]
                    runs.add(row["run"])
                    if event == "read":
                        state = row["state"]
                        if state in ("ok", "timeout", "busy", "unknown", "unlinked", "legacy", "absent"):
                            states[state] += 1
                        if row["trigger"] in ("manual", "wake", "launch", "retry", "scheduled", "panel", "idle", "reconnect", "usb", "fallback"):
                            triggers[row["trigger"]] += 1
                        if type(row.get("ms")) is int:
                            times.append(row["ms"])
                    if event in ("usbSubscribed", "usbEvent", "usbFallback", "attached", "detached", "timeout", "recoveredWithoutReset", "waitingForIdle", "idle", "recoveryFailed",
                                 "sleep", "wake", "staleRead", "cooldown", "historyUnavailable", "historyAvailable"):
                        events[event] += 1
                    if event in ("reconnectRequested", "reconnectBlocked", "reconnectAccepted", "reconnectRejected",
                                 "batteryRestored", "verificationExpired", "reportsOnly"):
                        mode = "manual" if row["manual"] else "auto"
                        results[(mode, event)] += 1
                        if event == "batteryRestored" and mode == "auto":
                            restored.append((stamp, row["ms"]))
                except (ValueError, TypeError, KeyError, AttributeError):
                    invalid += 1
    print("Local time:", start.astimezone().isoformat(timespec="minutes"), "to", stop.astimezone().isoformat(timespec="minutes"))
    print("Runs:", len(runs), "  Invalid/incomplete lines:", invalid)
    print("Read states:", dict(states), "  Triggers:", dict(triggers))
    if times:
        print("Read latency (ms): median", median(times), "max", max(times))
    print("Events:", dict(events))
    for mode in ("auto", "manual"):
        print(mode, {key: results[mode, key] for key in ("reconnectRequested", "reconnectBlocked", "reconnectAccepted",
              "reconnectRejected", "reportsOnly", "batteryRestored", "verificationExpired")})
    if restored:
        print("Last verified automatic recovery:", max(restored)[0].astimezone().isoformat(timespec="seconds"))
        print("Reset to battery reading, median (ms):", median(duration for _, duration in restored))
    else:
        print("No verified automatic recovery in this window. This alone does not indicate failure.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--days", type=int, default=3, choices=range(1, 15))
    args = parser.parse_args()
    bundle = "local.micbar.phasetwo"
    now = datetime.now(timezone.utc)
    summarize(Path.home() / "Library" / "Logs" / bundle, now - timedelta(days=args.days), now)
