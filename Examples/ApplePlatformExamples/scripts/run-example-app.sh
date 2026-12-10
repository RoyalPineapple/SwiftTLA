#!/bin/bash
# Builds one windowed example and opens it as a macOS app bundle.
#
#   scripts/run-example-app.sh <product> [--release] [--no-open]
#   scripts/run-example-app.sh --list
#
# The bundle is <SwiftPM bin path>/Apps/<Display Name>.app, inside this package's
# build directory. The script writes nothing outside that directory.
set -euo pipefail

readonly bundle_id_prefix="io.github.royalpineapple.swifttla.examples"
readonly bundle_version="1.0"

package_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
readonly package_dir

# product | kind | display name | bundle id suffix | directory in Resources/ with the usage descriptions
readonly products="\
sort-visualizer|app|SwiftTLA Sort Visualizer|sort-visualizer|
sorted-merge-example|app|SwiftTLA Sorted Merge|sorted-merge|
bluetooth-example|app|SwiftTLA Bluetooth Browser|bluetooth-browser|Bluetooth
av-pipeline-example|app|SwiftTLA Camera|camera|AVPipeline
bluetooth-cli|cli|||"

usage() {
    cat <<USAGE
usage: scripts/run-example-app.sh <product> [--release] [--no-open]
       scripts/run-example-app.sh --list

  --release   build the release configuration (default: debug)
  --no-open   build and sign the bundle, but do not launch it
  --list      list the products and say which ones this script bundles
USAGE
}

list_products() {
    local product kind name suffix resources
    while IFS='|' read -r product kind name suffix resources; do
        if [ "$kind" = "app" ]; then
            printf '%-22s app   "%s.app"  %s.%s\n' "$product" "$name" "$bundle_id_prefix" "$suffix"
        else
            printf '%-22s tool  not bundled; run it with: swift run %s\n' "$product" "$product"
        fi
    done <<<"$products"
}

fail() {
    printf 'run-example-app: %s\n' "$1" >&2
    exit 1
}

product=""
configuration="debug"
launch="yes"
for argument in "$@"; do
    case "$argument" in
        --list) list_products; exit 0 ;;
        -h|--help) usage; exit 0 ;;
        --release) configuration="release" ;;
        --no-open) launch="no" ;;
        -*) usage >&2; fail "unknown option: $argument" ;;
        *)
            [ -z "$product" ] || { usage >&2; fail "give one product, got '$product' and '$argument'"; }
            product="$argument"
            ;;
    esac
done
[ -n "$product" ] || { usage >&2; exit 2; }

kind="" display_name="" id_suffix="" resources=""
while IFS='|' read -r row_product row_kind row_name row_suffix row_resources; do
    if [ "$row_product" = "$product" ]; then
        kind="$row_kind" display_name="$row_name" id_suffix="$row_suffix" resources="$row_resources"
    fi
done <<<"$products"

if [ -z "$kind" ]; then
    printf 'run-example-app: unknown product: %s\nThe products are:\n' "$product" >&2
    list_products >&2
    exit 1
fi
if [ "$kind" != "app" ]; then
    fail "$product is a command-line tool and is not bundled. Run it from $package_dir with: swift run $product"
fi
[ "$(uname -s)" = "Darwin" ] || fail "an app bundle needs macOS; this host is $(uname -s)"

cd "$package_dir"

# The bundle's minimum system version is the package's platform, read from the manifest.
minimum_system="$(sed -n 's/.*\.macOS(\.v\([0-9][0-9]*\)).*/\1/p' Package.swift | head -n 1)"
[ -n "$minimum_system" ] || fail "cannot read the macOS platform version from $package_dir/Package.swift"

usage_descriptions=""
if [ -n "$resources" ]; then
    # Relative to the package directory, so the PlistBuddy command below holds no space.
    usage_descriptions="Resources/$resources/Info.plist"
    [ -f "$usage_descriptions" ] || fail "missing usage descriptions: $package_dir/$usage_descriptions"
fi

swift build -j 4 --configuration "$configuration" --product "$product"
bin_path="$(swift build --configuration "$configuration" --show-bin-path)"
executable="$bin_path/$product"
[ -x "$executable" ] || fail "the build did not produce $executable"

app="$bin_path/Apps/$display_name.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$executable" "$app/Contents/MacOS/$product"

info_plist="$app/Contents/Info.plist"
cat >"$info_plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>$bundle_id_prefix.$id_suffix</string>
	<key>CFBundleName</key>
	<string>$display_name</string>
	<key>CFBundleDisplayName</key>
	<string>$display_name</string>
	<key>CFBundleExecutable</key>
	<string>$product</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleShortVersionString</key>
	<string>$bundle_version</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>$minimum_system.0</string>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
	<key>NSHighResolutionCapable</key>
	<true/>
</dict>
</plist>
PLIST

# The usage descriptions have one source: the plist that Package.swift also embeds in the bare executable.
if [ -n "$usage_descriptions" ]; then
    /usr/libexec/PlistBuddy -c "Merge $usage_descriptions" "$info_plist" >/dev/null
fi
plutil -lint "$info_plist" >/dev/null || fail "the generated Info.plist is not valid: $info_plist"

# An ad-hoc signature gives the bundle a code identity, so a permission prompt names the app.
codesign --force --sign - --deep "$app"

printf 'Built %s\n' "$app"
if [ "$launch" = "yes" ]; then
    open "$app"
fi
