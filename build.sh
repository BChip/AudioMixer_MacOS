#!/bin/bash
# Local development only. Use scripts/release.sh for signed distribution.
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-}
case "$mode" in
    ""|--install) ;;
    *) echo "Usage: ./build.sh [--install [--restore-login]]" >&2; exit 2 ;;
esac
if [[ $# -gt 2 || ($# -eq 2 && "${2:-}" != --restore-login) ]]; then exit 2; fi

mkdir -p build/local.noindex
work=$(mktemp -d "$PWD/build/local.noindex/staging.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
name="Audio Mixer.app"
app="$work/$name"
id=com.bchip.AudioMixer
swift build -c release -Xswiftc -Osize -Xswiftc -DDIRECT_DISTRIBUTION -Xswiftc -DLOCAL_INSTALL
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp Resources/AppIcon.icns Config/PrivacyInfo.xcprivacy "$app/Contents/Resources/"
cp "$(swift build -c release --show-bin-path)/AudioMixer" "$app/Contents/MacOS/"
strip -x "$app/Contents/MacOS/AudioMixer"
codesign --force --sign - --identifier "$id" --options runtime --entitlements Config/AudioMixer.entitlements "$app"
codesign --verify --strict "$app"

# Leave a ZIP instead of a second launchable app that Spotlight might find.
if [[ -z $mode ]]; then
    ditto -ck --keepParent "$app" "$work/local.zip"
    mv "$work/local.zip" build/AudioMixer-local.zip
    echo "Built build/AudioMixer-local.zip (ad hoc, for this Mac only)"
    exit
fi

dest="/Applications/$name"
legacy="/Applications/Sound Manager.app"
old_build="$PWD/build/Sound Manager.app"

check_bundle() {
    [[ -e "$1" || -L "$1" ]] || return 0
    if [[ -L "$1" || ! -d "$1" || $(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist") != "$2" ]]; then
        echo "Refusing to replace an unrelated app at $1" >&2
        exit 1
    fi
    codesign --verify --strict "$1"
}
check_bundle "$dest" "$id"
check_bundle "$legacy" local.soundmanager
check_bundle "$old_build" local.soundmanager

# Only stop the exact installations being updated. Let pending preferences flush.
swift -e '
    import AppKit
    for url in CommandLine.arguments.dropFirst() {
        let id = Bundle(path: url)?.bundleIdentifier
        guard let id else { continue }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: id)
            where app.bundleURL?.path == url {
            guard app.terminate() else { exit(1) }
            let deadline = Date().addingTimeInterval(6)
            while !app.isTerminated && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            guard app.isTerminated else { exit(1) }
        }
    }
' "$dest" "$legacy" "$old_build"

args=(--args)
input=/dev/null
prefs="$HOME/Library/Preferences/local.soundmanager.plist"
if [[ -d "$legacy" && -f "$prefs" ]] && plutil -extract mixSettings raw "$prefs" | base64 -D > "$work/mix"; then
    input="$work/mix"
    args+=(--restore-mix)
fi
if [[ "${2:-}" == --restore-login ]]; then args+=(--restore-login); fi

# Keep a recoverable copy, including on failed updates. Don't leave a duplicate .app.
backup=$(mktemp -d "$PWD/build/local.noindex/backup.XXXXXXXX")
archive() {
    if [[ -d "$1" ]]; then
        ditto -ck --keepParent "$1" "$backup/$2.zip"
        unzip -tq "$backup/$2.zip"
    fi
}
archive "$dest" previous
archive "$legacy" sound-manager
archive "$old_build" old-build
if [[ -d "$dest" ]]; then mv "$dest" "$work/previous.app"; fi
install_app() {
    ditto "$app" "$dest" && codesign --verify --strict "$dest" &&
        open --stdin "$input" "$dest" "${args[@]}" &&
        sleep 2 && pgrep -f "^$dest/Contents/MacOS/AudioMixer( |$)" >/dev/null
}
if ! install_app; then
    if [[ -d "$dest" ]]; then mv "$dest" "$work/failed.app"; fi
    if [[ -d "$work/previous.app" ]]; then
        mv "$work/previous.app" "$dest"
        open "$dest"
    elif [[ -d "$legacy" ]]; then
        open "$legacy"
    fi
    echo "Launch failed. The previous installation is available. Backups in $backup" >&2
    exit 1
fi
if [[ -d "$legacy" ]]; then mv "$legacy" "$work/old-installed.app"; fi
if [[ -d "$old_build" ]]; then mv "$old_build" "$work/old-build.app"; fi
echo "Installed $dest. Local backups are in $backup"
