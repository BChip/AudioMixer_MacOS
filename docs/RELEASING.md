# Releasing Audio Mixer

Use a Mac with full Xcode selected, Swift 6, and a macOS 15 or newer SDK. Both distribution builds target macOS 15 and include Apple silicon and Intel. The [shared Xcode project](../AudioMixer.xcodeproj) compiles the same Swift sources as the package. SwiftPM runs the tests. Use Xcode or the release script to create archives.

## Before signing

1. Update `CFBundleShortVersionString` (for example, `1.0.0`) and increment `CFBundleVersion` in [Info.plist](../Info.plist). The Git tag should match the version with a leading `v`.
2. Check the [listing, screenshots, contact details and device test plan](APP_STORE.md). Ensure the [privacy policy](PRIVACY.md) and [help page](SUPPORT.md) are publicly reachable.
3. Run the same commands as [continuous integration](../.github/workflows/ci.yml) from the repo root.

```sh
swift test
scripts/release.sh check
```

The check creates two temporary, ad hoc signed archives and removes them on exit. It checks architectures, signatures, sandbox and audio entitlements, app icons, bundle metadata, privacy manifest syntax, and previously used private API names. It also checks that only the direct build contains the Buy Me a Coffee URL. Keep all ad hoc and local development builds private.

## Mac App Store

Sign in to Xcode with the [Apple Developer Program](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases) team that owns `com.bchip.AudioMixer`. Register the identifier and create the app record before the first submission. Ensure that team can use [Apple Distribution and Mac Installer Distribution certificates](https://developer.apple.com/help/account/certificates/certificates-overview/). Keep signing material out of Git.

```sh
TEAM_ID=YOUR_TEAM_ID scripts/release.sh app-store
```

Xcode can update signing assets using the selected team. The [export settings](../Config/AppStoreExport.plist) keep the build number and produce a signed installer in `build/releases.noindex/<version>-<build>/store/`. The script checks the installer signature and stops there. Use [Transporter](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) for upload, then validate the build in TestFlight and complete the [submission checklist](APP_STORE.md). Retain the archive and its dSYM files for crash reports.

For the Xcode interface, select the **AudioMixer** scheme and your team under **Signing & Capabilities**. Choose **Any Mac**, then **Product → Archive**. In Organizer, validate the archive before choosing **Distribute App → App Store Connect**. The scheme defaults to the store build.

## GitHub Releases

### Sign on your Mac

Install a [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates) with its private key. Save a [notarytool Keychain profile](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) once, using the interactive prompts.

```sh
xcrun notarytool store-credentials "AudioMixer-notary"
TEAM_ID=YOUR_TEAM_ID NOTARY_PROFILE=AudioMixer-notary scripts/release.sh github
```

This command compiles with `DIRECT_DISTRIBUTION`, signs with a secure timestamp and Hardened Runtime, and submits the app to Apple for notarization. After acceptance it staples the ticket to the app, verifies Gatekeeper acceptance, and creates a fresh ZIP and SHA-256 file. Use the final `AudioMixer-<version>-macOS.zip` and matching `.zip.sha256` in `build/releases.noindex/<version>-<build>/` for a draft release. Keep the intermediate `submission.zip` private. For a rejected submission, inspect `notary.plist` and run `xcrun notarytool log SUBMISSION_ID --keychain-profile AudioMixer-notary`.

### Or sign with GitHub Actions

The [draft workflow](../.github/workflows/release.yml) runs only when dispatched against a version tag. Before adding secrets, configure the **release** environment with required reviewers and deployment restricted to protected release tags. Limit who can create and change these tags. Review the tagged commit, including scripts and workflows, before approving a run.

Store these [environment secrets](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications) only if using hosted signing.

| Name | Value |
| --- | --- |
| `TEAM_ID` | Apple Developer team identifier |
| `DEVELOPER_ID_P12_BASE64` | Base64 of the password-protected Developer ID Application certificate and private key exported as a .p12 |
| `DEVELOPER_ID_P12_PASSWORD` | Password for that export |
| `NOTARY_KEY_BASE64` | Base64 of the App Store Connect team API key file (.p8) |
| `NOTARY_KEY_ID` | Key ID for that team API key |
| `NOTARY_ISSUER_ID` | Issuer ID from App Store Connect |

After the reviewed tag is on GitHub and the workflow is on the default branch, dispatch it using the [GitHub CLI](https://cli.github.com/manual/gh_workflow_run). For example, for the first release run `gh workflow run release.yml --ref v1.0.0`.

The workflow uses a temporary Keychain on a disposable macOS runner. It checks the tag, runs tests, signs and notarizes the app, verifies the checksum, and attaches the final ZIP and checksum to a **draft**. Review the release notes, download both files, run `shasum -a 256 -c AudioMixer-1.0.0-macOS.zip.sha256` with the actual version, and test a clean install from that ZIP before publishing.

## Refresh the artwork

Run these commands on macOS from the project root. The capture tool is available only in debug builds. It uses sample devices and app settings and does not open an audio tap. The store layouts use the light and dark panel images from `build/captures/`.

```sh
swift scripts/design/draw-icon.swift
swift run AudioMixer --snapshots build/captures --gif --check-layout
cp build/captures/mix.gif docs/images/mix.gif
swift scripts/design/store.swift
```

Check the GIF and both screenshots in the README. Verify the Mac images are 2560 × 1600 pixels with no alpha channel before uploading.
