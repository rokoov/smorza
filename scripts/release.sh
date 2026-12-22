#!/bin/bash
# Builds a universal (Apple silicon + Intel) Smorza.app, zips it for Sparkle and puts it in a disk
# image for the website, both for a GitHub Release.
#   scripts/release.sh    -> build/Smorza-<version>.zip and build/Smorza-<version>.dmg
#
#   Signed with the "Smorza Self-Signed" certificate from the login keychain (docs/RELEASING.md), so
#   macOS keeps System Audio Recording and Accessibility across updates. Gatekeeper still blocks
#   downloaded copies until the user allows them once. ADHOC=1 signs ad hoc instead, on purpose only:
#   every Mac then asks for the permissions again after the update.
#   SIGN_IDENTITY="Developer ID Application: <name> (<team>)" signs with that certificate and the
#   hardened runtime instead.
#   NOTARY_PROFILE=<profile> then has Apple notarize the zip, staples the ticket to the app and zips
#   it again, and does the same for the disk image. The profile is saved once with
#   `xcrun notarytool store-credentials` (docs/RELEASING.md).
#
# Command Line Tools cannot build several architectures in one go, so each is built on its own
# and the two binaries are joined with lipo.
#
# A release always has Smorza Pro built in, from a clean checkout at ../smorza-pro or SMORZA_PRO_PATH, and never
# a test build of it.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/bundle.sh

if [[ -n "${NOTARY_PROFILE:-}" && -z "${SIGN_IDENTITY:-}" ]]; then
    echo "NOTARY_PROFILE needs SIGN_IDENTITY: Apple notarizes only apps signed with a Developer ID" >&2
    exit 1
fi

if [[ "${SMORZA_PRO:-}" == 0 ]]; then
    echo "A release always has Smorza Pro built in: unset SMORZA_PRO" >&2
    exit 1
fi
if [[ -n "${TRIAL_TEST:-}" ]]; then
    echo "TRIAL_TEST makes a test build: unset it for a release" >&2
    exit 1
fi
# The certificate every release is signed with, by its SHA-1: macOS keeps an app's permissions for as long as
# its signature names the same certificate, so a release signed with any other one would reset them on every Mac.
self_signed_name="Smorza Self-Signed"
self_signed_sha1=77E58BA6C8F92C3627FE048E1701EABFDCDF648B
if [[ -z "${SIGN_IDENTITY:-}" && "${ADHOC:-}" != 1 ]]; then
    identities=$(security find-identity -p codesigning)
    if ! grep -q "$self_signed_sha1" <<<"$identities"; then
        if grep -q "\"$self_signed_name\"" <<<"$identities"; then
            echo "The keychain's \"$self_signed_name\" is not the one releases are signed with" \
                "($self_signed_sha1): import its backup (docs/RELEASING.md)" >&2
        else
            echo "\"$self_signed_name\" is not in the keychain: import its backup (docs/RELEASING.md)," \
                "or set ADHOC=1 to sign ad hoc and have every Mac ask for its permissions again" >&2
        fi
        exit 1
    fi
    SELF_SIGN_IDENTITY=$self_signed_sha1
    echo "Signing with \"$self_signed_name\" ($self_signed_sha1)"
fi
pro=$(smorza_pro_checkout)
if [[ -z "$pro" ]]; then
    echo "A release needs the Smorza Pro checkout: put it at ../smorza-pro or set SMORZA_PRO_PATH" >&2
    exit 1
fi
if [[ -n "$(git -C "$pro" status --porcelain)" ]]; then
    git -C "$pro" status --short >&2
    echo "The Smorza Pro checkout has changes that are not committed" >&2
    exit 1
fi
echo "Smorza Pro $(git -C "$pro" rev-parse --abbrev-ref HEAD) at $(git -C "$pro" rev-parse --short HEAD)"
use_variant "$pro"

# notarize <zip or dmg>: uploads it to Apple's notary service and waits for the verdict. Anything
# but Accepted prints Apple's log, which names each file that failed and why.
notarize() {
    local file=$1
    local report id status
    # The verdict is read from notarytool's report rather than from its exit status.
    report=$(xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json) || true
    id=$(plutil -extract id raw -o - - <<<"$report" 2>/dev/null) || id=""
    status=$(plutil -extract status raw -o - - <<<"$report" 2>/dev/null) || status=""
    if [[ "$status" != "Accepted" ]]; then
        echo "Notarization failed${status:+: $status}" >&2
        if [[ -n "$id" ]]; then
            xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
        fi
        exit 1
    fi
    echo "Notarized, submission $id"
}

# A release carries the Shortcuts actions and the translations, which Xcode's tools build.
for tool in appintentsmetadataprocessor xcstringstool; do
    if ! xcrun --find "$tool" >/dev/null 2>&1; then
        echo "A release needs Xcode for $tool: sudo xcode-select -s /Applications/Xcode.app" >&2
        exit 1
    fi
done

plist=Resources/Info.plist
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist")
minimum=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$plist")

work=$(mktemp -d "${TMPDIR:-/tmp}/smorza-binary.XXXXXX")
binaries=()
for arch in arm64 x86_64; do
    triple="$arch-apple-macosx$minimum"
    swift build -c release --scratch-path "$SCRATCH" --product Smorza --triple "$triple"
    products=$(swift build -c release --scratch-path "$SCRATCH" --product Smorza --triple "$triple" --show-bin-path)
    # Copied at once: some SwiftPM versions put both architectures in the same output folder.
    cp -X "$products/Smorza" "$work/Smorza-$arch"
    binaries+=("$work/Smorza-$arch")
    # Sparkle ships one universal framework, the same for both builds, and resource bundles hold
    # no code.
    sparkle="$products/Sparkle.framework"
    shopt -s nullglob
    resources=("$products"/*.bundle)
    shopt -u nullglob
done
joined="$work/Smorza"
lipo -create "${binaries[@]}" -output "$joined"
# A build SwiftPM kept from before can still hold a test switch, which marks itself with this string.
if grep -q "SMORZA_TEST_BUILD" "$joined"; then
    echo "The binary is a test build: delete $SCRATCH and run the release again" >&2
    exit 1
fi
staged=$(make_app "$joined" "$sparkle" ${resources[@]+"${resources[@]}"})
rm -rf "$work"
sign_app "$staged"
if [[ -n "${SELF_SIGN_IDENTITY:-}" ]]; then
    # The requirement macOS checks permissions against has to name the app and the certificate, not this build alone.
    requirement=$(codesign -d -r - "$staged" 2>&1)
    leaf=$(tr 'A-F' 'a-f' <<<"$self_signed_sha1")
    expected="designated => identifier \"com.rokoov.smorza\" and certificate leaf = H\"$leaf\""
    grep -qF "$expected" <<<"$requirement" || {
        echo "The app's designated requirement does not name the certificate: $requirement" >&2
        exit 1
    }
fi

# Zipped from the clean, signed copy, before it lands in a folder that may be synced.
zip="build/Smorza-$version.zip"
rm -f "$zip"
ditto -c -k --norsrc --noextattr --keepParent "$staged" "$zip"
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    notarize "$zip"
    xcrun stapler staple "$staged"
    # Zipped again so the download carries the ticket and opens without Gatekeeper going online.
    rm -f "$zip"
    ditto -c -k --norsrc --noextattr --keepParent "$staged" "$zip"
    spctl --assess --type execute --verbose=2 "$staged"
elif [[ -n "${SIGN_IDENTITY:-}" ]]; then
    echo "Not notarized: Gatekeeper blocks downloaded copies until it is (set NOTARY_PROFILE)" >&2
fi

# The disk image the website hands out: the finished app and a link to drag it onto Applications.
# Sparkle keeps updating from the zip.
dmg="build/Smorza-$version.dmg"
dmg_folder=$(mktemp -d "${TMPDIR:-/tmp}/smorza-dmg.XXXXXX")
ditto --norsrc --noextattr "$staged" "$dmg_folder/Smorza.app"
ln -s /Applications "$dmg_folder/Applications"
hdiutil create -volname "Smorza" -srcfolder "$dmg_folder" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$dmg"
rm -rf "$dmg_folder"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --sign "$SIGN_IDENTITY" --timestamp "$dmg"
fi
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    notarize "$dmg"
    xcrun stapler staple "$dmg"
fi

lipo -info "$staged/Contents/MacOS/Smorza" "$staged/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle"
deliver_app "$staged" build/release/Smorza.app
shasum -a 256 "$zip" "$dmg"
