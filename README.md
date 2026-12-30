# Direct USB Cam (iOS / iPadOS)

Native SwiftUI + `AVFoundation` port of **Direct USB Cam v2.0** that records video **directly** onto an attached **USB-C pendrive / SSD** (via security-scoped folder bookmark + `AVAssetWriter`) or into **Device Storage** (`Files → On My iPhone → DirectUSBCam`).

## Features

- **Direct USB Drive Recording** — Pick any folder on a USB-C pendrive/SSD via `UIDocumentPickerViewController` (security-scoped access persists across launches).
- **Auto-Split (FAT32 Protection)** — `Off (exFAT / APFS)`, `2 GB`, `3.5 GB (FAT32 Safe)`, or `3.9 GB (FAT32 Max)` seamlessly rolls to `_p02.mp4`, `_p03.mp4` before hitting the 4 GB cap.
- **All Camera Lenses** — Discovers Ultra-Wide (`0.5×`), Main Wide (`1×`), Telephoto, Front TrueDepth, **plus external USB-C UVC cameras on iPadOS 17+** (`AVCaptureDevice.DeviceType.external`).
  - *Note:* Apple restricts direct UVC webcam input via `AVCaptureDevice` on **iPhone** (it works natively on **iPadOS 17+**).
- **Pro Mode Controls & Cinema Tools** — Expandable **PRO** bar with:
  - **FOCUS**: `AF-C Auto`, independent **`AF Lock`**, **Manual Focus (`MF`)** slider (`Macro` ↔ `∞`)
  - **EXP**: `AE Auto` (with EV slider), independent **`AE Lock`**, **Manual ISO & Shutter Speed** (`*` marks `180°` rule speed)
  - **WB**: `AWB`, **`AWB Lock`**, Daylight / Cloudy / Tungsten / Fluorescent / Shade presets, **Manual Kelvin (`2000K–9000K`)**
  - **TOOLS**: Live **Luminance Histogram** (sampled from Y-plane), **Horizon Level** indicator (`CMMotionManager`), and `3×3` / `Cross` / `2.39:1 Cinema` guides.
- **Audio Input Routing & Live VU Meter** — Live picker for Built-in, **USB-C Mic/Interface**, **Bluetooth**, and Wired Headset mics (`AVAudioSession.availableInputs`), with real-time VU meter, peak hold, and clip indicator.
- **Video Settings & Clips Browser** — `720p` / `1080p` / `4K`, `24` / `30` / `60` fps, **H.264 / HEVC**, bitrate (`Auto` or `8–80 Mbps`), stabilization, live `MB/s` write speed & `SLOW USB` warning, and built-in `AVKit` playback browser.

## Building Without a Mac (GitHub Actions)

This project uses [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`project.yml`) and ships a ready-to-run workflow at `.github/workflows/build-ios.yml`:

1. Push `direct-usb-cam-ios/` to a GitHub repository.
2. Open the **Actions** tab → run **Build iOS IPA** (runs on `macos-latest`).
3. Download the `DirectUSBCam-iOS-IPA` artifact (`DirectUSBCam-unsigned.ipa`).
4. Install on your iPhone using **AltStore**, **SideStore**, or **Sideloadly** (free Apple ID works, re-signs every 7 days).

## Building on a Mac with Xcode

```bash
brew install xcodegen
xcodegen generate
open DirectUSBCam.xcodeproj
```

Select your Apple ID / Team under **Signing & Capabilities**, connect your iPhone, and press **Run**.
