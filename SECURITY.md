# Security & Privacy Policy

## Local-Only Audio Guarantee

**SystemWideDSP processes all audio locally on your device in real time.** No audio is ever recorded, written to disk, logged, or transmitted over the network. The apps contain no analytics, crash-reporting SDKs, ads, or telemetry.

## Permissions Explained

### macOS (`MacOS/`)
- **System Audio Capture:** Required by Apple's Core Audio Process Tap API (`CATapDescription` + private aggregate device) solely to intercept your system output and pass it through the local DSP chain in memory. The app excludes its own process from the tap to prevent feedback loops, installs no virtual audio drivers or kernel extensions, and does not save or stream captured audio.

### Android (`AndroidOS/`)
- `MODIFY_AUDIO_SETTINGS`: Applies the local `DynamicsProcessing` EQ and limiting parameters to active audio sessions.
- `FOREGROUND_SERVICE` / `FOREGROUND_SERVICE_MEDIA_PLAYBACK`: Keeps the DSP engine running reliably in the background while media is playing.
- `POST_NOTIFICATIONS`: Shows the required foreground-service notification so you can monitor or control active processing.
- **Not requested:** `INTERNET` and `RECORD_AUDIO` are intentionally omitted from the Android manifest.

## Reporting a Vulnerability

If you discover a security or privacy issue, please report it privately through the **Security → Advisories** tab on the [SystemWideDSP GitHub repository](https://github.com/harshv-iit/SystemWideDSP) rather than opening a public issue.
