# SnapName

Local screenshot renamer.

## Current step

The native macOS app is now the preferred path:

```sh
open dist/SnapName.app
```

`SnapName.app` is a menu-bar app. It watches `~/Pictures/Screenshots`, ignores files that already existed when it launched, and renames new macOS screenshot files after they finish writing.

For normal installation, download the `.dmg` from GitHub Releases, open it, and drag `SnapName.app` to Applications.

The release build is unsigned/ad-hoc signed. On first launch, macOS may require a manual override in System Settings > Privacy & Security > Open Anyway, or:

```sh
xattr -dr com.apple.quarantine /Applications/SnapName.app
open /Applications/SnapName.app
```

The app bundles Apple’s official FastVLM 0.5B model in the app bundle:

- Core ML runs the FastViT-HD vision tower.
- MLX Swift runs the language decoder.
- ImageIO writes metadata directly; no Python or ExifTool is needed at runtime.

Build it from source:

```sh
./setup_fastvlm_official.sh

xcodebuild \
  -project native/SnapNameApp/FastVLM.xcodeproj \
  -scheme 'FastVLM App' \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath native/SnapNameApp/DerivedData \
  build

ditto native/SnapNameApp/DerivedData/Build/Products/Release/SnapName.app dist/SnapName.app
```

For testing against a temporary folder instead of the real screenshots folder:

```sh
SNAPNAME_SCREENSHOTS_DIR=/tmp/snapname-test dist/SnapName.app/Contents/MacOS/SnapName
```

## Python Prototype

Run the watcher with the official Apple FastVLM backend:

```sh
./snapname_watch.py
```

The default preset is:

```text
fastvlm-local/0.5b-fp16
```

That is Apple’s official FastVLM 0.5B Apple Silicon export, run through Apple’s documented patched `mlx-vlm` path. The watcher automatically re-runs itself under `.venv-fastvlm` when the `fastvlm` preset is used.

Then take a screenshot with `Shift` + `Command` + `3` or `Shift` + `Command` + `4`.

The watcher ignores screenshots that already existed when it started. New macOS screenshot image files in `~/Pictures/Screenshots` are renamed after they finish writing:

```text
Screenshot 2026-04-27 at 6.09.59 PM.png
terminal-pytest-failure-stack-trace.png
```

Labels default to 4-8 descriptive words. The cleaner removes common model filler, first-person guesses, and relationship guesses before slugifying the result.
If a generated filename already exists, the watcher appends a numeric suffix such as `terminal-pytest-failure-stack-trace-2.png`.

By default the watcher also writes a longer VLM-generated description into image metadata using ExifTool. It writes common description/comment fields including `ImageDescription`, XMP `Description`, IPTC `Caption-Abstract`, and PNG `Comment`.

## Setup

This machine is already set up. To recreate the official FastVLM runtime:

```sh
./setup_fastvlm_official.sh
```

The setup script:

- clones Apple’s official `ml-fastvlm` repo
- clones `mlx-vlm`, checks out Apple’s documented commit, and applies Apple’s FastVLM patch
- creates `.venv-fastvlm` with Apple-era inference dependencies
- downloads Apple’s official 0.5B app-format model into `fastvlm-local/0.5b-fp16`
- downloads the InsightKeeper 0.5B 4-bit FastVLM checkpoint and copies it into `fastvlm-local/insightkeeper-0.5b-4bit` with Hugging Face cache symlinks dereferenced

For the quantized FastVLM checkpoint:

```sh
python3 snapname_watch.py --preset fastvlm-4bit
```

That uses `InsightKeeper/FastVLM-0.5B-MLX-4bit`. Locally it is about 839 MB, versus about 1.7 GB for Apple’s official 0.5B FP16 app-format model. In a quick test on a video-frame screenshot, the 4-bit model produced `sitting-person`; Apple’s FP16 model produced `two-individuals`.

Use the placeholder backend when you want to test the watcher without loading a model:

```sh
python3 snapname_watch.py --backend placeholder
```

Disable metadata writing:

```sh
python3 snapname_watch.py --no-metadata
```

SmolVLM fallbacks are still available:

```sh
python3 snapname_watch.py --preset balanced
python3 snapname_watch.py --preset tiny
```

`balanced` uses `mlx-community/SmolVLM-500M-Instruct-4bit`. `tiny` uses `mlx-community/SmolVLM-256M-Instruct-4bit`. In testing, both were less reliable for screenshot names than FastVLM.

## Options

```sh
python3 snapname_watch.py --backend mlx
python3 snapname_watch.py --preset fastvlm
python3 snapname_watch.py --preset fastvlm-4bit
python3 snapname_watch.py --preset balanced
python3 snapname_watch.py --preset tiny
python3 snapname_watch.py --model fastvlm-local/0.5b-fp16
python3 snapname_watch.py --max-tokens 32
python3 snapname_watch.py --description-tokens 220
python3 snapname_watch.py --no-metadata
python3 snapname_watch.py --dir ~/Pictures/Screenshots
python3 snapname_watch.py --include-existing
python3 snapname_watch.py --interval 0.5
```
