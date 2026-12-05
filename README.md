# ShrinkRay

**Drop it. Shrink it. Send it.** An OK, nice! menu bar app. Drag anything toward the top of your
screen, a drop card slides out, and you get back something smaller, ready to share.

Built on QuickConvert's top-edge drop mechanism, rebuilt as a general optimizer.

## What it does

| You drop | You get |
|---|---|
| Video (mov, mp4, mkv, webm, avi…) | MP4, H.264 or HEVC. ffmpeg x264/x265 at CRF 18–26 when installed, else Apple's hardware encoder. HDR is tone mapped, rotation baked in, faststart on. Discarded if it wouldn't shrink. |
| PNG | Lossless: oxipng (Zopfli optional). "Smaller" mode: pngquant first. |
| JPEG | Lossless: jpegtran progressive vs. baseline, keeps the smaller one. Metadata stripped, ICC profile kept, rotated photos turned losslessly first. |
| GIF | gifsicle -O3 (optionally → MP4) |
| SVG | svgo if present, else a built-in safe cleaner (editor junk, comments, metadata) |
| HEIC | Kept (already efficient), or → JPEG for sharing |
| BMP / TIFF | → PNG, pixel-identical |
| PDF | qpdf lossless restructure; optional Ghostscript image downsampling |
| WAV / AIFF | → AAC 256k or Apple Lossless (afconvert, built in) |
| docx / pptx / xlsx / odt / epub | Embedded images optimized, repacked at max compression |
| Several items, or a folder | One clean .zip (no .DS_Store/__MACOSX), contents optimized losslessly, revealed in Finder |
| Anything else | Zipped |

With several files, the drop card splits in two: left half **Zip ’em**, right half **Shrink each**.
Files dragged from Photos or Mail (file promises) land in Downloads.

Originals are never touched unless you choose "Replace the original", and then they go to the Trash.

## Install

```bash
scripts/build-app.sh --install
```

First launch shows a short intro and installs the small tools (oxipng, pngquant, gifsicle, qpdf,
MozJPEG) through Homebrew. Without Homebrew it fetches oxipng directly. ffmpeg (≈90 MB static build,
kept in `~/Library/Application Support/ShrinkRay/bin`) and Ghostscript are opt-in under
Settings → Tools. Tools already on the Mac are found and used.

Remove everything: `scripts/uninstall.sh` (Homebrew tools are left alone).

## Command line

```bash
/Applications/ShrinkRay.app/Contents/MacOS/ShrinkRay --optimize <files…> [--zip | --each]
/Applications/ShrinkRay.app/Contents/MacOS/ShrinkRay --demo [multi|settings|onboarding]
```

## Layout

- `Sources/ShrinkRay/Engine`: optimizers, `Pipeline` (naming, replace/trash, cleanup), `JobCenter` (queue: 3 jobs, 1 video at a time), `Zipper`
- `Sources/ShrinkRay/UI`: drop card + edge windows, HUD, menu bar popover, settings, onboarding, brand kit
- `Tools.swift`: finding and installing helper tools
