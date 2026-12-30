#!/bin/bash
# Run from any directory. Only 'github' and 'github-zip' submit to Apple's notary.
set -euo pipefail
cd "$(dirname "$0")/.."
# The installer runs as root. Everyone must be able to read the installed signature.
umask 022

fail() { echo "Release check failed. $*" >&2; exit 1; }
read_key() { plutil -extract "$2" raw -o - "$1"; }

mode=${1:-check}
case "$mode" in
    check|preview) ;;
    github|github-zip|export-zip|app-store) : "${TEAM_ID:?Set TEAM_ID to the Apple Developer team identifier.}" ;;
    *) fail "Usage: scripts/release.sh [check|preview|app-store|github-zip|export-zip|github]" ;;
esac
plutil -lint Info.plist Config/{AppStoreExport.plist,AudioMixer.entitlements,PrivacyInfo.xcprivacy}
version=$(read_key Info.plist CFBundleShortVersionString)
build=$(read_key Info.plist CFBundleVersion)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $build =~ ^[1-9][0-9]*$ ]] || fail "Check version or build number."
if [[ ($mode == github* || $mode == export-zip) && ${GITHUB_ACTIONS:-} == true ]]; then
    [[ $GITHUB_REF == "refs/tags/v$version" ]] || fail "Expected tag v$version."
fi

# Keep archives out of Spotlight. Throw away the temporary test bundles on exit.
mkdir -p build/releases.noindex
output="$PWD/build/releases.noindex/$version-$build"
derived="$PWD/build/DerivedData"
if [[ $mode == check || $mode == preview ]]; then
    output=$(mktemp -d "${TMPDIR:-/tmp}/AudioMixer-check.XXXXXXXX")
    derived="$output/DerivedData"
    trap 'rm -rf "$output"' EXIT
fi
mkdir -p "$output"
dmg="AudioMixer-$version-macOS.dmg"

archive() {
    local channel=$1
    shift
    archive_path="$output/$channel.xcarchive"
    if [[ $mode == github-zip ]]; then archive_path="$output/direct-auto.xcarchive"; fi
    app="$archive_path/Products/Applications/Audio Mixer.app"
    local conditions=""
    if [[ $channel == github ]]; then conditions=DIRECT_DISTRIBUTION; fi
    echo "Archiving Audio Mixer $version ($build) for $channel"
    xcodebuild -quiet -project AudioMixer.xcodeproj -scheme AudioMixer -configuration Release \
        -destination 'generic/platform=macOS' -derivedDataPath "$derived" \
        -archivePath "$archive_path" "SWIFT_ACTIVE_COMPILATION_CONDITIONS=$conditions" "$@" archive

    check_app "$channel" "$app"
}

check_permissions() {
    local unreadable
    unreadable=$(find "$1" \( -type f ! -perm -004 \) -o \( -type d ! -perm -005 \))
    [[ -z "$unreadable" ]] || fail "App contents unreadable by other users: $unreadable"
    [[ -x "$1/Contents/MacOS/AudioMixer" && -z $(find "$1/Contents/MacOS/AudioMixer" ! -perm -005) ]] ||
        fail "The app must be executable by all users."
}

check_app() {
    local channel=$1 app=$2
    local info="$app/Contents/Info.plist"
    local binary="$app/Contents/MacOS/AudioMixer"
    local resources="$app/Contents/Resources"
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
    check_permissions "$app"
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

check_store_package() (
    local work payload
    pkgutil --check-signature "$1"
    work=$(mktemp -d "$output/verify-store.XXXXXXXX")
    trap 'rm -rf "$work"' EXIT
    pkgutil --expand-full "$1" "$work/expanded"
    payload=$(find "$work/expanded" -name 'Audio Mixer.app' -type d)
    [[ -d "$payload" ]] || fail "Expected one Audio Mixer.app in the installer."
    check_app app-store "$payload"
)

check_developer_id() {
    signature=$(codesign -dv --verbose=4 "$app" 2>&1)
    [[ $signature == *"Authority=Developer ID Application:"* && $signature == *"TeamIdentifier=$TEAM_ID"* &&
       $signature == *"(runtime)"* && $signature == *"Timestamp="* ]] || fail "Check Developer ID, team, runtime and timestamp."
}

package_zip() (
    cd "$output"
    local staging zip
    staging=$(mktemp -d "$output/zip.XXXXXXXX")
    trap 'rm -rf "$staging"' EXIT
    xcrun stapler validate "$app"
    codesign --verify --strict "$app"
    spctl --assess --type execute --verbose "$app"
    zip="AudioMixer-$version-macOS.zip"
    ditto -c -k --keepParent --sequesterRsrc "$app" "$staging/$zip"
    ditto -xk "$staging/$zip" "$staging/extracted"
    check_permissions "$staging/extracted/Audio Mixer.app"
    codesign --verify --strict "$staging/extracted/Audio Mixer.app"
    xcrun stapler validate "$staging/extracted/Audio Mixer.app"
    spctl --assess --type execute --verbose "$staging/extracted/Audio Mixer.app"
    mv "$staging/$zip" "$zip"
    shasum -a 256 "$zip" > "$zip.sha256"
    shasum -a 256 -c "$zip.sha256"
    echo "Verified ZIP and checksum at $output/$zip"
)

# Use the system disk-image tools so headless CI doesn't need Finder automation.
disk_image() (
    local work mount identity
    work=$(mktemp -d "$output/dmg.XXXXXXXX")
    cleanup() {
        if [[ -n "$mount" ]]; then hdiutil detach "$mount" -quiet || return; fi
        rm -rf "$work"
    }
    mount=""
    trap cleanup EXIT
    mkdir "$work/contents" "$work/mount"
    ditto "$app" "$work/contents/Audio Mixer.app"
    ln -s /Applications "$work/contents/Applications"
    cp "$app/Contents/Resources/AppIcon.icns" "$work/contents/.VolumeIcon.icns"
    SetFile -a C "$work/contents"
    hdiutil create -quiet -volname "Audio Mixer" -fs HFS+ -format UDZO \
        -srcfolder "$work/contents" "$work/package.dmg"
    if [[ $mode == github ]]; then
        # Sign the DMG with the same Developer ID Application certificate as the app.
        identity=$(printf '%s\n' "$signature" | sed -n 's/^Authority=\(Developer ID Application: .*\)$/\1/p')
        [[ -n $identity ]] || fail "Missing Developer ID."
        codesign --timestamp --identifier com.bchip.AudioMixer.diskimage --sign "$identity" "$work/package.dmg"
        codesign --verify --strict "$work/package.dmg"
    fi
    hdiutil verify -quiet "$work/package.dmg"
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "$work/mount" "$work/package.dmg"
    mount="$work/mount"
    [[ $(readlink "$mount/Applications") == /Applications ]] || fail "Missing Applications shortcut."
    codesign --verify --strict "$mount/Audio Mixer.app"
    cmp "$app/Contents/MacOS/AudioMixer" "$mount/Audio Mixer.app/Contents/MacOS/AudioMixer"
    hdiutil detach -quiet "$mount"
    mount=""
    mv "$work/package.dmg" "$output/$dmg"
    echo "Verified the read-only disk image, app and Applications shortcut."
)

case "$mode" in
    check)
        # Xcode's local ad hoc signature lets CI inspect entitlements without a developer account.
        archive app-store CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
        archive github CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
        disk_image
        echo "Both universal archives passed local checks."
        ;;
    preview)
        archive github CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
        disk_image
        mv "$output/$dmg" build/AudioMixer-local.dmg
        echo "Local preview only at build/AudioMixer-local.dmg. Do not distribute."
        ;;
    app-store)
        archive app-store -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM_ID"
        xcodebuild -exportArchive -archivePath "$archive_path" -allowProvisioningUpdates \
            -exportOptionsPlist Config/AppStoreExport.plist -exportPath "$output/store"
        check_store_package "$output/store/Audio Mixer.pkg"
        echo "App Store package exported to $output/store"
        ;;
    github-zip)
        # Preserve pending submissions so a retry never starts a duplicate upload.
        [[ ! -d "$output/direct-auto.xcarchive/Submissions" ]] ||
            fail "An upload already exists for this build. Run export-zip or increment CFBundleVersion."
        archive github -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM_ID"
        options="$output/DirectNotary.plist"
        plutil -create xml1 "$options"
        plutil -insert method -string developer-id "$options"
        plutil -insert destination -string upload "$options"
        plutil -insert signingStyle -string automatic "$options"
        plutil -insert teamID -string "$TEAM_ID" "$options"
        xcodebuild -exportArchive -archivePath "$archive_path" -allowProvisioningUpdates \
            -exportOptionsPlist "$options" -exportPath "$output/direct-submission"
        echo "After Apple approves this build, run TEAM_ID=$TEAM_ID scripts/release.sh export-zip"
        ;;
    export-zip)
        work=$(mktemp -d "$output/export.XXXXXXXX")
        trap 'rm -rf "$work"' EXIT
        xcodebuild -exportNotarizedApp -archivePath "$output/direct-auto.xcarchive" -exportPath "$work/notarized"
        app="$work/notarized/Audio Mixer.app"
        # Older archives may have been signed under a restrictive umask.
        chmod 644 "$app/Contents/_CodeSignature/CodeResources"
        check_app github "$app"
        check_developer_id
        package_zip
        ;;
    github)
        if [[ -n ${NOTARY_KEY_PATH:-} ]]; then
            auth=(--key "$NOTARY_KEY_PATH" --key-id "${NOTARY_KEY_ID:?}" --issuer "${NOTARY_ISSUER_ID:?}")
        else
            auth=(--keychain-profile "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool Keychain profile.}")
        fi
        archive github CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
            DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO OTHER_CODE_SIGN_FLAGS=--timestamp
        check_developer_id

        # A single submission produces tickets for both the image and its nested app.
        disk_image
        cd "$output"
        xcrun notarytool submit "$dmg" "${auth[@]}" --wait --output-format plist > notary.plist
        plutil -p notary.plist
        [[ $(read_key notary.plist status) == Accepted ]] || fail "Check the notary log for the submission ID above."
        xcrun stapler staple "$dmg"
        xcrun stapler validate "$dmg"
        codesign --verify --strict "$dmg"
        spctl --assess --type open --context context:primary-signature --verbose "$dmg"
        shasum -a 256 "$dmg" > "$dmg.sha256"
        # Keep an alternate ZIP with a ticket attached directly to its app.
        xcrun stapler staple "$app"
        package_zip
        echo "Verified disk image and checksum at $output/$dmg"
        ;;
esac
