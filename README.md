<p align="center">
  <img src="docs/images/icon.png" width="104" height="104" alt="">
</p>
<h1 align="center">Audio Mixer</h1>
<p align="center">
  Control volume, mute, and output for each app from the Mac menu bar.
</p>
<p align="center">
  <strong><a href="https://github.com/BChip/AudioMixer_MacOS/releases/download/v1.0.0/AudioMixer-1.0.0-macOS.zip">Download for Mac</a></strong> ·
  <a href="https://github.com/BChip/AudioMixer_MacOS/releases">Releases</a> ·
  <a href="#footprint">Footprint</a> ·
  <a href="docs/SUPPORT.md">Help</a> ·
  <a href="docs/PRIVACY.md">Privacy</a> ·
  <a href="https://buymeacoffee.com/bchip">Buy Me a Coffee</a>
</p>

<p align="center">
  <img src="docs/images/mix.gif" alt="Raising Music to 80%, muting Safari, and routing Music to USB headphones" width="320">
</p>

Turn down a playlist while you watch a tutorial. Send a call to headphones while music stays on the speakers. Audio Mixer remembers your choices, including the output you want when a device reconnects.

**macOS 15 or later** · Apple silicon and Intel · SwiftUI and Core Audio · No extra audio driver

## Get started

[Download Audio Mixer 1.0.0](https://github.com/BChip/AudioMixer_MacOS/releases/download/v1.0.0/AudioMixer-1.0.0-macOS.zip), unzip it, and drag **Audio Mixer** to **Applications**. The app is signed with Developer ID and notarized by Apple.

1. Open **Audio Mixer** in Applications. Click the three vertical sliders near the clock to reopen the panel.
2. Play something in another app. Under **Apps**, choose **Enable App Mixing…** and allow **System Audio Recording** when macOS asks. Keep the audio playing until the app sliders become active.
3. Scroll through **Apps** to find the sound you want to adjust. Drag a slider, click its speaker to mute, or choose a device beside the app name. **System Output** follows your Mac’s current output.

Click a device under **Output** or **Input** to make it your Mac’s default. The active device has a highlighted icon, blue by default. These controls work without recording permission. Output, Input, and Apps scroll independently when their lists get long.

Click **•••** beside the **Audio Mixer** title at the top right to change **Open at Login**, open **Sound Settings…**, or choose **Quit Audio Mixer**. The same menu includes **Reset Mix…**, **Help**, **Privacy Policy**, and the app version.

## Light and dark mode

<p align="center">
  <a href="docs/images/mac-01.png"><img src="docs/images/mac-01.png" width="49%" alt="Light mode with separate app levels"></a>
  <a href="docs/images/mac-02.png"><img src="docs/images/mac-02.png" width="49%" alt="Dark mode with Music and FaceTime routed to headphones"></a>
</p>

The screenshots and animation use the app’s SwiftUI panel with sample devices and playback activity.

## Footprint

| Metric | Audio Mixer |
| --- | ---: |
| Download | 668 KiB |
| App size on disk | 1.14 MiB |
| Idle memory | 37.5 MiB |
| Average idle CPU | <0.1% |
| [Stereo mixing time](scripts/benchmark.sh) (offline, 512 frames) | 0.07 µs |

Idle memory and CPU are 12-second averages for the notarized universal build on an Apple M5 Max running macOS 27.3.

## What happens to my audio?

Audio Mixer uses Core Audio process taps to change playback in memory. It never saves a recording or sends audio off your Mac. The app has no accounts, analytics, or network client. [Read the privacy policy](docs/PRIVACY.md).

After a relaunch, saved adjustments resume when the mixer detects sound. You may briefly hear the original level. If a device disconnects, playback follows the system output until that device returns. Some apps share an audio process and may appear together.

Choose **Reset Mix…** to forget saved app settings, including those for closed apps. For setup issues, see [troubleshooting](docs/SUPPORT.md#troubleshooting).

## Build from source

Install Xcode with a macOS 15 or newer SDK and Swift 6. In Terminal, run

```sh
git clone https://github.com/BChip/AudioMixer_MacOS.git
cd AudioMixer_MacOS
swift test
./build.sh --install
```

This installs a local development build in Applications and launches it. If you previously installed this project as **Sound Manager**, the installer backs up the matching bundles, imports the saved mix on first launch, and removes the old copies. Approve audio access for the new app and check **Open at Login**. Running `./build.sh` alone produces a local ZIP in `build/`.

For signed packages, see [Releasing Audio Mixer](docs/RELEASING.md) and the [Mac App Store checklist](docs/APP_STORE.md). The [changelog](CHANGELOG.md) covers the first release.

## Support

[Report a problem](https://github.com/BChip/AudioMixer_MacOS/issues/new) or [buy me a coffee](https://buymeacoffee.com/bchip). Direct builds also include **View on GitHub** and **Buy Me a Coffee** in the **•••** menu. Contributions are optional and unlock no features.
