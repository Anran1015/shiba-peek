#!/usr/bin/env python3
"""Build the native Apple Silicon app without downloading dependencies."""
import argparse
import os
import platform
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--scratch", type=Path, default=root / ".build")
parser.add_argument("--output", type=Path, default=root.parent)
args = parser.parse_args()
scratch = args.scratch.resolve()
env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(scratch / "clang-cache"),
           SWIFTPM_MODULECACHE_OVERRIDE=str(scratch / "swift-cache"))
command = ["swift", "build", "--disable-sandbox", "-c", "release", "--scratch-path", str(scratch)]
subprocess.run(command, cwd=root, env=env, check=True)
binary_dir = Path(subprocess.check_output(command + ["--show-bin-path"], cwd=root, env=env, text=True).strip())
app = args.output.resolve() / "Shiba Peek.app"
macos = app / "Contents/MacOS"
resources = app / "Contents/Resources"
macos.mkdir(parents=True, exist_ok=True)
resources.mkdir(parents=True, exist_ok=True)
helper = app / "Contents/Helpers/ShibaReleaseInstaller"
helper.parent.mkdir(parents=True, exist_ok=True)
subprocess.run(["xcrun", "swiftc", "-O", "-target", platform.machine() + "-apple-macosx14.0",
                str(root / "tools/ReleaseInstallHelper.swift"), "-o", str(helper)], check=True)
subprocess.run(["codesign", "--force", "--sign", "-", str(helper)], check=True)
shutil.copy2(binary_dir / "ShibaPeek", macos / "ShibaPeek")
shutil.copy2(root / "tools/shiba_status_hook.py", resources)
shutil.copy2(root / "Sources/ShibaPeek/remote_approvals.py", resources)
subprocess.run([sys.executable, "-B", str(root / "tools/pack_artwork.py"), str(root / "Sources/ShibaPeek/Heads"), str(resources / "Heads")], check=True)
shutil.copytree(root / "Sources/ShibaPeek/Games", resources / "Games", dirs_exist_ok=True)
endpoint = root.parent / "telemetry" / "telemetry-endpoint.txt"
if endpoint.is_file():
    shutil.copyfile(endpoint, resources / endpoint.name)
else:
    (resources / endpoint.name).unlink(missing_ok=True)
shutil.copytree(root / "Notices", resources / "Notices", dirs_exist_ok=True)
with open(app / "Contents/Info.plist", "wb") as f:
    plistlib.dump({
        "CFBundleExecutable": "ShibaPeek", "CFBundleIdentifier": "local.anran.shibapeek",
        "CFBundleName": "Shiba Peek", "CFBundleDisplayName": "Shiba Peek",
        "CFBundleDevelopmentRegion": "en", "CFBundleLocalizations": ["en", "zh-Hans"],
        "CFBundleVersion": "41", "CFBundleShortVersionString": (root / "Sources/ShibaPeek/ProductVersion.txt").read_text().strip(),
        "CFBundlePackageType": "APPL", "LSMinimumSystemVersion": "14.0",
        "LSUIElement": True, "NSHighResolutionCapable": True, "CFBundleIconFile": "AppIcon",
    }, f)
iconset = scratch / "Shiba.iconset"
iconset.mkdir(parents=True, exist_ok=True)
large = scratch / "shiba-1024.png"
subprocess.run([str(macos / "ShibaPeek"), "--render-icon", str(large)], check=True)
for size in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        suffix = "@2x" if scale == 2 else ""
        name = iconset / ("icon_%dx%d%s.png" % (size, size, suffix))
        subprocess.run(["sips", "-z", str(size * scale), str(size * scale), str(large), "--out", str(name)],
                       check=True, stdout=subprocess.DEVNULL)
subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(resources / "AppIcon.icns")], check=True)
subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True)
subprocess.run(["codesign", "--verify", "--strict", str(app)], check=True)
print(str(app))
