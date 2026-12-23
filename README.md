<div align="center">
  <img src="docs/assets/app-icon.png" width="128" height="128" alt="SystemWideDSP icon" />
  <h1>SystemWideDSP</h1>
  <p><strong>Driverless system-wide audio DSP for macOS.</strong><br/>
  32-band 64-bit parametric EQ, M/S stereo width, BS2B headphone crossfeed, 64-bit Dattorro plate reverb, and auto-preamp limiting — built natively in Swift 6 &amp; SwiftUI using Apple's Core Audio Process Tap API.</p>
  <p><strong>macOS 14.4+</strong> · <strong>Swift 6</strong> · <strong>64-bit Double DSP</strong> · <strong>MIT License</strong></p>
</div>

> **No virtual audio drivers or kernel extensions required.** Every effect is optional, toggleable, and processed locally in real time — no audio is ever recorded or leaves your Mac.

---

## Signal Chain

```text
Input → Preamp → 32-Band Minimum-Phase PEQ (64-bit) → M/S Side Booster (0…+22 dB)
      → BS2B Headphone Crossfeed → True Stereo 64-Bit Dattorro Plate Reverb
      → Limiter / Safety Ceiling (-0.3 dBFS) → Output
```

All internal DSP runs in **64-bit `Double` precision** with smooth parameter ramping so slider drags, filter toggles, and preset switches never click or zipper.

---

## Screenshots

### Parametric EQ Studio
Interactive 32-band curve with band lock, Undo/Redo, AutoEQ `.txt` import/export, live peak/GR meters, and combined Auto-Preamp headroom control.

![Parametric EQ Studio](docs/assets/parametric-eq.png)

### Spatial & Reverb
Optional M/S Side Booster, BS2B headphone crossfeed (`Default`, `C. Moy`, `J. Meier`), and normalized `0–1` 64-bit Dattorro plate reverb with built-in and custom presets.

![Spatial & Reverb](docs/assets/spatial-reverb.png)

### Presets, Excluded Apps & Per-Device Memory
Automatic per-output memory, preset binding on connect, JSON backup/restore, per-app bypass exclusions, and Launch at Login.

![Presets & Devices](docs/assets/presets-devices.png)

### Interactive First-Run Tutorial & Menu Bar Popover
A built-in spotlight walkthrough introduces every control on first launch (replayable from **Presets & Devices**), while the menu bar popover handles quick switching without opening Studio.

<p align="center">
  <img src="docs/assets/tutorial-overlay.png" width="58%" alt="Interactive Tutorial Overlay" />
  &nbsp;&nbsp;
  <img src="docs/assets/menubar-popover.png" width="32%" alt="Menu Bar Popover" />
</p>

---

## Everything It Does

### Audio Processing
- **Driverless System Capture (`ProcessTapEngine.swift`):** Uses macOS 14.4+'s native Core Audio Process Tap API (`CATapDescription` + private aggregate device) — no BlackHole, Soundflower, or kexts. Automatically excludes itself to avoid feedback loops.
- **32-Band Parametric EQ (`ParametricEQKernel.swift`):** 64-bit Direct Form II Transposed RBJ cookbook biquads (`Peaking`, `Low Shelf`, `High Shelf`, `Low Pass`, `High Pass`). Frequency clamped safely to `20 Hz … 0.45 × sampleRate`, `Q` from `0.1` to `12.0`, gain `±24 dB`. Includes band lock, active-only filter view, Undo/Redo (`⌘Z` / `⇧⌘Z`), and **AutoEQ `.txt`** import/export.
- **M/S Side Booster (`StereoWidthDSPKernel.swift`):** Boosts the Mid/Side **Side** channel from `0` to `+22 dB` relative to Mid with a `~25 ms` exponential ramp for smooth stereo widening.
- **BS2B Headphone Crossfeed (`CrossfeedKernel.swift`):** Bauer Stereophonic-to-Binaural style single-pole crossfeed (`300–1200 Hz` cutoff, `1–15 dB` feed level) with `Default`, `C. Moy`, and `J. Meier` presets to reduce listener fatigue on hard-panned IEM/headphone mixes.
- **64-Bit Dattorro Plate Reverb (`PlateReverbKernel.swift`):** True stereo plate reverb with smoothed delay lengths and normalized `0–1` controls (`Damp`, `Filter`, `Fade`, `Pre-Delay`, `Pre-Delay Mix`, `Size`, `Mix`). Ships with built-in presets (`Subtle Room`, `Wide Plate`, `Warm Hall`, `Lush Cathedral`) plus custom saved presets.
- **Auto-Preamp & Dual Limiting Modes (`LimiterKernel.swift`):** Automatically calculates negative preamp headroom across *both* PEQ boosts and M/S Side Boost. Choose between:
  - **Preamp Reduction (Transparent):** Static headroom + hard safety ceiling (`-0.3 dBFS`), zero pumping.
  - **Dynamic Limiter:** Stereo-linked peak envelope follower (`~0.8 ms` attack, `~90 ms` release) with soft-ratio compression toward the ceiling.
  - Both modes include a `NaN`/`Inf` safety fuse to protect speakers and IEMs.

### Workflow & Usability
- **Right-Click Numeric Entry:** Right-click any numeric label (`Hz`, `dB`, `Q`, or `0–1`) for an exact keyboard-entry popup.
- **Per-Device Memory & Preset Binding:** Automatically remembers your last PEQ, Side Boost, and Reverb state per output device UID, or bind a specific preset to apply whenever that device connects.
- **Excluded Apps:** Bypass processing for selected running apps (e.g., FaceTime, Zoom, DAWs).
- **Backup & Restore:** Export or import all saved presets (full, PEQ, reverb), device profiles, and excluded apps as a single JSON file.
- **Launch at Login & Interactive Tutorial:** Starts quietly in the menu bar (`LSUIElement`) with a replayable 6-step Liquid Glass coach-mark walkthrough.
- **Sleep/Wake & Device Hot-Swap Recovery:** Tears down cleanly on system sleep, rebuilds after a `0.25 s` settle delay on wake, and debounces output device switches (`0.15 s`).

---

## Efficiency & Low Compute Load

SystemWideDSP is engineered to stay invisible on fanless Apple Silicon Macs:

1. **Zero-Allocation, Lock-Free Real-Time Audio Thread**
   All scratch buffers, `UnsafeMutablePointer` biquad coefficient/state arrays, and reverb delay lines are pre-allocated on `controlQueue` *before* `AudioDeviceStart`. The Core Audio IOProc performs **no heap allocations, no locks, no Objective-C calls, no ARC traffic, no logging, and no trig functions**.
2. **Precomputed Coefficients Off the Audio Thread**
   When you drag an EQ slider, RBJ `sin`/`cos`/`pow` math runs on the control/UI side. The audio thread checks a lock-free version counter (`bridge.readIfChanged`) and only copies precomputed biquad coefficients when something actually changed.
3. **SIMD Auto-Sleep Silence Gate**
   Each incoming buffer is checked with Accelerate's **`vDSP_maxmgv`** SIMD peak scan. After **~2.5 s** of continuous silence (`≤ -100 dBFS`), all filter/reverb states reset, meters zero out, and the DSP chain sleeps—returning immediately on silent buffers and waking instantaneously on the first non-silent sample with zero clicks or dropped audio.
4. **Per-Stage Fast Bypasses & Settled Loops**
   - **Preamp:** Skips per-sample multiplication when settled at unity (`1.0`).
   - **Parametric EQ:** Completely skips inactive bands (`!curr.active && !target.active`). Active bands run a smoothing ramp (`~6 ms`) only while parameters move, then drop into a tight constant-coefficient loop.
   - **M/S Side Booster / Crossfeed / Plate Reverb:** Each kernel returns immediately when disabled or faded below threshold (`1e-5` to `1e-6`).
5. **Zero-Trig Reverb LFO & Bitmask Ring Buffers**
   The plate reverb modulates its tank all-passes using a **quadrature rotation oscillator** (two multiplies and two adds per sample instead of `sin`/`cos`, renormalized every `4096` samples) and wraps power-of-two delay lines with **bitwise `& mask`** instead of modulo (`%`).
6. **Denormal Protection**
   Filter and reverb feedback tails below `1e-20`–`1e-24` are flushed to `0.0`, preventing costly CPU denormal stalls during quiet decays.
7. **Memory Release on Bypass**
   Toggling Bypass Processing stops the aggregate device and calls `releaseBuffers()`, freeing DSP scratch arrays and plate reverb delay lines to shrink idle RAM.
8. **Smart Drift Compensation**
   Queries `kAudioDevicePropertyTransportType` and turns **Drift Compensation Off** on built-in outputs that already share the hardware clock, avoiding unnecessary resampling overhead.
9. **Zero Background UI Metering**
   Peak L/R and Limiter GR meters poll the lock-free `MeterBridge` at `15 Hz` **only while the DSP Studio window is open** (`onAppear` / `onDisappear`). Closing Studio drops UI polling overhead to zero.

---

## Requirements

- **macOS 14.4** or later (Core Audio Process Tap API)
- **Xcode 16+** to build from source

---

## Build & Run

1. Open `SystemDSPMac.xcodeproj` in Xcode.
2. Select the **SystemDSPMac** scheme and press **⌘R**.
3. On first launch, allow the **System Audio Capture** permission prompt so SystemDSP can tap local output audio.
4. Click the slider icon in your menu bar to toggle **Bypass Processing**, switch presets, or open **DSP Studio…**.

---

## Architecture

```text
SystemDSPMac/
├── App/           # MenuBarExtra entry point & AppState coordination
├── CoreAudio/     # ProcessTapEngine, BufferAdapter, DeviceMonitor, TCCProbe
├── DSP/           # DSPChain, PEQ, M/S Width, BS2B Crossfeed, Plate Reverb, Limiter, AutoEQParser
├── Storage/       # PresetStore (JSON backup/restore), DeviceProfileMatcher
└── UI/            # DSPStudioView, EQEditorView, SpatialReverbView, MenuBarPopoverView, EditableNumericValue
Tests/             # Unit tests for DSP kernels & parsing
```

---

## Roadmap

The repository name is intentionally OS-agnostic so future ports can live alongside the macOS app.

- [x] macOS (`SystemDSPMac/`) — Driverless Core Audio Process Tap app
- [ ] Windows (planned / maybe)
- [ ] Linux (planned / maybe)

---

## License

Released under the [MIT License](LICENSE).
