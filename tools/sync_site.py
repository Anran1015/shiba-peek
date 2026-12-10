#!/usr/bin/env python3
"""Build the showcase from native resources and a vendored head-pat preview."""
from __future__ import annotations

import argparse
import filecmp
import json
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, __version__ as pillow_version

COATS = {"black": "", "golden": "golden-", "sesame": "sesame-", "white": "white-"}
PET = Path("docs/assets/pet")
PAT = PET / "pat"
REPO_URL = "https://github.com/Anran1015/shiba-peek"
VERSION = r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}"
RELEASE_MARKER = "<!-- published-release -->"


def write_json(path: Path, data: dict) -> None:
    path.write_bytes((json.dumps(data, indent=2, ensure_ascii=False) + "\n").encode())


def release_data(repo: Path, tag: str | None) -> dict:
    if tag is None:
        # The checked-in release line is the offline snapshot, including in source ZIPs.
        readme = (repo / "README.md").read_text(encoding="utf-8")
        pattern = (rf"^Release \*\*(v{VERSION})\*\* includes \*\*Mac ({VERSION})\*\*"
                   rf" and \*\*Windows ({VERSION}(?:\.[0-9]+)?)\*\*\..* {RELEASE_MARKER}$")
        matches = re.findall(pattern, readme, re.MULTILINE)
        if len(matches) != 1:
            raise ValueError("README.md must contain one marked published tag, Mac version and Windows version")
        tag, mac, windows = matches[0]
    else:
        if not re.fullmatch("v" + VERSION, tag):
            raise ValueError(f"Expected a stable vMAJOR.MINOR.PATCH release tag, got {tag!r}")

        def tagged_version(path: str, pattern: str) -> str:
            source = subprocess.check_output(
                ["git", "-C", str(repo), "show", f"refs/tags/{tag}:{path}"], text=True
            )
            matches = re.findall(pattern, source)
            if len(matches) != 1:
                raise ValueError(f"Expected one package version in {tag}:{path}")
            return matches[0]

        version_file = "mac/Sources/ShibaPeek/ProductVersion.txt"
        has_version_file = subprocess.check_output(
            ["git", "-C", str(repo), "ls-tree", "--name-only", f"refs/tags/{tag}", "--", version_file], text=True
        ).strip()
        if has_version_file:
            mac = tagged_version(version_file, rf"\A({VERSION})\s*\Z")
        else:
            mac = tagged_version("mac/tools/build.py", rf'"CFBundleShortVersionString"\s*:\s*"({VERSION})"')
        windows = tagged_version("windows/Source/Info.cs", rf'AssemblyFileVersion\(\s*"({VERSION}\.[0-9]+)"\s*\)')
        windows = windows.removesuffix(".0")

    downloads = f"{REPO_URL}/releases/latest/download"
    return {
        "tag": tag, "macVersion": mac, "windowsVersion": windows,
        "releaseNotesUrl": f"{REPO_URL}/releases/tag/{tag}",
        "macDownloadUrl": f"{downloads}/Shiba-Peek-Mac.zip",
        "windowsDownloadUrl": f"{downloads}/Shiba-Peek-Windows.zip",
    }


def stage_release_lines(repo: Path, stage: Path, release: dict) -> None:
    tag, mac, win = release["tag"], release["macVersion"], release["windowsVersion"]
    url = release["releaseNotesUrl"]
    lines = {
        "README.md": f"Release **{tag}** includes **Mac {mac}** and **Windows {win}**. [Release notes and checksums]({url})",
        "README.zh-CN.md": f"**{tag}** 包含 **Mac {mac}** 和 **Windows {win}**。[更新说明与校验值]({url})",
    }
    for name, line in lines.items():
        original = (repo / name).read_bytes()
        updated, count = re.subn(rb"(?m)^.* " + RELEASE_MARKER.encode() + rb"(?=\r?$)",
                                 (line + " " + RELEASE_MARKER).encode(), original)
        if count != 1:
            raise ValueError(f"Expected one {RELEASE_MARKER} line in {name}")
        (stage / name).write_bytes(updated)


def save_webp(src: Path, dst: Path, quality: int) -> None:
    with Image.open(src) as im:
        im.convert("RGBA").save(dst, "WEBP", quality=quality, method=5)


def pack_atlas(frames: list[Path], cols: int, dst: Path, quality: int) -> None:
    with Image.open(frames[0]) as first:
        w, h = first.size
    rows = (len(frames) + cols - 1) // cols
    sheet = Image.new("RGBA", (w * cols, h * rows))
    for i, frame in enumerate(frames):
        with Image.open(frame) as im:
            if im.size != (w, h):
                raise ValueError(f"Unexpected frame dimensions in {frame}")
            sheet.paste(im.convert("RGBA"), (i % cols * w, i // cols * h))
    sheet.save(dst, "WEBP", quality=quality, method=5)


def stage_native(repo: Path, stage: Path) -> None:
    source = repo / "mac/Sources/ShibaPeek"
    heads, pet = source / "Heads", stage / PET
    pet.mkdir(parents=True, exist_ok=True)
    games = stage / "docs/games"
    games.mkdir(parents=True)
    shutil.copyfile(source / "Games/shiba-fetch.html", games / "fetch.html")
    shutil.copyfile(source / "Games/desktop-fetch.js", games / "desktop-fetch.js")

    for name in ("ledge-bounds.json", "walk-blink-offsets.json"):
        shutil.copyfile(heads / name, pet / name)
    for name in ("sleep-marks", "sleep-marks-left"):
        save_webp(heads / f"{name}.png", pet / f"{name}.webp", 86)
    save_webp(heads / "icon-master.png", pet / "icon.webp", 90)
    with Image.open(heads / "icon-master.png") as im:
        icon = im.convert("RGBA").resize((128, 128), Image.Resampling.LANCZOS)
        icon.save(pet.parent / "favicon.png")

    poses = ("rest", "rest-blink", "hover", "hover-blink", "full", "full-blink", "full-gaze",
             "full-nap", "full-nap-left", "curious-head", "curious-underlay", "wag-atlas")
    for coat, prefix in COATS.items():
        for pose in poses:
            save_webp(heads / f"{prefix}{pose}.png", pet / f"{coat}-{pose}.webp",
                      82 if pose == "wag-atlas" else 88)
        for page in range(6):
            stem = f"{coat}-ledge-{page}"
            save_webp(heads / f"{stem}.png", pet / f"{stem}.webp", 80)
        save_webp(heads / f"{coat}-walk-blink.png", pet / f"{coat}-walk-blink.webp", 88)
        frames = [heads / f"{coat}-stand.png", *(heads / f"{coat}-walk-{i:02}.png" for i in range(24))]
        pack_atlas(frames, 5, pet / f"{coat}-walk-atlas.webp", 84)


def stage_pat(repo: Path, stage: Path) -> list[Path]:
    heads = repo / "mac/Sources/ShibaPeek/Heads"
    vendored = repo / PAT
    native = sorted(path for path in heads.glob("head-pat-*") if path.is_file())
    # While the native feature is awaiting merge, the checked-in snapshot is the input.
    source = heads if native else vendored
    required = {"head-pat-motion.json", "head-pat-mitten.png"}
    required.update(f"head-pat-{coat}-{part}.webp" for coat in COATS for part in ("expression", "shake", "tail"))
    missing = sorted(name for name in required if not (source / name).is_file())
    if missing:
        raise ValueError(f"Incomplete head-pat family in {source}: {', '.join(missing)}")
    clock = json.loads((source / "head-pat-motion.json").read_bytes())
    if not clock["steps"] or not clock["reduced"] or min(clock["fps"], clock["duration"], clock["reducedDuration"]) <= 0:
        raise ValueError(f"Invalid head-pat motion clock in {source}")

    # Retire only old preview outputs and files removed from the native family.
    obsolete = [PAT / f"{coat}-{part}.webp" for coat in COATS for part in ("body", "heads", "shake", "tail")]
    obsolete.extend([PAT / "pat-meta.json", PAT / "glove-round.svg"])
    if native:
        target = stage / PAT
        target.mkdir(parents=True)
        for path in native:
            shutil.copyfile(path, target / path.name)
        obsolete.extend(PAT / path.name for path in vendored.glob("head-pat-*")
                        if path.is_file() and not (target / path.name).exists())
    return obsolete


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--release-tag", help="refresh the published versions from this local Git tag")
    args = parser.parse_args()
    if pillow_version != "11.3.0":
        parser.error("Use the Pillow 11.3.0 wheel to reproduce the checked-in assets")

    repo = args.repo.resolve()
    release = release_data(repo, args.release_tag)
    # Stage on the destination filesystem. A bad input must not publish half a preview.
    (repo / "docs/assets").mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=repo / "docs/assets") as scratch:
        stage = Path(scratch)
        stage_release_lines(repo, stage, release)
        obsolete = stage_pat(repo, stage)
        obsolete.extend(PET / f"{coat}-tail-twitch.webp" for coat in COATS)
        obsolete.append(PET / "tail-twitch.json")
        stage_native(repo, stage)
        write_json(stage / "docs/assets/site-data.json", {"release": release, "pat": True})

        changed = []
        for src in sorted(stage.rglob("*")):
            if src.is_file():
                relative = src.relative_to(stage)
                dst = repo / relative
                if not dst.exists() or not filecmp.cmp(src, dst, shallow=False):
                    dst.parent.mkdir(parents=True, exist_ok=True)
                    src.replace(dst)
                    changed.append(str(relative))
        for relative in obsolete:
            if (repo / relative).exists():
                (repo / relative).unlink()
                changed.append(str(relative))
    print(f"{release['tag']}: {len(changed)} files changed", *changed, sep="\n")


if __name__ == "__main__":
    main()
