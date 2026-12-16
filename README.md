# Pulse

**Pulse** is a glassmorphism system-metrics HUD for rootless jailbroken iPhones. It draws a floating, translucent overlay above apps, displays eight live system metrics with 30-second sparklines, and can be toggled instantly from Control Center or configured from its dedicated Preferences pane.

- **Bundle ID:** `com.astro.pulse`
- **Publisher:** ASTRO RnD
- **Version:** 1.0.0 (`v1.0`)
- **Platform:** iOS rootless (`/var/jb`), tested on iPhone X (A11) running iOS 16.7.16 with Palera1n rootless

## Features

### Glassmorphism HUD

- Floating `UIWindow` overlay with `UIVisualEffectView` / `UIBlurEffect`, translucent tint, thin translucent border, rounded corners, and monospaced digits.
- Dark, Light, and Auto appearance modes.
- Safe-area-aware layout for notched iPhones.
- Touch passthrough outside the panel; only the panel area accepts touches.
- Six placement presets plus a **Custom** mode with X/Y sliders and finger dragging.
- Panel scale adjustable from **0.5× to 1.2×**.

### Eight live metrics with 30s sparklines

Each metric has an independent **Show** toggle and a separate **30s graph** toggle. All rows share one aligned grid: `Title: Value` on the left and a sparkline column on the right.

| Metric | Source |
| --- | --- |
| **FPS** | `CADisplayLink` |
| **CPU Temp** | IOKit / HID temperature sensors reported in °C |
| **RAM** | System memory usage % |
| **CPU** | `host_processor_info` deltas |
| **Frame Time** | Frame duration in milliseconds |
| **FPS 1% Low** | 30-second frame-time history percentile |
| **FPS 0.1% Low** | 30-second frame-time history percentile |
| **Battery** | `UIDevice` battery level with IOKit power-source fallback |

Sparklines cover a rolling 30-second window. Rows without a graph keep the same text column alignment, and the label column automatically fits the longest visible metric.

### Control Center module

- Native **Pulse** `CCUIToggleModule` toggle.
- Enables and disables the overlay instantly, without a respring.
- State stays in sync between Control Center, the overlay, and Preferences via a shared preferences plist and Darwin notification.
- Uses the system **speedometer** SF Symbol; no raster/PNG icons.
- No user-visible notifications are posted when toggling.

### Preferences

A dedicated **Pulse** pane is installed into the system Settings app (`PSListController`).

- Show overlay switch.
- **Reset position** and **Reset all settings** buttons.
- Color scheme selector: Dark / Light / Auto.
- Position selector: Top Left, Top Mid, Top Right, Down Left, Down Mid, Down Right, Custom.
- Custom X/Y sliders and panel scale slider.
- Per-metric Show toggles and separate 30s graph toggles for all eight metrics.
- All changes apply immediately without restarting apps.

## Project structure

```text
Pulse/
├── Makefile                              # Theos tweak + bundle targets (rootless)
├── Pulse.plist                           # MobileSubstrate filter
├── Tweak.x                               # Host injection, window lifecycle, notifications
├── PulseOverlayWindow.{h,m}              # Touch-pass-through overlay UIWindow
├── PulseOverlayViewController.{h,m}      # Glass panel, rows, positioning, theme, scale, drag
├── PulseMetrics.{h,m}                    # FPS, temperature, RAM, CPU, frame time, battery
├── PulseSparklineView.{h,m}              # CoreGraphics 30s sparkline view
├── Shared/
│   └── PulseStore.{h,m}                  # Shared preferences store + Darwin notifications
├── PulseCC/
│   ├── PulseCCModule.m                   # Control Center toggle module
│   └── Resources/Info.plist
├── PulsePrefs/
│   ├── PulseSettingsController.{h,m}     # LitePreferences pane controller
│   └── Resources/
│       ├── Info.plist
│       └── Root.plist                    # English settings specifiers
└── layout/
    ├── DEBIAN/control                    # Package metadata
    └── Library/PreferenceLoader/Preferences/Pulse.plist
```

The project uses Objective-C/Logos, UIKit, QuartzCore, and IOKit. There are no third-party runtime dependencies beyond the jailbreak environment (MobileSubstrate/ElleKit).

## Building

### Requirements

- [Theos](https://theos.dev/) with rootless package support (current `master`) and an iPhoneOS SDK
- LLVM / Clang toolchain for iOS arm64
- `ldid` for arm64 code signing
- GNU Make
- `dpkg-deb`/`dm.pl` packaging support from Theos

The Makefile already declares rootless packaging:

```make
THEOS_PACKAGE_SCHEME = rootless
```

### Build the package

```sh
export THEOS="$HOME/theos"
cd Pulse
make clean package FINALPACKAGE=1
```

The package is written to:

```text
packages/com.astro.pulse_1.0.0_iphoneos-arm64.deb
```

Build output directories (`.theos/`, `obj/`, `packages/`) and `.deb` files are ignored by Git. The built `.deb` is kept locally as the GitHub Release asset.

## Installation

Pulse installs into the rootless prefix (`/var/jb`).

### Via `dpkg` over SSH

```sh
scp packages/com.astro.pulse_1.0.0_iphoneos-arm64.deb mobile@<iphone-ip>:/tmp/
ssh mobile@<iphone-ip>
sudo /var/jb/usr/bin/dpkg -i /tmp/com.astro.pulse_1.0.0_iphoneos-arm64.deb
/var/jb/usr/bin/sbreload
```

### Via Sileo / Filza

Transfer the `.deb` to the device and open/install it with Sileo or Filza, then reload SpringBoard.

After installation:

1. Open **Settings → Pulse** to choose appearance, position, scale, and visible metrics.
2. Add the **Pulse** toggle in **Settings → Control Center**.
3. Toggle Pulse on from Control Center; the HUD appears above apps immediately.

Installed paths under rootless `/var/jb`:

- `/var/jb/Library/MobileSubstrate/DynamicLibraries/Pulse.dylib`
- `/var/jb/Library/PreferenceBundles/PulsePrefs.bundle`
- `/var/jb/Library/ControlCenter/Bundles/PulseCC.bundle`
- `/var/jb/Library/PreferenceLoader/Preferences/Pulse.plist`

Preferences are stored in `/var/jb/var/mobile/Library/Preferences/com.astro.pulse.plist`.

## Release

- Version: **1.0.0**
- Git tag: **`v1.0`**
- Release title: **Pulse 1.0**
- Release asset: `com.astro.pulse_1.0.0_iphoneos-arm64.deb`
- Repository: `https://github.com/wallh4ck/Pulse`
