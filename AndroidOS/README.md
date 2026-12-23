# SystemWideDSP for Android (No-Root)

Companion Android app for **SystemWideDSP**, built with **Kotlin + Jetpack Compose** and a **Liquid Glass UI** (`minSdk = 31` / Android 12+).

## Screenshots

<p align="center">
  <img src="docs/assets/eq-curve.png" width="31%" alt="Interactive EQ Curve" />
  &nbsp;&nbsp;
  <img src="docs/assets/headroom-limiting.png" width="31%" alt="Headroom & Limiting" />
  &nbsp;&nbsp;
  <img src="docs/assets/tutorial-overlay.png" width="31%" alt="Interactive Tutorial Overlay" />
</p>

## Highlights

- **No-Root Global EQ Engine (`DynamicsProcessing`)**: Uses Android's official API 31+ `DynamicsProcessing` pipeline with up to 32 log-spaced `preEq` bands, input gain, and selectable **Preamp Reduction** or **Dynamic Limiter** safety modes.
- **Interactive Logarithmic EQ Curve**: Drag nodes directly on the canvas, lock bands, toggle active-only filtering, undo/redo edits, and tap any numeric readout (Hz, dB, Q) for exact keyboard entry.
- **Auto-Preamp & AutoEQ Support**: Computes 64-bit RBJ cookbook biquad magnitude responses to set automatic negative headroom, and imports/exports EqualizerAPO / AutoEQ `.txt` profiles.
- **Per-Device Binding & Session Tracking**: Monitors output route changes (`AudioManager`) and audio effect control session broadcasts, with exact-key → transport fallback → remember-last matching (`DeviceProfileMatcher`) and app exclusion filtering.
- **Quick Settings Tile**: Toggle global bypass directly from Android's Quick Settings shade (`DSPQuickTileService`).
- **Portable JSON Backup**: Pure-Kotlin JSON backup/restore (`PresetJsonStore`) for custom presets, device bindings, and excluded packages.
- **Built-In Emulator Test Lab**: Includes a safe `-18 dBFS` `AudioTrack` sine generator routed through `DynamicsProcessing`, a simulated headphone/DAC switcher, live tracked session readout, and an 8-check self-diagnostics suite.

## Known No-Root Android Limitations

Android's `DynamicsProcessing` API does not expose custom C++ DSP hooks or live L/R peak/limiter gain-reduction metering, so M/S stereo width, BS2B crossfeed, and plate reverb from the macOS build are not included in the no-root Android engine.

## Testing Without a Physical Android 12+ Device

### 1. Fast JVM Unit Tests (~2–3 s)
Open the project in Android Studio, pick **`DSPUnitTests`** in the Run configuration dropdown, and click **▶ Run**. Currently covers **10 unit tests** across biquad math, Auto-Preamp, shelf filters, AutoEQ parsing, JSON round-tripping, session registry filtering, and device profile matching.

### 2. Compose Previews (No Emulator Needed)
Open `app/src/main/java/com/harshviit/systemwidedsp/ui/previews/DSPPreviews.kt` and switch to **Split** or **Design** view to inspect the Liquid Glass EQ curve and walkthrough overlays immediately.

### 3. Lightweight Emulator Setup (8 GB RAM Mac)
- **Device:** Small Phone (`720 × 1280`, `320 dpi`)
- **System Image:** API 35, `arm64-v8a`
- **CPU / RAM:** 3 cores, `2048 MB` RAM, Hardware graphics
- **Storage:** ≥ `6144 MB` (API 35 Google Play requirement)

## Project Layout

```text
app/src/main/java/com/harshviit/systemwidedsp/
├── audio/      DynamicsProcessingEngine, TestTonePlayer, DiagnosticsRunner, SessionManager
├── dsp/        DSPModels, BiquadMath, AutoEQParser
├── service/    DSPQuickTileService
├── storage/    PresetJsonStore, DeviceProfileMatcher
└── ui/         SystemWideDSPApp, components/ (EQCurveCanvas, TutorialOverlay),
                theme/ (GlassTheme), previews/ (DSPPreviews)
```
