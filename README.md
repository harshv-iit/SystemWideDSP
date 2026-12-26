<div align="center">
  <img src="MacOS/docs/assets/app-icon.png" width="112" height="112" alt="SystemWideDSP icon" />
  <h1>SystemWideDSP</h1>
  <p><strong>System-wide audio DSP for macOS and Android — no virtual drivers or root required.</strong></p>
  <p>
    <a href="https://github.com/harshv-iit/SystemWideDSP/releases"><strong>⬇ Download Releases</strong></a> ·
    <a href="MacOS/README.md">macOS Guide</a> ·
    <a href="AndroidOS/README.md">Android Guide</a> ·
    <a href="SECURITY.md">Privacy &amp; Security</a>
  </p>
  <p><strong>macOS 14.4+</strong> · <strong>Android 12+ (API 31)</strong> · <strong>MIT License</strong></p>
</div>

> **100% local processing.** Audio is processed in real time strictly on your device — nothing is ever recorded, stored, or sent over the network. Android does not even request `INTERNET` or `RECORD_AUDIO` permissions. See [SECURITY.md](SECURITY.md) for details.

## Screenshots

<p align="center">
  <img src="MacOS/docs/assets/parametric-eq.png" width="66%" alt="SystemWideDSP for macOS — 32-Band Parametric EQ Studio" />
  &nbsp;&nbsp;
  <img src="AndroidOS/docs/assets/eq-curve.png" width="24%" alt="SystemWideDSP for Android — Interactive EQ Curve" />
</p>
<p align="center">
  <sub><strong>Left:</strong> macOS 64-bit Parametric EQ Studio &nbsp;·&nbsp; <strong>Right:</strong> Android No-Root Companion App</sub>
</p>

## macOS vs. Android at a Glance

| Feature | macOS ([`MacOS/`](MacOS/README.md)) | Android ([`AndroidOS/`](AndroidOS/README.md)) |
| :--- | :--- | :--- |
| **Minimum OS** | macOS 14.4+ (Apple Silicon / Intel) | Android 12+ (`minSdk = 31`, `targetSdk = 37`) |
| **Tech Stack** | Swift 6, SwiftUI, Core Audio | Kotlin, Jetpack Compose |
| **Audio API** | Core Audio Process Tap API | `DynamicsProcessing` API |
| **Driver / Root** | None (no BlackHole / Soundflower / kext) | None (no root required) |
| **Parametric EQ** | 32-band 64-bit RBJ (`Peaking`, `Shelf`, `Pass`) | Up to 32 log-spaced `preEq` bands |
| **M/S Stereo Width** | Side Booster (`0` to `+22 dB`) | Not supported by no-root API |
| **Crossfeed** | BS2B (`Default`, `C. Moy`, `J. Meier`) | Not supported by no-root API |
| **Plate Reverb** | 64-bit True Stereo Dattorro (`0–1` controls + presets) | Not supported by no-root API |
| **Headroom & Limiting** | Auto-Preamp + Static Reduction or Dynamic Limiter (`-0.3 dBFS`, `NaN`/`Inf` fuse) | Auto-Preamp + Preamp Reduction or Dynamic Limiter |
| **AutoEQ & Backup** | AutoEQ `.txt` import/export, JSON backup/restore | AutoEQ `.txt` import/export, JSON backup/restore |
| **Device Profiles** | Per-output memory, preset binding, excluded apps | Per-output binding, session tracking, excluded apps |
| **Quick Access** | Menu bar popover (`LSUIElement`) + Launch at Login | Quick Settings tile |
| **Live Metering** | Peak L/R & Limiter GR (`15 Hz`, Studio-only) | Not exposed by `DynamicsProcessing` |

## Downloads & Getting Started

- **All builds:** [GitHub Releases](https://github.com/harshv-iit/SystemWideDSP/releases)
- **macOS (`v1.0.1`):** Download `SystemDSPMac.dmg` from the [v1.0.1 release](https://github.com/harshv-iit/SystemWideDSP/releases/tag/MacOS-v1.0.1), or open `MacOS/SystemDSPMac.xcodeproj` in Xcode 16+ to build from source. On first launch, approve the **System Audio Capture** prompt so the app can tap local playback. See [`MacOS/README.md`](MacOS/README.md) for the full signal chain, efficiency breakdown, and extra screenshots.
- **Android (`v1.0.1`):** Download `SystemWideDSP.apk` from the [v1.0.1 release](https://github.com/harshv-iit/SystemWideDSP/releases/tag/Android-v1.0.1), or open `AndroidOS/` in Android Studio to build from source. See [`AndroidOS/README.md`](AndroidOS/README.md) for emulator test instructions, unit tests, and known no-root API limits.


## Roadmap

- [x] **macOS** (`MacOS/`) — Driverless Core Audio Process Tap app
- [x] **Android** (`AndroidOS/`) — No-root `DynamicsProcessing` companion app
- [ ] Windows (planned / maybe)
- [ ] Linux (planned / maybe)

## Security & Privacy

See [SECURITY.md](SECURITY.md) for our local-only audio guarantee, exact permission usage on macOS and Android, and how to report vulnerabilities.

## License

Released under the [MIT License](LICENSE).
