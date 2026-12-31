# Audio Mixer support

Audio Mixer runs in the menu bar on macOS 15 or later. Click the **three vertical sliders** near the clock to open it. If the icon is hard to find, open Audio Mixer again from Applications to bring up the panel.

## Make your first mix

1. Play something audible in another app. Keep it playing during setup.
2. Under **Apps**, choose **Enable App Mixing…** and allow **System Audio Recording** when macOS asks. Audio Mixer checks for a sound signal before changing playback.
3. Scroll through **Apps**, then drag an app’s slider or click its speaker to mute it. Use the menu beside the app name to pick an output. Choose **System Output** to follow your Mac’s default.

Click a device under **Output** or **Input** to make it your Mac’s default. A circle in your Mac’s accent color, blue by default, marks the selected device in each list. You can switch devices without enabling app mixing.

Open **•••** at the top right beside the **Audio Mixer** title to find **Open at Login**, **Sound Settings…**, **Reset Mix…**, **Help**, **Privacy Policy**, the app version, and **Quit Audio Mixer**.

## Troubleshooting

**Upgrading from a local build**

Quit the local copy and replace it in Applications. When switching from a locally compiled build to the signed release, macOS may ask whether Audio Mixer can access the existing app data. Check that you launched the official download before allowing access to your saved mix. Review **Open at Login** in the **•••** menu after the upgrade.

**No audio detected**

Start a local audio or video file, then click **Try Again**. Silence can look like missing permission. If the message returns, choose **Privacy Settings…** and check Audio Mixer under **Privacy & Security → Screen & System Audio Recording**. System audio access is sufficient. Quit and reopen Audio Mixer if macOS requests it.

**An app is missing or has an unfamiliar name**

Start playback and reopen the panel. Some browsers and other apps share an audio helper. Their sound may appear together under the helper’s name. There are no separate controls for individual browser tabs.

**Several games use the same Godot control**

Projects running through the same Godot editor share its audio identity. Adjust the Godot row once for those sessions. Exported games with separate bundle identifiers keep independent settings.

**Sound moved to a different device**

If a saved output disconnects, playback follows the system output until the saved device returns. Look for the warning triangle beside the app’s output. Choose **System Output** to forget the saved device for that app.

**A device slider or mute button is unavailable**

Some displays, audio interfaces, and other devices handle volume or mute in hardware. Use their own controls.

**A saved mix hasn’t taken effect**

After relaunch, Audio Mixer waits for a sound signal before restoring a saved mix. Playback can briefly start at its original level. Check the panel while sound is playing and follow any setup prompt.

**Restore normal playback**

Lower the system volume first if needed. Choose **••• → Reset Mix…** and confirm to unmute all apps, restore their normal levels, and remove saved routes, including those for closed apps. To stop mixing while keeping your settings, choose **••• → Quit Audio Mixer**.

## Contact support

[Open an issue with BChip](https://github.com/BChip/AudioMixer_MacOS/issues/new) or [browse existing reports](https://github.com/BChip/AudioMixer_MacOS/issues). Include the version shown in the **•••** menu, your macOS version, the kind of device you used, and the steps that caused the issue. Reports are public. Omit personal information and recordings, and redact any screenshots.

[Privacy policy](PRIVACY.md) · [Project home](https://github.com/BChip/AudioMixer_MacOS)
