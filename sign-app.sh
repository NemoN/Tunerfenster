#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app_dir="${1:?Usage: ./sign-app.sh /path/to/Tunerfenster.app}"
mode="${SIGNING_MODE:-local}"
identity=$(./scripts/signing-identity.sh)
if [ "$mode" = release ] && [ "$identity" = - ]; then
    printf 'A release cannot use an ad-hoc signature.\n' >&2
    exit 2
fi
test -f "$app_dir/Contents/MacOS/Tunerfenster"

# Resource bundles are signed inside out. --deep is used for verification only.
resource_bundle="$app_dir/Contents/Resources/Tunerfenster_Tunerfenster.bundle"
framework="$app_dir/Contents/Frameworks/VLCKit.framework"
test -f "$framework/VLCKit"
sparkle="$app_dir/Contents/Frameworks/Sparkle.framework"
test -f "$sparkle/Sparkle"
# Sign Sparkle's executable helper, nested app and XPC services inside out.
timestamp=--timestamp=none
if [ "$mode" = release ]; then timestamp=--timestamp; fi
for component in "$sparkle/Versions/B/Autoupdate" \
    "$sparkle/Versions/B/Updater.app" \
    "$sparkle/Versions/B/XPCServices/Installer.xpc" \
    "$sparkle/Versions/B/XPCServices/Downloader.xpc" "$sparkle"; do
    if [ "$identity" = - ]; then
        codesign --force --preserve-metadata=identifier,entitlements --sign - "$component"
    else
        codesign --force --preserve-metadata=identifier,entitlements "$timestamp" --options runtime --sign "$identity" "$component"
    fi
done
widget="$app_dir/Contents/PlugIns/TunerfensterWidget.appex"
if [ "$identity" = "-" ]; then
    if [ -d "$widget" ]; then codesign --force --sign - "$widget"; fi
    codesign --force --sign - "$framework"
    codesign --force --sign - "$resource_bundle"
    codesign --force --sign - "$app_dir"
else
    timestamp=--timestamp=none
    if [ "$mode" = release ]; then timestamp=--timestamp; fi
    codesign --force "$timestamp" --options runtime --sign "$identity" "$framework"
    codesign --force "$timestamp" --sign "$identity" "$resource_bundle"
    if [ -d "$widget" ]; then
        # macOS identifies an unprovisioned shared container by signing team.
        team=$(codesign -dv --verbose=4 "$framework" 2>&1 | awk -F= '/^TeamIdentifier=/ {print $2}')
        [[ "$team" =~ ^[A-Z0-9]{10}$ ]]
        group="$team.de.local.Tunerfenster.guide"
        tmp=$(mktemp -d)
        trap 'rm -f "$tmp/app.plist" "$tmp/widget.plist"; rmdir "$tmp"' EXIT
        python3 - "$app_dir" "$widget" "$group" "$tmp" <<'PYGROUP'
import plistlib, pathlib, sys
app, widget, group, temp = sys.argv[1:]
for bundle, name in [(app, 'app'), (widget, 'widget')]:
    path = pathlib.Path(bundle) / 'Contents/Info.plist'
    info = plistlib.loads(path.read_bytes())
    info['TunerfensterGroup'] = group
    path.write_bytes(plistlib.dumps(info))
    ent = {'com.apple.security.application-groups': [group]}
    if name == 'widget': ent['com.apple.security.app-sandbox'] = True
    (pathlib.Path(temp) / (name + '.plist')).write_bytes(plistlib.dumps(ent))
PYGROUP
        codesign --force "$timestamp" --options runtime --entitlements "$tmp/widget.plist" --sign "$identity" "$widget"
        codesign --force "$timestamp" --options runtime --entitlements "$tmp/app.plist" --sign "$identity" "$app_dir"
    else
        codesign --force "$timestamp" --options runtime --sign "$identity" "$app_dir"
    fi
fi
codesign --verify --deep --strict --verbose=2 "$app_dir"
