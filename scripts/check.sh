#!/bin/bash
# Everything that must pass before a commit: a clean build, the core checks and the app bundle. The free app is
# always checked, as anyone building this repository gets it; with a Smorza Pro checkout (scripts/build.sh finds it
# the same way) the build with Smorza Pro in it is checked too.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/bundle.sh
pro=$(smorza_pro_checkout)

echo "== stray copies"
# iCloud Drive leaves "File 2.swift" copies in synced folders; a stray copy would redeclare its types.
copies=$(find . -name '.build*' -prune -o -path ./build -prune -o -path ./.git -prune -o -name '* [0-9].*' -print)
if [[ -n "$copies" ]]; then
    echo "$copies"
    echo "Delete these conflict copies first"
    exit 1
fi

echo "== format"
swift format lint --strict --parallel --recursive Package.swift Sources Checks scripts SmorzaKit \
    || { echo "Formatting is off: run scripts/format.sh"; exit 1; }

# release_build: builds every product of the variant use_variant chose and fails on any warning.
release_build() {
    local output
    output="$(swift build -c release --scratch-path "$SCRATCH" 2>&1)" || { echo "$output"; exit 1; }
    if grep -q "warning:" <<<"$output"; then
        grep "warning:" <<<"$output" | sort -u
        echo "Build has warnings"
        exit 1
    fi
}

# check_bundle: what build/Smorza.app must hold, whichever variant scripts/build.sh just made.
check_bundle() {
    local plist="build/Smorza.app/Contents/Info.plist"
    local key
    for key in NSAudioCaptureUsageDescription LSUIElement CFBundleIdentifier SUFeedURL SUPublicEDKey; do
        /usr/libexec/PlistBuddy -c "Print :$key" "$plist" >/dev/null || { echo "Info.plist is missing $key"; exit 1; }
    done
    [[ -d build/Smorza.app/Contents/Frameworks/Sparkle.framework ]] || { echo "Sparkle.framework is missing"; exit 1; }
    # The Shortcuts actions, when Xcode's metadata processor is there to build them.
    if xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then
        local actions="build/Smorza.app/Contents/Resources/Metadata.appintents/extract.actionsdata"
        [[ -f "$actions" ]] || { echo "Metadata.appintents is missing from the app"; exit 1; }
        plutil -extract actions.SetAppVolumeIntent raw -o - "$actions" >/dev/null 2>&1 \
            || plutil -extract actions json -o - "$actions" | grep -q SetAppVolumeIntent \
            || { echo "Metadata.appintents has no Set App Volume action"; exit 1; }
    fi
    # The compiled strings of every language.
    if xcrun --find xcstringstool >/dev/null 2>&1; then
        local language
        for language in en de fr hr ja; do
            [[ -d "build/Smorza.app/Contents/Resources/$language.lproj" ]] \
                || { echo "$language.lproj is missing"; exit 1; }
        done
        [[ -f build/Smorza.app/Contents/Resources/de.lproj/Localizable.strings ]] || { echo "No German strings"; exit 1; }
    fi
    local resources name
    shopt -s nullglob
    for resources in "$(swift build -c release --scratch-path "$SCRATCH" --show-bin-path)"/*.bundle; do
        name=$(basename "$resources")
        [[ -d "build/Smorza.app/Contents/Resources/$name" ]] || { echo "$name is missing from the app"; exit 1; }
    done
    shopt -u nullglob
    # Checked on a clean copy: in a synced folder iCloud tags files with Finder info at any moment, which
    # strict verification refuses although the signature is intact.
    local verify
    verify=$(mktemp -d "${TMPDIR:-/tmp}/smorza-verify.XXXXXX")
    ditto --norsrc --noextattr build/Smorza.app "$verify/Smorza.app"
    codesign --verify --deep --strict "$verify/Smorza.app"
    rm -rf "$verify"
}

echo "== build"
use_variant ""
release_build

echo "== core checks"
"$(swift build -c release --scratch-path "$SCRATCH" --show-bin-path)/MixerCoreChecks"

echo "== app bundle"
SMORZA_PRO=0 scripts/build.sh >/dev/null
check_bundle
# Every string in every language.
if xcrun --find xcstringstool >/dev/null 2>&1; then
    python3 -I scripts/check-translations.py Resources/*.xcstrings
fi
xmllint --noout docs/appcast.xml

if [[ -n "$pro" ]]; then
    echo "== Smorza Pro"
    # Its own formatting, checks and strings, built against this checkout's SmorzaKit.
    SMORZA_PATH="$PWD" "$pro/scripts/check.sh"

    echo "== build with Smorza Pro"
    use_variant "$pro"
    release_build

    echo "== app bundle with Smorza Pro"
    SMORZA_PRO_PATH="$pro" scripts/build.sh >/dev/null
    check_bundle
fi
echo "All checks passed"
