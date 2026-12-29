#!/bin/bash
# Run from any directory. Only 'github' submits anything to Apple's notary.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "Release check failed. $*" >&2; exit 1; }
read_key() { plutil -extract "$2" raw -o - "$1"; }

mode=${1:-check}
case "$mode" in
    check) ;;
    github|app-store) : "${TEAM_ID:?Set TEAM_ID to the Apple Developer team identifier.}" ;;
    *) fail "Usage: scripts/release.sh [check|app-store|github]" ;;
esac
plutil -lint Info.plist Config/{AppStoreExport.plist,AudioMixer.entitlements,PrivacyInfo.xcprivacy}
version=$(read_key Info.plist CFBundleShortVersionString)
build=$(read_key Info.plist CFBundleVersion)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $build =~ ^[1-9][0-9]*$ ]] || fail "Check version or build number."
if [[ $mode == github && ${GITHUB_ACTIONS:-} == true ]]; then
    [[ $GITHUB_REF == "refs/tags/v$version" ]] || fail "Expected tag v$version."
fi

# Keep archives out of Spotlight. Throw away the temporary test bundles on exit.
mkdir -p build/releases.noindex
output="$PWD/build/releases.noindex/$version-$build"
derived="$PWD/build/DerivedData"
if [[ $mode == check ]]; then
    output=$(mktemp -d "${TMPDIR:-/tmp}/AudioMixer-check.XXXXXXXX")
    derived="$output/DerivedData"
    trap 'rm -rf "$output"' EXIT
fi
mkdir -p "$output"

archive() {
    local channel=$1
    shift
    archive_path="$output/$channel.xcarchive"
    app="$archive_path/Products/Applications/Audio Mixer.app"
    local info="$app/Contents/Info.plist"
    local binary="$app/Contents/MacOS/AudioMixer"
    local resources="$app/Contents/Resources"
    local conditions=""
    if [[ $channel == github ]]; then conditions=DIRECT_DISTRIBUTION; fi
    echo "Archiving Audio Mixer $version ($build) for $channel"
    xcodebuild -quiet -project AudioMixer.xcodeproj -scheme AudioMixer -configuration Release \
        -destination 'generic/platform=macOS' -derivedDataPath "$derived" \
        -archivePath "$archive_path" "SWIFT_ACTIVE_COMPILATION_CONDITIONS=$conditions" "$@" archive

    [[ $(read_key "$info" CFBundleIdentifier) == com.bchip.AudioMixer &&
       $(read_key "$info" CFBundleExecutable) == AudioMixer &&
       $(read_key "$info" CFBundleShortVersionString) == "$version" &&
       $(read_key "$info" CFBundleVersion) == "$build" &&
       $(read_key "$info" CFBundleIconName) == AppIcon &&
       -n $(read_key "$info" LSApplicationCategoryType) &&
       -n $(read_key "$info" NSAudioCaptureUsageDescription) &&
       -s "$resources/AppIcon.icns" && -s "$resources/Assets.car" ]] || fail "Check app metadata or icon."
    plutil -lint "$resources/PrivacyInfo.xcprivacy"
    for arch in arm64 x86_64; do lipo "$binary" -verify_arch "$arch"; done
    codesign --verify --strict "$app"
    codesign -d --entitlements - --xml "$app" > "$output/$channel.entitlements"
    for key in com.apple.security.app-sandbox com.apple.security.device.audio-input; do
        [[ $(/usr/libexec/PlistBuddy -c "Print :$key" "$output/$channel.entitlements") == true ]] || fail "Missing $key."
    done
    if LC_ALL=C grep -aqE 'TCCAccess(Preflight|Request)|PrivateFrameworks/TCC|responsibility_get_pid_responsible_for_pid' "$binary"; then
        fail "Found a private API reference."
    fi
    if LC_ALL=C grep -aqi 'buymeacoffee' "$binary"; then
        [[ $channel == github ]] || fail "The direct support link is present in the store build."
    elif [[ $channel == github ]]; then
        fail "The direct support link is missing from the GitHub build."
    fi
}

case "$mode" in
    check)
        # Xcode's local ad hoc signature lets CI inspect entitlements without a developer account.
        archive app-store CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
        archive github CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
        echo "Both universal archives passed local checks."
        ;;
    app-store)
        archive app-store -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM_ID"
        xcodebuild -exportArchive -archivePath "$archive_path" -allowProvisioningUpdates \
            -exportOptionsPlist Config/AppStoreExport.plist -exportPath "$output/store"
        pkgutil --check-signature "$output/store/"*.pkg
        echo "App Store package exported to $output/store"
        ;;
    github)
        if [[ -n ${NOTARY_KEY_PATH:-} ]]; then
            auth=(--key "$NOTARY_KEY_PATH" --key-id "${NOTARY_KEY_ID:?}" --issuer "${NOTARY_ISSUER_ID:?}")
        else
            auth=(--keychain-profile "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool Keychain profile.}")
        fi
        archive github CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
            DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO OTHER_CODE_SIGN_FLAGS=--timestamp
        signature=$(codesign -dv --verbose=4 "$app" 2>&1)
        [[ $signature == *"Authority=Developer ID Application:"* && $signature == *"TeamIdentifier=$TEAM_ID"* &&
           $signature == *"(runtime)"* && $signature == *"Timestamp="* ]] || fail "Check Developer ID, team, runtime and timestamp."

        # Staple the ticket to the app, then rebuild the ZIP for offline installation.
        cd "$output"
        ditto -c -k --keepParent --sequesterRsrc "$app" submission.zip
        xcrun notarytool submit submission.zip "${auth[@]}" --wait --output-format plist > notary.plist
        plutil -p notary.plist
        [[ $(read_key notary.plist status) == Accepted ]] || fail "Check the notary log for the submission ID above."
        xcrun stapler staple "$app"
        xcrun stapler validate "$app"
        codesign --verify --strict "$app"
        spctl --assess --type execute --verbose "$app"
        zip="AudioMixer-$version-macOS.zip"
        ditto -c -k --keepParent --sequesterRsrc "$app" "$zip"
        shasum -a 256 "$zip" > "$zip.sha256"
        echo "Ready for GitHub at $output/$zip"
        ;;
esac
