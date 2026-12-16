# Pulse

**Pulse** is a minimalist system-metrics HUD for rootless jailbroken iPhones. Hosted entirely inside SpringBoard, its high-level transparent window renders over the Home Screen, Lock Screen, Notification Center, apps, and games without injecting the telemetry engine into every app process.

- **Bundle ID:** `com.astro.pulse`
- **Publisher:** ASTRO RnD
- **Version:** 1.1.0 (`v1.1.0`)
- **Platform:** iOS rootless (`/var/jb`), arm64

## Features

### Minimalist iOS 16 Dark Material HUD

- Full architectural recode from glassmorphism to a lightweight iOS 16 Dark Material card.
- No `UIVisualEffectView`, live blur, Auto Layout, or `drawRect:` rendering overhead.
- Fixed monospaced metrics, safe-area-aware positioning, crisp scaled text, and touch pass-through.
- SpringBoard-hosted `UIWindow` at `UIWindowLevelStatusBar + 500` with iOS 13+ `UIWindowScene` support.
- Seven overlay positions: draggable **Custom** with persistent coordinates plus six screen presets.
- GPU-composited scaling from **0.3× to 1.5×**.

### Nine live metrics with optional 30s graphs

Every metric has an independent visibility toggle and a separate 30-second graph toggle.

| Metric | Source |
| --- | --- |
| **FPS** | `CADisplayLink` frame timing |
| **Frametime** | Frame duration in milliseconds |
| **1% Low FPS** | Slowest 1% of a 1000-frame C ring buffer |
| **0.1% Low FPS** | Slowest 0.1% of a 1000-frame C ring buffer |
| **CPU** | `host_processor_info` deltas |
| **RAM** | `host_statistics64` memory statistics |
| **Network DL/UL** | `getifaddrs()` deltas for active `en0` / `pdp_ip0` interfaces |
| **Battery** | Cached `UIDevice` battery level |
| **CPU Temp** | `IOHIDEventSystemClient` thermal sensors with thermal-state fallback |

Graphs use fixed 30-second circular histories and GPU-composited `CAShapeLayer` sparklines. Paths are built on the background metrics queue, never in `drawRect:`.

### Performance architecture

- Zero-allocation `CADisplayLink` hot path: raw C arithmetic and a preallocated lock-free C ring buffer.
- One serial `QOS_CLASS_UTILITY` queue for sensor polling, fast low-FPS selection, formatting, and graph paths.
- On-demand hardware queries: disabled metrics do not call their underlying APIs.
- Dirty-checking prevents unchanged values from triggering UIKit work.
- Statically cached fonts, colors, and layer attributes.

### Three-line CLI Mode

A UI-less `net_graph`-style mode anchored at bottom-mid above the Home Bar:

```text
FPS:120  FT:8.3 ms  CPU:12%  RAM:64%
1% LOW:110  0.1% LOW:95  BAT:87%  42°C
NET: ↓512 KB/s ↑1.4 MB/s
```

CLI Mode uses centered Menlo text with a dark shadow, transparent background, no border, and no graphs. Every individual metric toggle is respected; empty lines are omitted. Network throughput switches automatically from KB/s to MB/s.

### Control Center and Settings live sync

- Native **PulseCC** `CCUIToggleModule` for instant enable/disable.
- Grouped **PulsePrefs** pane in the system Settings app.
- Immediate synchronization between SpringBoard, Settings, and Control Center through `com.astro.pulse/ReloadPrefs` Darwin notifications.
- Bulletproof rootless/rootful preference loading through CFPreferences plus direct plist reads and atomic writes.
- All settings apply live without a respring.

## Project structure

```text
Pulse/
├── Makefile                              # Theos tweak and subprojects (rootless)
├── control                               # Package metadata
├── Pulse.plist                           # SpringBoard-only MobileSubstrate filter
├── Tweak.x                               # Global window lifecycle and Darwin reloads
├── PulseOverlayWindow.{h,m}              # Selective touch-pass-through UIWindow
├── PulseOverlayViewController.{h,m}      # Dark Material UI, CLI, scale, position, drag
├── PulseMetrics.{h,m}                    # Frame timing, sensors, formatting, graph histories
├── PulseSparklineView.{h,m}              # CAShapeLayer sparkline renderer
├── Shared/
│   └── PulseStore.{h,m}                  # Shared preferences and atomic persistence
├── PulseCC/
│   ├── Makefile
│   ├── PulseCCModule.m
│   └── Resources/Info.plist
├── PulsePrefs/
│   ├── Makefile
│   ├── PulseSettingsController.{h,m}
│   ├── PulseThemeController.{h,m}
│   └── Resources/
│       ├── Info.plist
│       └── Root.plist
└── layout/
    └── Library/PreferenceLoader/Preferences/Pulse.plist
```

The project uses Objective-C/Logos, UIKit, QuartzCore, and IOKit. There are no third-party runtime dependencies beyond the jailbreak environment (MobileSubstrate/ElleKit).

## Building

### Requirements

- [Theos](https://theos.dev/) with rootless package support and an iPhoneOS SDK
- LLVM / Clang toolchain for iOS arm64
- `ldid` for arm64 code signing
- GNU Make and Theos `dm.pl` packaging support

### Release build

```sh
export THEOS="$HOME/theos"
cd Pulse
make clean package FINALPACKAGE=1
```

The release package is written to:

```text
packages/com.astro.pulse_1.1.0_iphoneos-arm64.deb
```

Build directories (`.theos/`, `obj/`, `packages/`), `.deb` files, and `.DS_Store` are ignored by Git.

## Installation

### Via `dpkg` over SSH

```sh
scp packages/com.astro.pulse_1.1.0_iphoneos-arm64.deb mobile@<iphone-ip>:/tmp/
ssh mobile@<iphone-ip>
echo reset | sudo -S /var/jb/usr/bin/dpkg -i /tmp/com.astro.pulse_1.1.0_iphoneos-arm64.deb
echo reset | sudo -S /var/jb/usr/bin/sbreload
```

### Via Sileo / Filza

Transfer the `.deb` to the device and install it with Sileo or Filza, then reload SpringBoard.

After installation:

1. Open **Settings → Pulse** to configure metrics, graphs, mode, position, and scale.
2. Add the **Pulse** toggle in **Settings → Control Center**.
3. Toggle Pulse from Control Center; the global HUD appears immediately.

Installed rootless paths:

- `/var/jb/Library/MobileSubstrate/DynamicLibraries/Pulse.dylib`
- `/var/jb/Library/PreferenceBundles/PulsePrefs.bundle`
- `/var/jb/Library/ControlCenter/Bundles/PulseCC.bundle`
- `/var/jb/Library/PreferenceLoader/Preferences/Pulse.plist`

## Release

- Version: **1.1.0**
- Git tag: **`v1.1.0`**
- Release title: **Pulse 1.1.0 — Full Recode**
- Release asset: `com.astro.pulse_1.1.0_iphoneos-arm64.deb`
- Repository: `https://github.com/wallh4ck/Pulse`
