#!/bin/bash
# Build ReSign.app and launch it for fast iteration.
#
# Usage:
#   ./build.sh                 # Release build, install to /Applications, relaunch (default)
#   ./build.sh --fast          # fast: Debug build, run from ./build (quick iteration)
#   ./build.sh check           # run the checks in tests/ (no build)
#   ./build.sh check --drives  # the checks, then every drive in tests/drive/
#   ./build.sh drive [name]    # run every feature check in tests/drive/, or one
#   ./build.sh -v              # verbose xcodebuild output
#   ./build.sh -h              # show this help

set -euo pipefail

# The pre-commit hook stamps the docs a commit changes (dev/hooks/stamp-docs.mjs).
git -C "$(dirname "$0")" rev-parse --git-dir >/dev/null 2>&1 && git -C "$(dirname "$0")" config core.hooksPath dev/hooks || true

APP_NAME=ReSign
MODE=install   # install | fast | noinstall | check | drive
DRIVE_NAME=""
DRIVES=0   # check runs the drives only with --drives
VERBOSE=0
# Self-built apps live separately from App Store / internet downloads.
INSTALL_DIR="/Applications/_vibe_coded"

for arg in "$@"; do
    # The word after `drive` is the feature to drive, not a flag.
    if [ "$MODE" = "drive" ] && [ -z "$DRIVE_NAME" ] && [ "${arg#-}" = "$arg" ]; then
        DRIVE_NAME="$arg"
        continue
    fi
    case "$arg" in
        --fast|--dev)        MODE=fast ;;
        --install)           MODE=install ;;  # kept for back-compat; now the default
        -n|--no-install)     MODE=noinstall ;;
        check)               MODE=check ;;
        drive)               MODE=drive ;;
        --drives)            DRIVES=1 ;;
        -v|--verbose)        VERBOSE=1 ;;
        -h|--help)
            cat <<'EOF'
Build ReSign.app and launch it.

Usage:
  ./build.sh                 Release build, install to /Applications, relaunch (default)
  ./build.sh --fast          fast: Debug build, run from ./build (quick iteration)
  ./build.sh --no-install    Release build, stage into ./build, no install/launch (for release.sh)
  ./build.sh check           run the checks in tests/ (no build)
  ./build.sh check --drives  the checks, then every drive in tests/drive/
  ./build.sh drive [name]    run every feature check in tests/drive/, or one
  ./build.sh -v              verbose xcodebuild output
  ./build.sh -h              show this help
EOF
            exit 0
            ;;
        *)
            echo "error: unknown flag '$arg'. Run '$0 --help' for usage."
            exit 1
            ;;
    esac
done

cd "$(dirname "$0")"

# Every feature check in tests/drive/, or the one named. A name with no script is an
# error, so a typo can't pass by running nothing.
drive() {
    local name="$1" failed=0 ran=0
    if [ -n "$name" ]; then
        if [ ! -f "tests/drive/$name.sh" ]; then
            echo "error: no drive named \"$name\": there's no tests/drive/$name.sh. Fix the name, or write that check."
            local there
            there=$(ls tests/drive 2>/dev/null | sed -n 's/\.sh$//p' | tr '\n' ' ' || true)
            echo "       The ones there: ${there:-none yet}"
            return 1
        fi
        "tests/drive/$name.sh"
        return $?
    fi
    for d in tests/drive/*.sh; do
        [ -f "$d" ] || continue
        ran=1
        "$d" || failed=1
    done
    [ "$ran" = 1 ] || echo "No drives yet: tests/drive/ has no checks. dev/features/README.md lists what isn't covered."
    return $failed
}

if [ "$MODE" = "drive" ]; then
    drive "$DRIVE_NAME"
    exit $?
fi

if [ "$MODE" = "check" ]; then
    failed=0
    for check in tests/*.sh; do
        "$check" || failed=1
    done
    if [ "$DRIVES" = 1 ]; then
        drive "" || failed=1
    else
        echo "The drives didn't run: ./build.sh check --drives runs them."
    fi
    exit $failed
fi

# 0. Signing config. The .xcodeproj reads DEVELOPMENT_TEAM from Config.xcconfig,
#    which is gitignored (per-machine). On a fresh clone it won't exist yet.
if [ ! -f "Config.xcconfig" ]; then
    echo "error: Config.xcconfig not found. Copy the template and set your Apple Team ID:"
    echo "         cp Config.xcconfig.example Config.xcconfig"
    echo "       then edit Config.xcconfig and set DEVELOPMENT_TEAM (Xcode → Settings →"
    echo "       Accounts → your team). A free Apple ID works. Then re-run ./build.sh."
    exit 1
fi

# 1. Regenerate project (only if project.yml exists — ReSign may not use xcodegen)
if [ -f "project.yml" ]; then
    if ! command -v xcodegen >/dev/null 2>&1; then
        echo "error: xcodegen not installed. Install with: brew install xcodegen"
        exit 1
    fi
    echo "→ xcodegen generate"
    xcodegen generate --quiet
fi

# 2. Build
if [ "$MODE" = "fast" ]; then
    CONFIG=Debug
    # Persistent derived data for incremental builds — do NOT clean.
    DERIVED_DATA="$PWD/build/DerivedData"
    mkdir -p "$DERIVED_DATA"
    CLEAN_ARGS=()
else
    CONFIG=Release
    # Ephemeral for install — clean room.
    DERIVED_DATA=$(mktemp -d)
    trap 'rm -rf "$DERIVED_DATA"' EXIT
    CLEAN_ARGS=(clean)
fi

echo "→ xcodebuild ($APP_NAME, $CONFIG)"
XCB_ARGS=(
    -project "$APP_NAME.xcodeproj"
    -scheme "$APP_NAME"
    -configuration "$CONFIG"
    -destination 'generic/platform=macOS'
    -derivedDataPath "$DERIVED_DATA"
    -allowProvisioningUpdates
    ${CLEAN_ARGS[@]+"${CLEAN_ARGS[@]}"}
    build
)

# Judged by xcodebuild's status, not the filter's: a failed build that went on
# would find the .app an earlier build left in $DERIVED_DATA and run that. Each
# `|| BUILD_STATUS=` keeps set -e from ending the script before the message below;
# pipefail makes the pipeline fail when xcodebuild does, whatever grep matched.
set -o pipefail
BUILD_STATUS=0
if [ "$VERBOSE" = "1" ]; then
    xcodebuild "${XCB_ARGS[@]}" || BUILD_STATUS=$?
elif command -v xcbeautify >/dev/null 2>&1; then
    xcodebuild "${XCB_ARGS[@]}" | xcbeautify || BUILD_STATUS=${PIPESTATUS[0]}
else
    xcodebuild "${XCB_ARGS[@]}" 2>&1 \
        | grep -E "(error|warning): |\*\* BUILD (SUCCEEDED|FAILED) \*\*" \
        || BUILD_STATUS=${PIPESTATUS[0]}
fi
if [ "$BUILD_STATUS" -ne 0 ]; then
    echo "error: the build failed; its errors are above. Re-run with -v for the full"
    echo "       xcodebuild output, fix the first error, then run ./build.sh again."
    exit 1
fi

APP_PATH="$DERIVED_DATA/Build/Products/$CONFIG/$APP_NAME.app"
if [ ! -d "$APP_PATH" ]; then
    echo "error: .app not found at $APP_PATH. Re-run with -v to see full xcodebuild output."
    exit 1
fi

# 3. Launch
if [ "$MODE" = "fast" ]; then
    # Kill only the previously-launched-from-build instance. Leave any
    # /Applications/ReSign.app or Xcode-debugged copy alone.
    BUILD_PATTERN="$PWD/build/DerivedData/.*$APP_NAME.app/Contents/MacOS/$APP_NAME"
    if pgrep -f "$BUILD_PATTERN" >/dev/null; then
        echo "→ Stopping previous ./build instance"
        pkill -f "$BUILD_PATTERN" 2>/dev/null || true
        # Wait up to 3s for graceful exit
        for _ in 1 2 3 4 5 6; do
            pgrep -f "$BUILD_PATTERN" >/dev/null || break
            sleep 0.5
        done
        # Force-kill any stragglers
        if pgrep -f "$BUILD_PATTERN" >/dev/null; then
            pkill -9 -f "$BUILD_PATTERN" 2>/dev/null || true
        fi
        # Poll until the process is truly gone — avoids LaunchServices -600
        # ("app still registered") on the subsequent `open`.
        for _ in 1 2 3 4 5 6 7 8; do
            pgrep -f "$BUILD_PATTERN" >/dev/null || break
            sleep 0.25
        done
        # Small extra beat for LaunchServices to deregister the old bundle.
        sleep 0.5
    fi

    echo "→ Launching $APP_PATH"
    open "$APP_PATH"
    echo "✓ $APP_NAME running from ./build. Check the menu bar."
else
    # Install / no-install mode: stage the fresh build into ./build first.
    OUT_DIR="build"
    mkdir -p "$OUT_DIR"
    rm -rf "$OUT_DIR/$APP_NAME.app"
    mv "$APP_PATH" "$OUT_DIR/"
    # xcodebuild registers the app at this temporary path, and the record outlives the folder.
    # macOS could then look for ReSign's icon in a copy that's gone.
    LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    # By its real path: mktemp gives /var/…, macOS records /private/var/…, and -u matches the text.
    "$LSREGISTER" -u "$(cd "$DERIVED_DATA" && pwd -P)${APP_PATH#"$DERIVED_DATA"}" 2>/dev/null || true
    echo "✓ Staged: $OUT_DIR/$APP_NAME.app"

    # no-install: stop here with the artifact staged (used by release.sh).
    if [ "$MODE" = "noinstall" ]; then
        exit 0
    fi

    echo "→ Stopping any running $APP_NAME..."
    osascript -e "tell application \"$APP_NAME\" to quit" 2>/dev/null || true

    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -f "$APP_NAME.app/Contents/MacOS/$APP_NAME" >/dev/null || break
        sleep 0.5
    done

    if pgrep -f "$APP_NAME.app/Contents/MacOS/$APP_NAME" >/dev/null; then
        echo "  (forcing quit — app did not respond to AppleScript)"
        pkill -f "$APP_NAME.app/Contents/MacOS/$APP_NAME" 2>/dev/null || true
        sleep 0.5
    fi

    if pgrep -f "$APP_NAME.app/Contents/MacOS/$APP_NAME" >/dev/null; then
        pkill -9 -f "$APP_NAME.app/Contents/MacOS/$APP_NAME" 2>/dev/null || true
        sleep 0.3
    fi

    if pgrep -f "$APP_NAME.app/Contents/MacOS/$APP_NAME" >/dev/null; then
        if pgrep -f "$APP_NAME.app/Contents/MacOS/$APP_NAME" | xargs -I{} ps -p {} -o stat= 2>/dev/null | grep -q X; then
            echo "error: $APP_NAME is being held by Xcode's debugger (status 'X'). Switch to Xcode and hit Product → Stop (⌘.) or quit Xcode, then re-run ./build.sh --install."
        else
            echo "error: $APP_NAME survived SIGTERM + SIGKILL. Run 'pgrep -fl $APP_NAME' to inspect, then kill manually."
        fi
        exit 1
    fi

    echo "→ Installing to $INSTALL_DIR/$APP_NAME.app"
    mkdir -p "$INSTALL_DIR"
    rm -rf "$INSTALL_DIR/$APP_NAME.app"
    # Moved, not copied: a second copy shows up in Spotlight, and Launch Services can
    # bind the app to it.
    mv "$OUT_DIR/$APP_NAME.app" "$INSTALL_DIR/"

    echo "→ Launching..."
    open "$INSTALL_DIR/$APP_NAME.app"
    echo "✓ $APP_NAME running from $INSTALL_DIR. Check the menu bar."
fi
