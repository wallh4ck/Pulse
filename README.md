<div align="center">
  <img src="https://capsule-render.vercel.app/api?type=soft&color=0:0d1117,100:0a2540&height=230&section=header&text=Pulse&fontSize=86&fontColor=ffffff&animation=fadeIn&fontAlignY=40&desc=SYSTEM%20METRICS%20HUD%20FOR%20ROOTLESS%20iOS&descSize=19&descAlignY=63&descColor=79c0ff" alt="Pulse — System Metrics HUD for rootless iOS" width="100%" />

  <p>
    <strong>Your iPhone's vital signs. One elegant overlay.</strong><br />
    <sub>Minimalist real-time telemetry, hosted directly inside SpringBoard.</sub>
  </p>

  <a href="https://github.com/wallh4ck/Pulse/releases/tag/v1.1.1"><img src="https://img.shields.io/badge/RELEASE-v1.1.1-0d1117?style=for-the-badge&labelColor=161b22&color=0a2540" alt="Version 1.1.1" /></a>
  <img src="https://img.shields.io/badge/PLATFORM-ROOTLESS_iOS-0d1117?style=for-the-badge&logo=apple&logoColor=79c0ff&labelColor=161b22" alt="Rootless iOS" />
  <img src="https://img.shields.io/badge/ARCH-arm64-0d1117?style=for-the-badge&labelColor=161b22&color=0a2540" alt="arm64" />

  <br /><br />

  <a href="sileo://source/https://wallh4ck.github.io/"><strong>Add to Sileo</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/wallh4ck/Pulse/releases/latest"><strong>Download</strong></a>
  &nbsp;·&nbsp;
  <a href="#installation"><strong>Installation</strong></a>
  &nbsp;·&nbsp;
  <a href="#building-from-source"><strong>Build from source</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/wallh4ck/Pulse/issues"><strong>Issues</strong></a>
</div>

<br />

## Meet Pulse

**Pulse** is a lightweight system-metrics HUD for rootless jailbroken iPhones. A high-level transparent window renders above the Home Screen, Lock Screen, Notification Center, apps, and games — while the telemetry engine remains hosted in **SpringBoard**, without injection into every app process.

<div align="center">
  <img src="https://files.catbox.moe/ak94wz.png" alt="Pulse — native settings, Dark Material HUD and CLI Mode" width="100%" />
</div>

<br />

<table>
  <tr>
    <td width="33%">
      <h3>Live</h3>
      <p>Nine real-time metrics with optional 30-second graphs and independent visibility controls.</p>
    </td>
    <td width="33%">
      <h3>Lightweight</h3>
      <p>No live blur, Auto Layout, or <code>drawRect:</code> rendering. Built to stay out of the frame budget.</p>
    </td>
    <td width="33%">
      <h3>Native</h3>
      <p>Control Center toggle, Settings pane, and instant live synchronization without a respring.</p>
    </td>
  </tr>
</table>

## Everything at a glance

| Metric | Source |
| :--- | :--- |
| **FPS** | `CADisplayLink` frame timing |
| **Frametime** | Frame duration in milliseconds |
| **1% Low FPS** | Slowest 1% of a preallocated 1000-frame C ring buffer |
| **0.1% Low FPS** | Slowest 0.1% of a preallocated 1000-frame C ring buffer |
| **CPU** | `host_processor_info` deltas |
| **RAM** | `host_statistics64` memory statistics |
| **Network DL / UL** | `getifaddrs()` deltas for active `en0` / `pdp_ip0` interfaces |
| **Battery** | Cached `UIDevice` battery level |
| **CPU temperature** | `IOHIDEventSystemClient` thermal sensors with thermal-state fallback |

Every metric has an **independent visibility toggle** and a separate **30-second graph toggle**. Disabled metrics do not query their underlying hardware APIs.

## Two modes. Zero clutter.

### Dark Material HUD

A crisp iOS 16-inspired card with fixed monospaced metrics, safe-area-aware positioning, touch pass-through, and GPU-composited `CAShapeLayer` sparklines.

- Seven overlay positions: six presets plus draggable **Custom** coordinates.
- Smooth scaling from **0.3× to 1.5×**.
- Statically cached fonts, colors, and layer attributes.
- No `UIVisualEffectView`, live blur, Auto Layout, or `drawRect:` overhead.

### CLI Mode

A minimal three-line `net_graph`-style readout above the Home Bar — no card, border, or graphs.

```text
FPS:120  FT:8.3 ms  CPU:12%  RAM:64%
1% LOW:110  0.1% LOW:95  BAT:87%  42°C
NET: ↓512 KB/s ↑1.4 MB/s
```

CLI Mode respects every individual metric toggle, omits empty lines, and automatically switches network throughput between KB/s and MB/s.

## Engineered for the hot path

```text
CADisplayLink ──► C ring buffer ──► Serial utility queue ──► Dirty checking ──► UIKit
                     │                      │
                     └─ zero allocation     └─ sensors · formatting · graph paths
```

- **Zero-allocation frame path:** raw C arithmetic and a preallocated lock-free ring buffer.
- **Background work:** sensor polling, low-FPS selection, formatting, and graph paths run on one serial `QOS_CLASS_UTILITY` queue.
- **On-demand queries:** disabled metrics consume no underlying sensor calls.
- **Dirty checking:** unchanged values never trigger redundant UIKit work.
- **GPU-composited graphs:** fixed 30-second circular histories rendered with `CAShapeLayer`.

## Native integration

| Component | Role |
| :--- | :--- |
| **Pulse** | SpringBoard-hosted overlay using iOS 13+ `UIWindowScene` support at `UIWindowLevelStatusBar + 500` |
| **PulseCC** | Native `CCUIToggleModule` for instant enable/disable from Control Center |
| **PulsePrefs** | Grouped Settings pane with immediate preference synchronization |
| **PulseStore** | Rootless/rootful preference loading through CFPreferences, direct plist reads, and atomic writes |

`com.astro.pulse/ReloadPrefs` Darwin notifications keep SpringBoard, Settings, and Control Center in sync. **All settings apply live — no respring required.**

## Installation

### Sileo repository — recommended

1. Open [**Add ASTRO RnD to Sileo**](sileo://source/https://wallh4ck.github.io/) on your jailbroken iPhone.
2. Add the source, open **Pulse** in Sileo, and install the package.

If the direct link does not open Sileo, add the source manually through **Sources → +**:

```text
https://wallh4ck.github.io/
```

The repository includes the latest release package, checksums, native Pulse depiction, screenshots, and release links.

<details>
<summary><strong>Or install the .deb manually</strong></summary>

<br />

Download the latest `com.astro.pulse_1.1.1_iphoneos-arm64.deb` from [**Releases**](https://github.com/wallh4ck/Pulse/releases/latest).

**Sileo / Filza:** transfer the `.deb` to your device, install it, then reload SpringBoard.

**SSH with dpkg:**

```sh
scp com.astro.pulse_1.1.1_iphoneos-arm64.deb mobile@<iphone-ip>:/tmp/
ssh mobile@<iphone-ip>
sudo /var/jb/usr/bin/dpkg -i /tmp/com.astro.pulse_1.1.1_iphoneos-arm64.deb
sudo /var/jb/usr/bin/sbreload
```

</details>

### Make it yours

1. Open **Settings → Pulse** and choose metrics, graphs, mode, position, and scale.
2. Add the **Pulse** toggle in **Settings → Control Center**.
3. Toggle Pulse — the HUD appears immediately.

> **Compatibility:** rootless iOS (`/var/jb`), arm64. Requires a jailbreak environment with MobileSubstrate or ElleKit.

## Building from source

### Requirements

- [Theos](https://theos.dev/) with rootless package support and an iPhoneOS SDK
- LLVM / Clang toolchain for iOS arm64
- `ldid`, GNU Make, and Theos `dm.pl` packaging support

```sh
git clone https://github.com/wallh4ck/Pulse.git
cd Pulse
export THEOS="$HOME/theos"
make clean package FINALPACKAGE=1
```

The release package is written to:

```text
packages/com.astro.pulse_1.1.1_iphoneos-arm64.deb
```

<details>
<summary><strong>Project structure</strong></summary>

<br />

```text
Pulse/
├── Makefile                              # Theos tweak and subprojects
├── control                               # Package metadata
├── Pulse.plist                           # SpringBoard-only substrate filter
├── Tweak.x                               # Window lifecycle and Darwin reloads
├── PulseOverlayWindow.{h,m}              # Selective touch-pass-through UIWindow
├── PulseOverlayViewController.{h,m}      # HUD, CLI, scale, position, and drag
├── PulseMetrics.{h,m}                    # Timing, sensors, formatting, histories
├── PulseSparklineView.{h,m}              # CAShapeLayer sparkline renderer
├── Shared/
│   └── PulseStore.{h,m}                  # Preferences and atomic persistence
├── PulseCC/                              # Control Center module
├── PulsePrefs/                           # Settings preference bundle
└── layout/                               # PreferenceLoader registration
```

</details>

<details>
<summary><strong>Installed paths</strong></summary>

<br />

```text
/var/jb/Library/MobileSubstrate/DynamicLibraries/Pulse.dylib
/var/jb/Library/PreferenceBundles/PulsePrefs.bundle
/var/jb/Library/ControlCenter/Bundles/PulseCC.bundle
/var/jb/Library/PreferenceLoader/Preferences/Pulse.plist
```

</details>

## Built with

<p>
  <img src="https://img.shields.io/badge/Objective--C-438EFF?style=flat-square&logo=apple&logoColor=white" alt="Objective-C" />
  <img src="https://img.shields.io/badge/Logos-8b949e?style=flat-square" alt="Logos" />
  <img src="https://img.shields.io/badge/C-A8B9CC?style=flat-square&logo=c&logoColor=0d1117" alt="C" />
  <img src="https://img.shields.io/badge/UIKit-2396F3?style=flat-square&logo=apple&logoColor=white" alt="UIKit" />
  <img src="https://img.shields.io/badge/QuartzCore-58a6ff?style=flat-square&logo=apple&logoColor=white" alt="QuartzCore" />
  <img src="https://img.shields.io/badge/IOKit-79c0ff?style=flat-square&logo=apple&logoColor=0d1117" alt="IOKit" />
  <img src="https://img.shields.io/badge/Theos-0d1117?style=flat-square&logo=gnubash&logoColor=79c0ff" alt="Theos" />
</p>

Pulse has no third-party runtime dependencies beyond the jailbreak environment.

<br />

<div align="center">
  <p>
    <strong>ASTRO RnD</strong><br />
    <sub>Designed by <a href="https://github.com/wallh4ck">wallh4ck</a> · Feedback & contact: <a href="https://t.me/aimskype">@aimskype</a></sub>
  </p>
  <a href="sileo://source/https://wallh4ck.github.io/"><strong>Add to Sileo</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/wallh4ck/Pulse/releases/latest"><strong>Download Pulse</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/wallh4ck/Pulse/issues/new"><strong>Report an issue</strong></a>
</div>

<img src="https://capsule-render.vercel.app/api?type=soft&color=0:0a2540,100:0d1117&height=80&section=footer" alt="" width="100%" />
