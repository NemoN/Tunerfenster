#!/bin/bash
set -euo pipefail
app=$1
arch=$2
work=$3
target="$arch-apple-macosx14.0"
resources="$app/Contents/Resources"
intents="$PWD/Sources/Tunerfenster/SystemIntents.swift"
printf '%s\n' '["AppIntent", "AppEntity", "AppEnum", "AppShortcutsProvider"]' > "$work/protocols.json"
printf '%s\n' "$intents" > "$work/intent-sources"
printf '%s\n' "$work/Intents.swiftconstvalues" > "$work/intent-values"
xcrun swiftc -parse-as-library -target "$target" -module-name Tunerfenster -c -o "$work/Intents.o" \
    -emit-const-values-path "$work/Intents.swiftconstvalues" \
    -Xfrontend -const-gather-protocols-list -Xfrontend "$work/protocols.json" "$intents"
xcrun appintentsmetadataprocessor --output "$resources" \
    --toolchain-dir "$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")" \
    --module-name Tunerfenster --sdk-root "$(xcrun --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | tail -1 | awk '{print $NF}')" \
    --platform-family macOS --deployment-target 14.0 --target-triple "$target" \
    --source-file-list "$work/intent-sources" --swift-const-vals-list "$work/intent-values" --force
test -s "$resources/Metadata.appintents/extract.actionsdata"
widget="$app/Contents/PlugIns/TunerfensterWidget.appex/Contents"
mkdir -p "$widget/MacOS" "$widget/Resources"
xcrun swiftc -parse-as-library -application-extension -O -target "$target" \
    -module-name TunerfensterWidget -Xlinker -random_uuid \
    Sources/Tunerfenster/WidgetGuide.swift Widget/TunerfensterWidget.swift \
    -o "$widget/MacOS/TunerfensterWidget"
python3 - "$app" "$widget" <<'PYMETA'
import pathlib, plistlib, sys
app, widget = map(pathlib.Path, sys.argv[1:])
meta = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
info = {key: meta[key] for key in ('CFBundleDevelopmentRegion','CFBundleLocalizations','CFBundleShortVersionString',
    'CFBundleVersion','LSMinimumSystemVersion')}
info.update(CFBundleName='TunerfensterWidget', CFBundleDisplayName='Tunerfenster',
    CFBundleExecutable='TunerfensterWidget', CFBundleIdentifier=meta['CFBundleIdentifier'] + '.Guide',
    CFBundlePackageType='XPC!', NSExtension={'NSExtensionPointIdentifier':'com.apple.widgetkit-extension'})
(widget / 'Info.plist').write_bytes(plistlib.dumps(info))
for lang in meta['CFBundleLocalizations']:
    folder = widget / 'Resources' / (lang + '.lproj')
    folder.mkdir(exist_ok=True)
    table = (app / 'Contents/Resources' / folder.name / 'Localizable.strings').read_text()
    keys = ('"Now and next"', '"Shows the current programme and what follows."', '"Choose a channel in Tunerfenster settings."')
    (folder / 'Localizable.strings').write_text('\n'.join(line for line in table.splitlines() if line.startswith(keys)) + '\n')
PYMETA
