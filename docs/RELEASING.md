# Releasing

How a Smorza release is built, signed and published, and how the app finds out about it.

## How it fits together

- `scripts/release.sh` builds the universal app, signs it with the "Smorza Self-Signed" certificate (see the
  one-time setup), zips it and puts it in a disk image. It needs Xcode, not only the Command Line Tools: Xcode's
  tools add the Shortcuts actions and the translations, and the script stops without them. A release always has
  Smorza Pro built in: the script needs a clean checkout of the private `smorza-pro` repository at
  `../smorza-pro` (or `SMORZA_PRO_PATH`), prints the commit it built, and refuses a test build (`TRIAL_TEST`).
  Smorza has no Apple Developer ID, so a downloaded copy needs **Open Anyway** once (the README explains it). What
  protects updates is Sparkle's own signature, not Apple's.
- The zip is for Sparkle and the disk image is for people: the website's Download button picks the `.dmg` from
  the latest GitHub Release by itself.
- The app checks `https://smorza.app/appcast.xml` once a day (Sparkle). The feed itself is `docs/appcast.xml` in
  this repository, and smorza.app serves it from `main` (setup below). A release therefore reaches users when its
  release PR is merged, and the feed can never announce a version that `main` does not have.
- `scripts/appcast.sh` signs the release zip with the Sparkle EdDSA key and adds it to `docs/appcast.xml`. The app
  only installs an update whose signature matches the public key in its `Info.plist`.
- The zip itself is downloaded from the GitHub Release, which is why the repository has to be public.

No entitlements file: process taps are allowed by the System Audio Recording permission
(`NSAudioCaptureUsageDescription`), not by a hardened runtime entitlement. A hardened runtime build was checked on
macOS 27: the capture check passed and a turned-down app was heard through its route. The app never opens the
microphone, so it does not ask for `com.apple.security.device.audio-input` either.

## One-time setup

1. **Sparkle signing key.** Generate the EdDSA key pair. The private key stays in the login keychain; the command
   prints the public key:

   ```sh
   "$(scripts/sparkle-tools.sh)/generate_keys"
   ```

   Put the public key in `Resources/Info.plist` as `SUPublicEDKey`, in place of `REPLACE_WITH_YOUR_PUBLIC_ED_KEY`.
   Until then the updater stays off. Back up the private key with
   `"$(scripts/sparkle-tools.sh)/generate_keys" -x <file>`, keep the file in a password manager and delete it.
   Never commit it. Losing the key means every installed copy has to be updated by hand once.
2. **The feed on smorza.app.** `https://smorza.app/appcast.xml` has to return `docs/appcast.xml` from `main`. The
   simplest way is a permanent redirect, set once in the site's hosting, to
   `https://raw.githubusercontent.com/rokoov/smorza/main/docs/appcast.xml`. A copy of the file deployed with the
   site works too, but then every release needs a site deploy. Check it:

   ```sh
   curl -fsSL https://smorza.app/appcast.xml | head -3
   ```

3. **A public repository.** Sparkle cannot download release assets from a private repository.
4. **Signing certificate.** Releases are signed with a self-signed certificate, "Smorza Self-Signed", from the
   login keychain. macOS keeps an app's permissions, System Audio Recording and Accessibility, for as long as its
   signature names the same app and certificate: `codesign -d -r - Smorza.app` shows
   `identifier "com.rokoov.smorza" and certificate leaf = H"…"`. An ad hoc signature names only its own build
   (`cdhash H"…"`), so up to 0.5.1 every update looked like a new app: macOS 27 could ask for System Audio
   Recording again, and Accessibility stayed switched on in System Settings for the old build while the new one
   went without it (#42). Apple does not trust the certificate, which changes nothing: Gatekeeper treats a download
   as it treated the ad hoc ones (**Open Anyway** once), and Sparkle installs an update on the strength of its
   EdDSA signature, which also lets the signing identity change. Smorza's certificate was made on 2026-12-18, is
   valid until 2046-12-18 and has the SHA-1 `77E58BA6C8F92C3627FE048E1701EABFDCDF648B`. `release.sh` signs only
   with that one, checks the signed app's requirement names it, and stops if it is missing (`ADHOC=1` signs ad hoc
   on purpose).

   It was made like this; the private key exists only in the keychain afterwards:

   ```sh
   d=$(mktemp -d) && cd "$d"
   cat > cert.cnf <<'EOF'
   [ req ]
   distinguished_name = subject
   x509_extensions = codesign
   prompt = no
   [ subject ]
   CN = Smorza Self-Signed
   [ codesign ]
   basicConstraints = critical, CA:false
   keyUsage = critical, digitalSignature
   extendedKeyUsage = critical, codeSigning
   subjectKeyIdentifier = hash
   EOF
   /usr/bin/openssl req -x509 -newkey rsa:3072 -sha256 -days 7305 -nodes -config cert.cnf \
       -keyout key.pem -out cert.pem
   pw=$(/usr/bin/openssl rand -hex 24)
   /usr/bin/openssl pkcs12 -export -name "Smorza Self-Signed" -inkey key.pem -in cert.pem \
       -out smorza.p12 -passout "pass:$pw"
   security import smorza.p12 -k ~/Library/Keychains/login.keychain-db -P "$pw" -T /usr/bin/codesign
   rm key.pem smorza.p12 && cd - && rm -rf "$d"
   security find-identity -p codesigning   # "Smorza Self-Signed" (CSSMERR_TP_NOT_TRUSTED) is as it should be
   ```

   `/usr/bin/openssl` is macOS's LibreSSL, whose .p12 files `security` reads; with a Homebrew OpenSSL 3, add
   `-legacy` to the export. `-T /usr/bin/codesign` lets codesign use the key without asking. Never make a second
   one while this one exists: a release signed with another certificate has every Mac ask for its permissions again.

   **Back it up**, and keep the .p12 with its password in a password manager. Without it the next release has to
   be signed with a new certificate, and every Mac asks for its permissions again. In Keychain Access, select the
   login keychain and My Certificates, select "Smorza Self-Signed" (its private key is under it), choose File >
   Export Items, save as Personal Information Exchange (.p12) and set a password; macOS asks for the login
   keychain's password to export the key. To use it on another Mac:

   ```sh
   security import smorza-self-signed.p12 -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign
   security find-identity -p codesigning | grep 77E58BA6C8F92C3627FE048E1701EABFDCDF648B
   ```

   `security import` asks for the .p12's password. If codesign ever asks for the key, enter the login keychain's
   password and choose Always Allow. A new certificate, after a loss or when this one expires in 2046, means a new
   SHA-1 in `release.sh` and one more permission prompt on every Mac.

## Each release

1. On `dev`, raise `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`.
   `CFBundleVersion` must go up with every release: it is the number Sparkle compares. Give the version's
   heading in `CHANGELOG.md` the release date.
2. Build: `scripts/release.sh` makes `build/Smorza-<version>.zip` and `build/Smorza-<version>.dmg`, signed with
   "Smorza Self-Signed", and prints the SHA-256 of both. The first release signed this way, 0.5.2, has every Mac
   that ran an ad hoc version ask once more for the permissions it had; after that updates keep them.
3. Write the release notes as plain text (`build/notes-<version>.txt`): the update window shows them as they are.
4. Add the release to the feed and commit it on `dev`:

   ```sh
   scripts/appcast.sh build/Smorza-<version>.zip build/notes-<version>.txt
   ```

   The entry carries the signature of that exact zip. Build again after this and the signature no longer matches:
   remove the entry from `docs/appcast.xml` and run `appcast.sh` on the new zip.
5. Open the release PR from `dev` into `main` and merge it. If GitHub deletes `dev` after the merge, push it back:
   `git switch dev && git merge --ff-only origin/main && git push -u origin dev`.
6. Right after the merge, tag `main` and publish the GitHub Release with the same zip and the disk image. Once
   `main` has the new feed, apps that check find the update, and until the release exists the feed points at a
   missing file.

   ```sh
   git switch main && git pull
   git tag -a v<version> -m "Smorza <version>" && git push origin v<version>
   gh release create v<version> build/Smorza-<version>.zip build/Smorza-<version>.dmg --verify-tag \
       --title "Smorza <version>" --notes-file build/notes-<version>.txt
   ```

   A file left out can be added later with `gh release upload v<version> build/Smorza-<version>.dmg`.

7. Check: `https://smorza.app/appcast.xml` lists the new version, and an older copy finds it with
   **Check for Updates…** and relaunches as the new version.
8. Homebrew: in the tap repository (`rokoov/homebrew-smorza`, made from `packaging/homebrew-smorza`), set
   `version` and `sha256` in `Casks/smorza.rb` to the new release and its disk image, then commit and push:

   ```sh
   shasum -a 256 build/Smorza-<version>.dmg
   ```

## With a Developer ID

The scripts also support a paid Apple Developer ID, should Smorza ever get one: `SIGN_IDENTITY="Developer ID
Application: <name> (<team>)"` signs every part with the hardened runtime and a timestamp, and
`NOTARY_PROFILE=<profile>` (saved with `xcrun notarytool store-credentials`) has Apple notarize the zip, then
staples the ticket and zips again. The disk image gets the same: it is signed with the identity, notarized and
stapled. Sparkle.framework is re-signed with the same certificate, so the hardened
runtime's library validation accepts it.

## When something fails

- An update downloads but does not install: the zip changed after `appcast.sh` signed it, or `SUPublicEDKey` does
  not match the key that signed it. `"$(scripts/sparkle-tools.sh)/sign_update" --verify <zip> <signature>` checks
  one against the other.
- The app never finds an update: `curl -fsSL https://smorza.app/appcast.xml` should print the feed with the new
  version, and the zip's address in it should download.
- macOS asks for a permission again after an update, or System Settings shows Smorza on in Accessibility while
  the app goes without it: the release was not signed with "Smorza Self-Signed".
  `codesign -d -r - /Applications/Smorza.app` has to show
  `certificate leaf = H"77e58ba6c8f92c3627fe048e1701eabfdcdf648b"`.
