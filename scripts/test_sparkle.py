"""Local signed update smoke test. Optional first-install tests use a unique lab folder."""
import argparse
import hashlib
import http.server
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import threading
import time
import uuid

parser = argparse.ArgumentParser()
parser.add_argument("sdk", type=Path, help="Extracted official Sparkle 2.11.1 SPM archive")
parser.add_argument("--debug-signing", action="store_true", required=True,
                    help="Apply Sparkle's Debug-only library validation exception to both lab copies")
parser.add_argument("--tamper", action="store_true", help="Serve an archive modified after signing")
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--first-install", action="store_true", help="Download a DMG with Chrome, then test a quarantined install")
mode.add_argument("--installed-control", action="store_true", help="Local build control in the same writable Applications directory")
args = parser.parse_args()
os.chdir(Path(__file__).resolve().parents[1])
root = Path(tempfile.mkdtemp(prefix="lab-run-", dir="build")).resolve()
print(root, flush=True)
identifier = "local.micpulsar.lab." + uuid.uuid4().hex
name = "MicPulsarLab.app"
archive = root / "update.zip"
events = Path.home() / "Library/Caches" / (identifier + ".events.log")
requests = []
payloads = {}


def run(*args, **kwargs):
    return subprocess.check_output(args, **kwargs).decode().strip()


class Feed(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?")[0]
        if path not in payloads:
            self.send_error(404)
            return
        requests.append(path)
        data = payloads[path]
        with (root / "requests.log").open("a") as journal:
            print(self.log_date_time_string(), path, self.headers.get("User-Agent", ""), file=journal)
        self.send_response(200)
        if path.endswith(".dmg"):
            self.send_header("Content-Type", "application/x-apple-diskimage")
            self.send_header("Content-Disposition", f'attachment; filename="{path[1:]}"')
        else:
            self.send_header("Content-Type", "application/xml" if path.endswith(".xml") else "application/zip")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Feed)
url = "http://127.0.0.1:%d/" % server.server_port
# Private material is ephemeral and only travels through pipes.
private, public = run("swift", "-module-cache-path", "build/lab-source/modules", "-e", """
import Foundation
import CryptoKit
let k = Curve25519.Signing.PrivateKey()
print(k.rawRepresentation.base64EncodedString())
print(k.publicKey.rawRepresentation.base64EncodedString())
""").splitlines()


# Only isolated, disposable debug copies receive this entitlement.
entitlements = root / "debug.plist"
entitlements.write_bytes(plistlib.dumps({"com.apple.security.cs.disable-library-validation": True}))


def make_app(kind, folder, version):
    app = folder / name
    run("ditto", "build/lab-" + kind + "/MicPulsar.app", app)
    plist = app / "Contents/Info.plist"
    info = plistlib.loads(plist.read_bytes())
    info.update(CFBundleIdentifier=identifier, CFBundleName="MicPulsarLab",
                CFBundleDisplayName="MicPulsarLab", CFBundleVersion=version,
                CFBundleShortVersionString=version, SUFeedURL=url+"appcast.xml",
                SUPublicEDKey=public, SUEnableAutomaticChecks=True,
                SUAutomaticallyUpdate=True, SUVerifyUpdateBeforeExtraction=True,
                SUSendProfileInfo=False)
    plist.write_bytes(plistlib.dumps(info))
    run("codesign", "--force", "--sign", "-", "--options", "runtime",
        "--entitlements", entitlements, app)
    run("codesign", "--verify", "--strict", "--deep", app)
    return app


def digest(app):
    return hashlib.sha256((app / "Contents/MacOS/MicPulsar").read_bytes()).hexdigest()


source = make_app("source", root, "1.4.0")
target = make_app("target", root / "package", "1.4.1")
before, after = digest(source), digest(target)
assert before != after
run("ditto", "-c", "-k", "--keepParent", target, archive)
signer = args.sdk / "bin/sign_update"
signature = run(signer, "--ed-key-file", "-", "-p", archive, input=private.encode())
run(signer, "--ed-key-file", "-", "--verify", archive, signature, input=private.encode())
del private
data = bytearray(archive.read_bytes())
if args.tamper:
    data[len(data)//2] ^= 1
payloads["/update.zip"] = data
payloads["/appcast.xml"] = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel><title>Local MicPulsar Lab</title><item><title>1.4.1</title>
<sparkle:version>1.4.1</sparkle:version><sparkle:shortVersionString>1.4.1</sparkle:shortVersionString>
<enclosure url="{url}update.zip" sparkle:edSignature="{signature}" length="{len(data)}" type="application/octet-stream"/>
</item></channel></rss>""".encode()
threading.Thread(target=server.serve_forever, daemon=True).start()


def quarantine(path):
    result = subprocess.run(["/usr/bin/xattr", "-p", "com.apple.quarantine", path],
                            text=True, capture_output=True)
    return result.stdout.strip() if result.returncode == 0 else ""


def install_from_download():
    filename = "MicPulsarLab-" + root.name + ".dmg"
    dmg = root / filename
    image = root / "image"
    image.mkdir()
    run("ditto", source, image / name)
    run("hdiutil", "create", "-volname", root.name, "-srcfolder", image, "-format", "UDZO", "-fs", "HFS+", dmg)
    payloads["/"+filename] = dmg.read_bytes()
    download = Path.home() / "Downloads" / filename
    assert not download.exists()
    print("Chrome download:", download, flush=True)
    run("open", "-g", "-a", "Google Chrome", url + filename)
    for _ in range(600):
        if download.exists() and download.stat().st_size == dmg.stat().st_size:
            break
        time.sleep(.5)
    else:
        raise TimeoutError("Chrome did not save the lab DMG in Downloads")
    if download.is_symlink() or download.read_bytes() != payloads["/"+filename]:
        raise ValueError("The downloaded DMG does not match the local image")
    dmgtag = quarantine(download)
    print("DMG quarantine:", dmgtag, flush=True)
    if not dmgtag:
        raise ValueError("Need a quarantined browser download")
    mount = root / "mount"
    run("hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", mount, download)
    try:
        print("mounted app quarantine:", quarantine(mount / name), flush=True)
        # A command-line copy may trigger App Translocation even in /Applications.
        # Make the same explicit Finder copy as a person installing from a DMG.
        run("open", location, mount)
        print(f"Drag {mount / name} into {location} using Finder. Do not launch it yet.", flush=True)
        for _ in range(600):
            if installed.is_dir() and subprocess.run(
                ["codesign", "--verify", "--strict", "--deep", installed],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
            ).returncode == 0:
                break
            time.sleep(.5)
        else:
            raise TimeoutError("Finder copy not completed")
    finally:
        run("hdiutil", "detach", mount)
    download.rename(root / "browser-download.dmg")
    assert requests and set(requests) == {"/"+filename}, requests
    requests.clear()
    apptag = quarantine(installed)
    print("installed quarantine:", apptag, flush=True)
    if not apptag:
        raise ValueError("Do not launch an unquarantined copy for the first-install test")


def stage_install():
    location.mkdir(mode=0o700)
    print("Lab install:", installed, flush=True)
    if args.first_install:
        install_from_download()
    else:
        run("ditto", source, installed)
    assert digest(installed) == before
    run("codesign", "--verify", "--strict", "--deep", installed)
    if args.first_install:
        for cmd in [["syspolicy_check", "distribution", installed], ["spctl", "-a", "-vv", "-t", "execute", installed]]:
            assessment = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            print(cmd[0], assessment.returncode, assessment.stdout[:1200], flush=True)
            (root / (cmd[0]+".txt")).write_text(assessment.stdout)


location = Path("/Applications") / ("MicPulsarLab-" + root.name)
installed = location / name
binary = None
events.touch(mode=0o600, exist_ok=False)
print("signing: ad hoc + runtime with Debug library validation exception", flush=True)
try:
    if args.first_install or args.installed_control:
        stage_install()
        source = installed
    binary = source / "Contents/MacOS/MicPulsar"
    launch = subprocess.Popen(["open", "-n", "-g", source])
    last = ""
    for i in range(2400 if args.first_install else 200):
        time.sleep(.25)
        log = events.read_text()
        if i == 24 and not log:
            print("No app entry yet. LaunchServices result:", launch.poll(), "requests:", requests, flush=True)
        if log != last:
            print(log[len(last):][:480], end="", flush=True)
            last = log
        if " source 1.4.0 " in log and "/AppTranslocation/" in log.splitlines()[0]:
            pid = log.split()[0]
            actual = Path(run("ps", "-p", pid, "-o", "comm="))
            if actual == Path(log.splitlines()[0].split(" ", 3)[3]) / "Contents/MacOS/MicPulsar":
                binary = actual
            raise RuntimeError("App Translocation detected. This is not an in-place launch.")
        if " abort " in log or " noUpdate" in log:
            break
    else:
        raise TimeoutError("No completed update cycle")
    assert requests[0] == "/appcast.xml" and "/update.zip" in requests, requests
    lines = log.splitlines()
    old = int(lines[0].split()[0])
    if args.tamper:
        # Sparkle 2.11.1 reports failed pre-extraction verification as SUInstallationError.
        assert " abort SUSparkleErrorDomain 4005" in log and "EdDSA signature does not match" in log
        assert " ready" not in log and " target " not in log
        assert digest(source) == before
        run("codesign", "--verify", "--deep", "--strict", source)
        print("PASS: rejected modified payload; old executable preserved")
    else:
        new = int(next(line.split()[0] for line in lines if " target 1.4.1 " in line))
        assert old != new and " ready" in log and " noUpdate" in log
        assert " found 1.4.1" in log and " downloaded" in log and " relaunching" in log
        assert requests.count("/update.zip") == 1 and requests.count("/appcast.xml") >= 2
        assert run("ps", "-p", str(new), "-o", "comm=") == str(binary)
        assert subprocess.run(["ps","-p",str(old)], stdout=subprocess.DEVNULL).returncode != 0
        assert digest(source) == after
        assert plistlib.loads((source/"Contents/Info.plist").read_bytes())["CFBundleVersion"] == "1.4.1"
        run("codesign", "--verify", "--deep", "--strict", source)
        print("PASS: downloaded, installed and relaunched; verified PID, path, version, hash, signature and second check")
finally:
    server.shutdown()
    server.server_close()
    for row in run("ps", "-A", "-o", "pid=,comm=").splitlines():
        pid, _, path = row.strip().partition(" ")
        if binary is not None and path.strip() == str(binary):
            os.kill(int(pid), 15)
    events.rename(root / "events.log")
    if location.is_dir():
        print("Final quarantine:", quarantine(installed), flush=True)
        time.sleep(1)
        if not installed.exists() or plistlib.loads((installed/"Contents/Info.plist").read_bytes())["CFBundleIdentifier"] == identifier:
            shutil.move(location, root / "tested-install")
