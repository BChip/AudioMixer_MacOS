<p align="center">
  <img src="docs/images/icon.png" width="104" height="104" alt="">
</p>
<h1 align="center">Audio Mixer</h1>
<p align="center">
  Control volume, mute, and output for each app from the Mac menu bar.
</p>
<p align="center">
  <a href="https://github.com/BChip/AudioMixer_MacOS/releases">Releases</a> ·
  <a href="#performance">Performance</a> ·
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

The first signed release is in preparation. For now, you can [build from source](#build-from-source). Once available, download the **DMG** from [Releases](https://github.com/BChip/AudioMixer_MacOS/releases), drag **Audio Mixer** to **Applications**, and eject the disk image.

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

## Performance

The [first Audio Mixer build](https://github.com/BChip/AudioMixer_MacOS/commit/7ad96fec7d8f587271b365e006a05685a6bb4d83) occupied **852 KiB** on disk on Apple silicon, including **512 KiB** of resources, mostly the app icon. On an M5 Max running macOS 27.3, the running app used **46.5 MiB** of physical memory about nine minutes after launch. CPU ranged from 0.0% to 1.0% across short samples, with a median of 0.0% during a quiet 12-second interval.

### Earlier Sound Manager comparison

These measurements cover the optimization work before the rename and new icon.

| Metric | Original | Updated |
| --- | ---: | ---: |
| App size | 296 KB | 284 KB |
| RAM after use | 44 MB | 30–31 MB |
| RAM at fresh launch | — | 15 MB |
| Typical background CPU | 0.0–0.1% | 0.0–0.1% |
| Stereo mixing time | 2.41 µs | 0.21 µs |

The earlier size figures use 1,024-byte units. RAM was sampled after about three days for the original and three minutes for the update. CPU was sampled with the panel closed and one app routed. These are observations from different sessions, so the RAM figures don't establish long-term savings.

**Stereo mixing time** measures CPU work on one synthetic 512-frame stereo buffer. It excludes Core Audio, hardware buffering, and device latency. The [current benchmark](scripts/benchmark/main.swift) measured about **0.08 µs** at steady gain on the M5 Max. The original benchmark harness is unavailable, so the results aren't directly comparable. Run `scripts/benchmark.sh` on a Mac to repeat five batches of 300,000 calls and verify the output samples.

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
