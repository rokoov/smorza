#!/bin/bash
# Builds build/Smorza.app.
#   scripts/build.sh           build only
#   scripts/build.sh run       build and launch from build/
#   scripts/build.sh install   build, copy to /Applications and launch
# SIGN_IDENTITY picks a signing certificate, used with the hardened runtime. SELF_SIGN_IDENTITY signs
# with the certificate releases use (docs/RELEASING.md), so macOS keeps a rebuilt copy's permissions.
# Without either the app is signed ad hoc.
# Smorza Pro is built in when its checkout is at ../smorza-pro or SMORZA_PRO_PATH names it;
# SMORZA_PRO=0 builds the free app anyway.
set -euo pipefail
cd "$(dirname "$0")/.."

source scripts/bundle.sh
pro=$(smorza_pro_checkout)
use_variant "$pro"
swift build -c release --scratch-path "$SCRATCH" --product Smorza

APP="build/Smorza.app"
products=$(swift build -c release --scratch-path "$SCRATCH" --show-bin-path)
shopt -s nullglob
resources=("$products"/*.bundle)
shopt -u nullglob
staged=$(make_app "$products/Smorza" "$products/Sparkle.framework" ${resources[@]+"${resources[@]}"})
sign_app "$staged"
deliver_app "$staged" "$APP"
echo "Built $APP${pro:+ with Smorza Pro}"

case "${1:-}" in
    run)
        pkill -x Smorza 2>/dev/null || true
        open "$APP"
        echo "Launched $APP"
        ;;
    install)
        pkill -x Smorza 2>/dev/null || true
        rm -rf /Applications/Smorza.app
        ditto "$APP" /Applications/Smorza.app
        open /Applications/Smorza.app
        echo "Installed and launched /Applications/Smorza.app"
        ;;
esac
