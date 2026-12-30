# Releasing Audio Mixer

Use a Mac with full Xcode selected, Swift 6, and a macOS 15 or newer SDK. Both distribution builds target macOS 15 and include Apple silicon and Intel. The [shared Xcode project](../AudioMixer.xcodeproj) compiles the same Swift sources as the package. SwiftPM runs the tests. Use Xcode or the release script to create archives.

## One-time setup on your Mac

With automatic signing, the same Xcode account can export a Mac App Store installer and a notarized GitHub ZIP. A signed disk image requires additional setup.

1. [Enroll in the Apple Developer Program](https://developer.apple.com/programs/enroll/) with two-factor authentication. Accept the current agreements. Copy the [Team ID](https://developer.apple.com/help/glossary/team-id/) from Membership details.
2. Add your Apple Account under **Xcode → Settings → Accounts**. Select your paid team. Open `AudioMixer.xcodeproj`, select the **AudioMixer** target, and choose that team under **Signing & Capabilities**. Keep automatic signing on. Avoid committing personal team settings.
3. Confirm the [explicit App ID](https://developer.apple.com/help/account/identifiers/register-an-app-id/) is `com.bchip.AudioMixer`. If Xcode hasn't registered it, register it in Certificates, Identifiers & Profiles. In [App Store Connect](https://appstoreconnect.apple.com/), choose **Apps → + → New App**, select macOS and the same bundle ID, then fill in the name, language, and SKU from the [listing draft](APP_STORE.md). [Apple requires a record before upload](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app/).

### Additional setup for a signed DMG

Select your team in Xcode’s account settings. Under **Manage Certificates**, use **+ → Developer ID Application** if there's no valid identity and private key on this Mac. This local certificate requires the [Account Holder](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/).

[Generate an app-specific password](https://support.apple.com/en-us/102654) and enter it at the secure prompt in Terminal. Replace the email and Team ID below. [Apple's notary tool](https://developer.apple.com/documentation/technotes/tn3147-migrating-to-the-latest-notarization-tool) validates it and stores it in Keychain. Keep passwords, certificates and private keys out of chat, issue reports, and source control.

```sh
xcrun notarytool store-credentials AudioMixer-notary --apple-id "you@example.com" --team-id YOUR_TEAM_ID
```

## Before signing

1. Update `CFBundleShortVersionString` (for example, `1.0.0`) and increment `CFBundleVersion` in [Info.plist](../Info.plist). The Git tag should match the version with a leading `v`.
2. Check the [listing, screenshots, contact details and device test plan](APP_STORE.md). Ensure the [privacy policy](PRIVACY.md) and [help page](SUPPORT.md) are publicly reachable.
3. Run the same commands as [continuous integration](../.github/workflows/ci.yml) from the repo root.

```sh
swift test
scripts/release.sh check
```

The check creates two temporary, ad hoc signed archives and removes them on exit. It checks architectures, signatures, sandbox and audio entitlements, app icons, bundle metadata, privacy manifest syntax, and previously used private API names. It also checks that only the direct build contains the Buy Me a Coffee URL. It mounts a read-only DMG, verifies the app and Applications shortcut, then ejects the image. To keep an ad hoc preview at `build/AudioMixer-local.dmg`, run `scripts/release.sh preview`. Keep all local development builds private.

## Mac App Store

Select the **AudioMixer** scheme and **Any Mac**, then choose **Product → Archive**. In Organizer, validate the archive before choosing **Distribute App → App Store Connect**. The scheme defaults to the store build. [Xcode supports cloud signing](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/) for authorized accounts in Organizer.

Alternatively, to export a local installer, ensure your team can use the [App Store distribution and Mac Installer Distribution certificates](https://developer.apple.com/help/account/certificates/certificates-overview/).

```sh
TEAM_ID=YOUR_TEAM_ID scripts/release.sh app-store
```

Xcode can update signing assets using the selected team. The [export settings](../Config/AppStoreExport.plist) keep the build number and produce a signed installer in `build/releases.noindex/<version>-<build>/store/`. The script verifies the installer signature and checks the extracted app, including permissions on its signature and embedded profile. Use [Transporter](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) for upload, then validate the build in TestFlight and complete the [submission checklist](APP_STORE.md). Retain the archive and its dSYM files for crash reports.

## GitHub Releases

### ZIP with automatic signing

Use an Xcode account with access to [cloud-managed Developer ID signing](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/). The first command archives the direct build and submits it to Apple for notarization. Run it once per build.

```sh
TEAM_ID=YOUR_TEAM_ID scripts/release.sh github-zip
```

When Apple approves the submission, export the app with the ticket attached.

```sh
TEAM_ID=YOUR_TEAM_ID scripts/release.sh export-zip
```

If Xcode reports that the archive is still processing, retry only `export-zip` later. Keep the archive in place. The script checks the signature, ticket, and Gatekeeper assessment before and after unzipping. Attach `AudioMixer-<version>-macOS.zip` and its `.sha256` file from `build/releases.noindex/<version>-<build>/` to a draft release. Verify the uploaded checksum before publishing. End users unzip the download and drag Audio Mixer to Applications.

### DMG and ZIP with a local certificate

After the one-time setup, run this from the repo root.

```sh
TEAM_ID=YOUR_TEAM_ID NOTARY_PROFILE=AudioMixer-notary scripts/release.sh github
```

This builds the app with `DIRECT_DISTRIBUTION`, Hardened Runtime and a secure timestamp. It signs the app and disk image, then [submits the DMG for notarization](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow). After acceptance it staples and validates the disk image and the standalone app, checks Gatekeeper acceptance, and builds an alternate ZIP.

Attach the final `AudioMixer-<version>-macOS.dmg`, `.zip`, and both `.sha256` files from `build/releases.noindex/<version>-<build>/` to a draft release. Lead with the DMG in the instructions. Users open it, drag Audio Mixer to Applications, eject the image and launch the app. For a rejected submission, inspect `notary.plist` and run `xcrun notarytool log SUBMISSION_ID --keychain-profile AudioMixer-notary`.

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

The workflow uses a temporary Keychain on a disposable macOS runner. It checks the tag, runs tests, signs and notarizes the release, verifies the checksums, and attaches the files to a **draft**. Review the release notes, download the files, run `shasum -a 256 -c AudioMixer-1.0.0-macOS.dmg.sha256` with the actual version, and test a clean install from the DMG and ZIP on another Mac before publishing.

## Refresh the artwork

Run these commands on macOS from the project root. The capture tool is available only in debug builds. It uses sample devices and app settings and does not open an audio tap. The store layouts use the light and dark panel images from `build/captures/`.

```sh
swift scripts/design/draw-icon.swift
swift run AudioMixer --snapshots build/captures --gif --check-layout
cp build/captures/mix.gif docs/images/mix.gif
swift scripts/design/store.swift
```

Check the GIF and both screenshots in the README. Verify the Mac images are 2560 × 1600 pixels with no alpha channel before uploading. The layout checks also exercise up to 64 simulated outputs, 64 inputs, and 100 apps at three panel heights. Inspect the start and end images under `build/captures/` and check physical devices separately.
