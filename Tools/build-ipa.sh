#!/bin/sh
# Builds a Folium .ipa with xcodebuild.
#
# Needs macOS with Xcode, the sibling Swift packages ../SharedDependencies and ../AntiqueKit, and all
# submodules checked out. See BUILDING.md.
#
# Usage:
#   Tools/build-ipa.sh                     unsigned build for sideloading
#   Tools/build-ipa.sh --team ABCDE12345 --method development
#   Tools/build-ipa.sh --dry-run           preflight only, builds nothing
set -eu

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
PROJECT="$REPO_ROOT/Folium.xcodeproj"
SCHEME=Folium
CONFIGURATION=Release
OUTPUT_DIR="$REPO_ROOT/build/ipa"
TEAM=""
METHOD=""
BUNDLE_ID=""
NETPLAY=0
SUBMODULES=1
DEPLOYMENT_TARGET=
XCODE_PATH=
DRY_RUN=0

usage() {
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
    cat <<'EOF'

Options:
  --configuration NAME   Debug or Release (default: Release)
  --output DIR           where the .ipa goes (default: build/ipa)
  --team ID              DEVELOPMENT_TEAM used for signing
  --method NAME          app-store, ad-hoc, development or enterprise (signing only)
  --bundle-id ID         override PRODUCT_BUNDLE_IDENTIFIER
  --deployment-target N  override IPHONEOS_DEPLOYMENT_TARGET (the cores need 16 or newer)
  --xcode PATH           developer dir to use, e.g. /Applications/Xcode_26.3.app
  --netplay              add the CYTRUS_NETPLAY compilation condition (needs the Cytrus patch)
  --no-submodules        do not run git submodule update
  --dry-run              run the preflight checks and print the commands, build nothing
  --help                 this message
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --configuration) CONFIGURATION=$2; shift 2 ;;
        --output) OUTPUT_DIR=$2; shift 2 ;;
        --team) TEAM=$2; shift 2 ;;
        --method) METHOD=$2; shift 2 ;;
        --bundle-id) BUNDLE_ID=$2; shift 2 ;;
        --deployment-target) DEPLOYMENT_TARGET=$2; shift 2 ;;
        --xcode) XCODE_PATH=$2; shift 2 ;;
        --netplay) NETPLAY=1; shift ;;
        --no-submodules) SUBMODULES=0; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        --help|-h) usage; exit 0 ;;
        *) printf 'Unknown option: %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done

info() { printf '  %s\n' "$*"; }
warn() { printf '  warning: %s\n' "$*" >&2; }
fail() { printf '\nerror: %s\n' "$*" >&2; exit 1; }

MISSING=0
require() {
    if eval "$2" >/dev/null 2>&1; then
        info "ok       $1"
    else
        printf '  missing  %s\n' "$1" >&2
        MISSING=$((MISSING + 1))
    fi
}

printf '\nFolium iOS build\n\npreflight\n'

if [ "$(uname -s)" = "Darwin" ]; then
    info "ok       macOS ($(uname -m))"
else
    printf '  missing  macOS (%s): xcodebuild only runs on Darwin\n' "$(uname -s)" >&2
    MISSING=$((MISSING + 1))
fi

require "xcodebuild" 'command -v xcodebuild'
require "zip" 'command -v zip'
require "../SharedDependencies (local Swift package)" "test -d '$REPO_ROOT/../SharedDependencies'"
require "../AntiqueKit (local Swift package)" "test -d '$REPO_ROOT/../AntiqueKit'"
require "Folium.xcodeproj" "test -d '$PROJECT'"

if [ "$SUBMODULES" -eq 1 ] && [ "$DRY_RUN" -eq 0 ]; then
    printf '\n  updating submodules\n'
    git -C "$REPO_ROOT" submodule update --init --recursive
fi

# externals/Ludara cannot be cloned: its repository is gone, and the project no longer links it
UNINITIALISED=$(git -C "$REPO_ROOT" submodule status 2>/dev/null | grep '^-' | grep -v 'externals/Ludara' || true)
if [ -n "$UNINITIALISED" ]; then
    printf '  missing  these submodules are not checked out (git submodule update --init --recursive):\n' >&2
    printf '%s\n' "$UNINITIALISED" | sed 's/^/           /' >&2
    MISSING=$((MISSING + 1))
else
    info "ok       submodules checked out"
fi
if git -C "$REPO_ROOT" submodule status 2>/dev/null | grep -q '^-.*externals/Ludara'; then
    info "ok       externals/Ludara is absent and no longer linked (its repository is gone)"
fi

EXTERNALS_MISSING=""
for project in \
    "externals/Cemu/build/CemuCore.xcodeproj" \
    "externals/Ludara/build/yuzu.xcodeproj" \
    "externals/PPSSPP/PPSSPPKit/build/PPSSPPKit.xcodeproj" \
    "externals/RPCS3/build/RPCS3-iOS.xcodeproj" \
    "externals/Vion/build/Vita3K.xcodeproj"
do
    if [ ! -d "$REPO_ROOT/$project" ]; then
        EXTERNALS_MISSING="$EXTERNALS_MISSING $project"
    fi
done
SUBPROJECTS=$( { grep -c 'wrapper.pb-project' "$PROJECT/project.pbxproj" 2>/dev/null || true; } | head -1)
[ -n "$SUBPROJECTS" ] || SUBPROJECTS=0
if [ "$SUBPROJECTS" -eq 0 ]; then
    info "ok       the project links no external sub-projects (Tools/subset-project.py has run)"
elif [ -n "$EXTERNALS_MISSING" ]; then
    warn "these sub-projects do not exist yet:$EXTERNALS_MISSING"
    warn "they are produced inside their submodules, the link step will fail without them"
else
    info "ok       external build projects"
fi

if [ "$NETPLAY" -eq 1 ]; then
    if grep -q "netplay_create_room" "$REPO_ROOT/Cytrus/System/include/cytrus/bridge.h" 2>/dev/null; then
        info "ok       Cytrus netplay patch applied"
    else
        printf '  missing  Cytrus netplay patch (git apply Tools/cytrus-netplay/netplay.patch in Cytrus/)\n' >&2
        MISSING=$((MISSING + 1))
    fi
fi

if [ "$MISSING" -gt 0 ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '\n%s requirement(s) missing, a build would fail. See BUILDING.md.\n' "$MISSING" >&2
        exit 1
    fi
    fail "$MISSING requirement(s) missing. See BUILDING.md."
fi

ARCHIVE="$OUTPUT_DIR/Folium.xcarchive"
EXPORT_DIR="$OUTPUT_DIR/export"

set -- \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination "generic/platform=iOS" \
    -archivePath "$ARCHIVE"

if [ -n "$TEAM" ]; then
    set -- "$@" DEVELOPMENT_TEAM="$TEAM"
fi

if [ -n "$BUNDLE_ID" ]; then
    set -- "$@" PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID"
fi

if [ -n "$DEPLOYMENT_TARGET" ]; then
    set -- "$@" IPHONEOS_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET"
fi

if [ "$NETPLAY" -eq 1 ]; then
    set -- "$@" "SWIFT_ACTIVE_COMPILATION_CONDITIONS=\$(inherited) CYTRUS_NETPLAY"
fi

if [ -z "$METHOD" ]; then
    # An unsigned archive is what sideloading tools expect
    set -- "$@" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
fi

printf '\narchive\n'
printf '  xcodebuild'
for argument in "$@"; do printf ' %s' "$argument"; done
printf ' archive\n'

if [ "$DRY_RUN" -eq 1 ]; then
    printf '\nDry run, nothing was built.\n\n'
    exit 0
fi

command -v xcodebuild >/dev/null 2>&1 || fail "xcodebuild not found, this script needs macOS with Xcode"

if [ -n "$XCODE_PATH" ]; then
    [ -d "$XCODE_PATH/Contents/Developer" ] || fail "no developer dir in $XCODE_PATH"
    export DEVELOPER_DIR="$XCODE_PATH/Contents/Developer"
    info "ok       using $XCODE_PATH ($(DEVELOPER_DIR="$DEVELOPER_DIR" xcodebuild -version | head -1))"
fi

mkdir -p "$OUTPUT_DIR"
rm -rf "$ARCHIVE" "$EXPORT_DIR"

xcodebuild "$@" archive

APP="$ARCHIVE/Products/Applications/Folium.app"
[ -d "$APP" ] || fail "no app in the archive, expected $APP"

if [ -z "$METHOD" ]; then
    printf '\npackage (unsigned)\n'

    STAGING="$OUTPUT_DIR/Payload"
    rm -rf "$STAGING" "$OUTPUT_DIR/Folium-unsigned.ipa"
    mkdir -p "$STAGING"
    cp -R "$APP" "$STAGING/Folium.app"
    ( cd "$OUTPUT_DIR" && zip -qry Folium-unsigned.ipa Payload )
    rm -rf "$STAGING"

    printf '  %s\n' "$OUTPUT_DIR/Folium-unsigned.ipa"
    printf '\nUnsigned: use AltStore, Sideloadly or Xcode to install it.\n\n'
    exit 0
fi

printf '\nexport (%s)\n' "$METHOD"

mkdir -p "$EXPORT_DIR"

EXPORT_OPTIONS="$OUTPUT_DIR/ExportOptions.plist"
cat > "$EXPORT_OPTIONS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>$METHOD</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>stripSwiftSymbols</key>
    <true/>
    <key>compileBitcode</key>
    <false/>
</dict>
</plist>
EOF

xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportOptionsPlist "$EXPORT_OPTIONS" \
    -exportPath "$EXPORT_DIR" \
    ${TEAM:+-allowProvisioningUpdates}

printf '\n'
ls -1 "$EXPORT_DIR"/*.ipa 2>/dev/null || fail "no ipa was exported, check the signing settings"
printf '\n'
