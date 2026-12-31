# Audio Mixer releases

## 1.0.1 · Build 2

- Mute directly from 100% on the default output. Unmuting restores the previous level.
- Open the panel faster by keeping its layout ready and scanning devices and apps in the background.
- Keep the saved volume, mute state, and output across game relaunches when macOS reuses an audio process ID.
- Keep simultaneous Godot sessions together and restore settings saved under the older Godot name.
- Scroll long input and output lists without building every row at once.

## [1.0.0](https://github.com/BChip/AudioMixer_MacOS/releases/tag/v1.0.0) · December 29, 2026

The first public version of Audio Mixer, previously developed as Sound Manager.

- Change each app’s volume, mute it, or route it to another output.
- Switch the default microphone and speakers from one menu bar panel.
- Keep app settings across launches and reconnect saved devices automatically.
- Restore all apps to normal playback with Reset Mix.
- Use the three-slider menu bar icon to find the mixer regardless of which device is playing.
- Scroll long device and app lists independently while keeping both device volume controls in view.
- Unzip the signed, notarized GitHub download and drag Audio Mixer to Applications.
- Choose whether to open at login.

Requires macOS 15 or later. Per-app controls need System Audio Recording permission. Play some audio during setup so Audio Mixer can check access. See the [setup guide](docs/SUPPORT.md) for details.
