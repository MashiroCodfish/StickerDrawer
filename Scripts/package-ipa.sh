#!/bin/bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 || "$1" != *.ipa || ( $# == 2 && "$2" != --embed-telegram-api ) ]]; then
    echo "Usage: $0 output.ipa [--embed-telegram-api]" >&2
    exit 2
fi
output="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
cd "$(dirname "$0")/.."
work=$(mktemp -d -t sticker-ipa)
trap 'rm -rf "$work"' EXIT

# Keep local signing overrides and developer credentials out of public builds by default.
host=$(awk '$1 == "HOST_BUNDLE_IDENTIFIER" {print $3}' Config/Base.xcconfig)
options=(CODE_SIGNING_ALLOWED=NO DEVELOPMENT_TEAM= HOST_BUNDLE_IDENTIFIER="$host")
if [[ $# == 1 ]]; then
    options+=(TELEGRAM_API_ID=0 TELEGRAM_API_HASH=)
else
    echo "The Telegram API ID and hash will be readable by anyone who receives this IPA."
fi
if [[ -n "${SOURCE_PACKAGES_DIR:-}" ]]; then
    options+=(-clonedSourcePackagesDirPath "$SOURCE_PACKAGES_DIR")
fi
xcodebuild -quiet -project TGStickerKeyboard.xcodeproj -scheme StickerDrag \
    -configuration Release -destination 'generic/platform=iOS' \
    -derivedDataPath "$work/Derived" -onlyUsePackageVersionsFromResolvedFile \
    LD_GENERATE_MAP_FILE=YES "${options[@]}" build

# TDLibFramework also contains older OpenSSL objects. Check which archive the linker used.
map=$(find "$work/Derived/Build/Intermediates.noindex" -name StickerDrag-LinkMap-normal-arm64.txt)
if ! grep -q 'libOpenSSL.a(libcrypto-' "$map" || grep -Eq 'TDLibFramework\(lib(crypto|ssl|common|default)-' "$map"; then
    echo "Unexpected OpenSSL link order. Check the StickerDrag target's linked libraries." >&2
    exit 1
fi

app="$work/Payload/StickerDrag.app"
keyboard="$app/PlugIns/StickerKeyboard.appex"
mkdir "$work/Payload"
ditto --noextattr --noqtn --norsrc "$work/Derived/Build/Products/Release-iphoneos/StickerDrag.app" "$app"
python3 - "$app" "$keyboard" "$host" "$#" "$work/groups.plist" <<'PY'
import pathlib, plistlib, re, sys
app, keyboard, host, argc, groups = sys.argv[1:]
def info(bundle):
    return plistlib.loads((pathlib.Path(bundle) / "Info.plist").read_bytes())
main, extension = info(app), info(keyboard)
for bundle, identifier in [(main, host), (extension, host + ".keyboard")]:
    if bundle["CFBundleIdentifier"] != identifier or bundle["AppGroupID"] != "group." + host:
        sys.exit("Unexpected Bundle ID or App Group")
api_id, api_hash = main["TelegramAPIID"], main["TelegramAPIHash"]
if argc == "2":
    if not (api_id.isdecimal() and 0 < int(api_id) <= 2147483647 and re.fullmatch(r"[0-9a-fA-F]{32}", api_hash)):
        sys.exit("Check the Telegram credentials in Config/Local.xcconfig")
elif (api_id, api_hash) != ("0", ""):
    sys.exit("Unexpected Telegram credentials")
entitlements = pathlib.Path("Shared/StickerGroup.entitlements").read_text()
pathlib.Path(groups).write_text(entitlements.replace("$(APP_GROUP_ID)", main["AppGroupID"]))
PY

# A normal xcodebuild build keeps local symbol names and the absolute build paths.
xcrun strip -S -x "$app/StickerDrag"
xcrun strip -S -x "$keyboard/StickerKeyboard"

# Preserve the App Group for sideloading tools. A device still requires its own valid signature.
for framework in "$app"/Frameworks/*.framework; do
    codesign --force --sign - --timestamp=none "$framework"
done
for bundle in "$keyboard" "$app"; do
    codesign --force --sign - --timestamp=none --entitlements "$work/groups.plist" \
        --generate-entitlement-der "$bundle"
done
codesign --verify --deep --strict "$app"
cd "$work"
COPYFILE_DISABLE=1 /usr/bin/zip -qry -X StickerDrawer.ipa Payload
mv StickerDrawer.ipa "$output"
echo "$output"
