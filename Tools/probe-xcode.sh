#!/bin/sh
# Xcode packaging probe: reports everything a Folium iOS build depends on, without building.
#
# Runs on macOS (locally or on a CI runner) and degrades to a partial report elsewhere, so it is safe
# to run anywhere. Never fails the job unless --strict is passed and something required is missing.
#
# Usage:
#   Tools/probe-xcode.sh            report, exit 0
#   Tools/probe-xcode.sh --strict   report, exit 1 if a required piece is missing
#   Tools/probe-xcode.sh --no-project   skip the parts that need the repository
set -u

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
STRICT=0
SKIP_PROJECT=0

for argument in "$@"; do
    case "$argument" in
        --strict) STRICT=1 ;;
        --no-project) SKIP_PROJECT=1 ;;
        --help|-h) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) printf 'unknown option: %s\n' "$argument" >&2; exit 2 ;;
    esac
done

FAIL=0
WARN=0

section() { printf '\n== %s\n' "$*"; }
ok()      { printf '  [ok] %s\n' "$*"; }
warn()    { printf '  [!!] %s\n' "$*"; WARN=$((WARN + 1)); }
miss()    { printf '  [XX] %s\n' "$*"; FAIL=$((FAIL + 1)); }
line()    { printf '       %s\n' "$*"; }

# Runs a command, printing its first lines indented; reports status
probe() {
    label=$1
    shift
    output=$("$@" 2>&1)
    status=$?
    if [ "$status" -eq 0 ]; then
        ok "$label: $(printf '%s' "$output" | head -1)"
        printf '%s\n' "$output" | sed '1d' | head -12 | while IFS= read -r row; do line "$row"; done
    else
        warn "$label failed (exit $status)"
        printf '%s\n' "$output" | head -3 | while IFS= read -r row; do line "$row"; done
    fi
}

section "host"
line "$(uname -srm)"
if command -v sw_vers >/dev/null 2>&1; then
    probe "macOS" sw_vers -productVersion
else
    miss "not macOS: xcodebuild, codesign and the iOS SDK do not exist here"
fi
line "cpus $(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo unknown)"
line "disk $(df -h "$REPO_ROOT" 2>/dev/null | awk 'NR==2 {print $4" free of "$2}')"

section "toolchain"
for tool in xcodebuild xcrun swiftc clang codesign actool ibtool ditto zip plutil; do
    if command -v "$tool" >/dev/null 2>&1; then
        ok "$tool $(command -v "$tool")"
    else
        miss "$tool not found"
    fi
done

if command -v xcodebuild >/dev/null 2>&1; then
    probe "xcode-select" xcode-select -p
    probe "xcodebuild" xcodebuild -version
    probe "SDKs" xcodebuild -showsdks
    probe "swiftc" swiftc --version
    if xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then
        ok "Xcode first launch is complete (licence accepted, components installed)"
    else
        warn "Xcode first launch is not complete, run 'xcodebuild -runFirstLaunch'"
    fi
fi

section "signing"
if command -v security >/dev/null 2>&1; then
    identities=$(security find-identity -v -p codesigning 2>&1)
    count=$(printf '%s' "$identities" | grep -c '^ *[0-9]*)' || true)
    if [ "${count:-0}" -gt 0 ]; then
        ok "$count code signing identity/identities"
        printf '%s\n' "$identities" | grep '^ *[0-9]*)' | head -5 | while IFS= read -r row; do line "$row"; done
    else
        warn "no code signing identities: only an unsigned IPA can be produced here"
    fi
fi
profiles_dir="$HOME/Library/MobileDevice/Provisioning Profiles"
if [ -d "$profiles_dir" ]; then
    ok "$(find "$profiles_dir" -name '*.mobileprovision' | wc -l | tr -d ' ') provisioning profile(s)"
else
    warn "no provisioning profiles installed"
fi

section "repository"
if git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    ok "git $(git -C "$REPO_ROOT" rev-parse --short HEAD) on $(git -C "$REPO_ROOT" rev-parse --abbrev-ref HEAD)"
    uninitialised=$(git -C "$REPO_ROOT" submodule status 2>/dev/null | grep '^-' \
        | grep -vc 'externals/Ludara' || true)
    total=$(git -C "$REPO_ROOT" submodule status 2>/dev/null | wc -l | tr -d ' ')
    if [ "${uninitialised:-0}" -eq 0 ]; then
        ok "all $total submodules checked out"
    else
        miss "$uninitialised of $total submodules are not checked out (git submodule update --init --recursive)"
    fi
    dirty=$(git -C "$REPO_ROOT" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
    [ "$dirty" -eq 0 ] && ok "working tree clean" || warn "$dirty uncommitted change(s)"
else
    miss "not a git checkout"
fi

section "sibling Swift packages"
for package in SharedDependencies AntiqueKit; do
    path="$REPO_ROOT/../$package"
    if [ -d "$path" ]; then
        if [ -f "$path/Package.swift" ]; then
            ok "$package at $(cd "$path" && pwd) ($(grep -c dependencies "$path/Package.swift" 2>/dev/null || echo 0) dependency lines)"
        else
            miss "$package exists but has no Package.swift: $(cd "$path" && pwd)"
        fi
    else
        miss "$package missing, expected $(cd "$REPO_ROOT/.." && pwd)/$package"
    fi
done

section "prebuilt xcframeworks"
for framework in Dependencies/Boost/libboost_iostreams.xcframework \
                 Dependencies/FFmpeg/libavcodec.xcframework \
                 Dependencies/MoltenVK.xcframework \
                 Dependencies/SDL3.xcframework; do
    path="$REPO_ROOT/$framework"
    if [ -d "$path/ios-arm64" ]; then
        slice=$(find "$path/ios-arm64" -maxdepth 3 -name "*.framework" -o -maxdepth 3 -name "*.a" 2>/dev/null | head -1)
        ok "$framework ($( [ -n "$slice" ] && echo "$slice" | sed "s|$path/||" || echo 'ios-arm64 present'))"
    elif [ -d "$path" ]; then
        miss "$framework has no ios-arm64 slice"
    else
        miss "$framework missing"
    fi
done

section "external projects (generated per fork, not committed)"
for project in externals/Cemu/build/CemuCore.xcodeproj \
               externals/Ludara/build/yuzu.xcodeproj \
               externals/PPSSPP/PPSSPPKit/build/PPSSPPKit.xcodeproj \
               externals/RPCS3/build/RPCS3-iOS.xcodeproj \
               externals/Vion/build/Vita3K.xcodeproj; do
    if [ -d "$REPO_ROOT/$project" ]; then
        ok "$project"
    elif grep -q 'wrapper.pb-project' "$REPO_ROOT/Folium.xcodeproj/project.pbxproj" 2>/dev/null; then
        miss "$project not generated"
    else
        ok "$project not needed, the project links no sub-projects"
    fi
done

if [ "$SKIP_PROJECT" -eq 0 ] && [ -d "$REPO_ROOT/Folium.xcodeproj" ]; then
    section "project"
    if command -v xcodebuild >/dev/null 2>&1; then
        if list=$(xcodebuild -list -project "$REPO_ROOT/Folium.xcodeproj" 2>&1); then
            targets=$(printf '%s' "$list" | sed -n '/Targets:/,/^$/p' | sed '1d' | wc -l | tr -d ' ')
            schemes=$(printf '%s' "$list" | sed -n '/Schemes:/,/^$/p' | sed '1d' | wc -l | tr -d ' ')
            ok "$targets targets, $schemes schemes"
            printf '%s' "$list" | sed -n '/Schemes:/,/^$/p' | sed '1d' | head -8 | while IFS= read -r row; do line "scheme $row"; done
        else
            miss "xcodebuild -list failed"
            printf '%s\n' "$list" | head -8 | while IFS= read -r row; do line "$row"; done
        fi
    else
        warn "skipped, no xcodebuild"
    fi
    if [ -n "$(find "$REPO_ROOT/Folium.xcodeproj" -name 'Package.resolved' 2>/dev/null)" ]; then
        ok "packages were resolved at least once (Package.resolved committed)"
    else
        warn "no Package.resolved: the runner resolves the two local packages and their dependencies from scratch"
    fi
fi

section "summary"
line "$FAIL missing, $WARN warning(s)"
if [ "$FAIL" -eq 0 ]; then
    line "environment looks able to build an IPA"
    exit 0
fi
line "an IPA cannot be built until the missing pieces above exist"
if [ "$STRICT" -eq 1 ]; then
    exit 1
fi
exit 0
