# Mac App Store submission

Draft for the first English listing. Confirm [name availability](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information/) in App Store Connect and register the proposed bundle ID with the developer team.

## Store listing

| Field | Proposed value | Length |
| --- | --- | --- |
| Name | Audio Mixer: Per-App Volume | 27 of 30 characters |
| Subtitle | Route sound from the menu bar | 29 of 30 characters |
| Promotional text | Turn down your music, keep a call clear, or send one app to your headphones. Control each app from the menu bar. | 112 of 170 characters |
| Keywords | `mute,speakers,headphones,output,input,microphone,levels,devices,control,playback,system,switch` | 12 terms, 94 of 100 bytes |

### Description

Hear every word of a tutorial while your music plays quietly in the background. Audio Mixer gives each app its own volume slider, mute button, and output menu in the Mac menu bar.

- Adjust one app without changing the rest of your mix.
- Send music to speakers and another app to headphones.
- Switch your Mac’s default input and output devices.
- Keep per-app settings between launches or reset the whole mix.
- Open automatically at login if you choose.

Per-app mixing requires System Audio Recording permission. Play audio during setup so Audio Mixer can verify access. Sound is processed on your Mac and never saved. No account or extra audio driver is required.

Requires macOS 15 or later. Device volume and mute controls depend on hardware support. Apps that share an audio helper may appear together.

## App record

| Field | Value |
| --- | --- |
| Platform and category | macOS · Utilities |
| Installed name | Audio Mixer |
| Bundle ID | `com.bchip.AudioMixer` |
| Suggested SKU | `audiomixer-macos` |
| Privacy policy URL | [https://github.com/BChip/AudioMixer_MacOS/blob/main/docs/PRIVACY.md](https://github.com/BChip/AudioMixer_MacOS/blob/main/docs/PRIVACY.md) |
| Proposed support URL | [https://github.com/BChip/AudioMixer_MacOS/blob/main/docs/SUPPORT.md](https://github.com/BChip/AudioMixer_MacOS/blob/main/docs/SUPPORT.md) |
| Mac screenshots | [First](images/mac-01.png) · [Second](images/mac-02.png) · 2560 × 1600 pixels |

**Before using the support URL**, add a monitored public contact method that meets [Apple’s contact requirements](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/) and local law. The current page offers GitHub Issues. Supply private App Review contact details directly in App Store Connect.

## Notes for App Review

No sign-in is required. Audio Mixer runs in the menu bar. Click the three vertical sliders near the clock or reopen the app in Finder to show its panel.

1. Click a device under Output or Input to change the Mac’s default. A highlighted icon marks the current selection in each list.
2. Play a local audio file continuously in another app. Under Apps, choose Enable App Mixing and allow System Audio Recording. If the panel closes, reopen it from the menu bar.
3. Scroll to the app, adjust its slider, mute it, then unmute it. A second playback app can demonstrate independent levels. With a second output connected, choose it beside the app name and switch back to System Output.
4. Open the three-dot menu at the top right beside the Audio Mixer title. Choose Reset Mix and confirm to restore normal playback. The same menu includes Open at Login, Sound Settings, Help, Privacy Policy, the app version, and Quit Audio Mixer.

The sandboxed app uses Core Audio process taps and private aggregate devices for live playback. The audio-input entitlement enables Core Audio input. A brief unmuted check waits for an actual audio signal before the app takes over playback. If the source is silent, start playback and choose Try Again. No screen images or microphone audio are recorded. The Input controls change system device settings.

## Release checklist

- [ ] Register the identifier and confirm the name, SKU, distribution territories, pricing, and rights. Use the version and build from [Info.plist](../Info.plist). Complete age rating, export compliance, and applicable regional declarations.
- [ ] Review the final archive against the [privacy manifest](../Config/PrivacyInfo.xcprivacy). The current build uses local preferences for its own settings, reason `CA92.1`, with no tracking or third-party SDKs. The proposed [App Privacy](https://developer.apple.com/app-store/app-privacy-details/) answer is **Data Not Collected**. Reassess if anything leaves the device.
- [ ] Publish the policy and support pages, verify both links signed out and inside the app, and confirm the [Mac screenshots](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) match the final UI.
- [ ] Run `swift test` and `scripts/release.sh check`. Configure the Apple Developer team and distribution signing in Xcode. Set `TEAM_ID` and run `scripts/release.sh app-store` to export a signed installer locally. Use [Transporter](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) to upload the exported package.
- [ ] Test the signed build through TestFlight on Apple silicon and Intel, including macOS 15 and the current supported release. Check first launch, audio permission approval, refusal and revocation, silent sources, and playback after relaunch.
- [ ] Verify device switching, disconnect and reconnect, microphone isolation, sleep and wake, login items, keyboard navigation, VoiceOver, light and dark appearance, reset, and quit. Confirm the selected App Store build passes validation before submitting it for review.
