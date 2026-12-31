#!/bin/bash
# Feature check: a build refused because the iPhone is locked waits, then runs by itself after the unlock
# (dev/features/build-errors.md). Runs the real scheduler and build runner with a home, project and
# defaults of their own, against a stand-in `xcrun` whose phone is locked until the drive unlocks it.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export FAKE_PHONE="$tmp/phone"
app="$tmp/LockedPhone.app/Contents"   # notifications need a bundle around the binary
mkdir -p "$tmp/home" "$tmp/bin" "$tmp/scan/Demo/Demo.xcodeproj" "$FAKE_PHONE" "$app/MacOS"
plutil -create xml1 "$app/Info.plist"
plutil -insert CFBundleIdentifier -string "com.example.resign-locked-phone-drive" "$app/Info.plist"
plutil -insert CFBundleExecutable -string locked-phone "$app/Info.plist"
echo 'SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 17.0; TARGETED_DEVICE_FAMILY = "1";' > "$tmp/scan/Demo/Demo.xcodeproj/project.pbxproj"

cat > "$tmp/bin/xcrun" <<'EOF'
#!/bin/bash
# The answers below are shaped like devicectl's, read from a real iPhone (iOS 27, Xcode 27.1).
locked=true; [ -e "$FAKE_PHONE/unlocked" ] && locked=false
case "$*" in
    *"list devices"*) echo '{"result":{"devices":[{"identifier":"FAKE","hardwareProperties":{"platform":"iOS"},"deviceProperties":{"name":"Test iPhone"}}]}}' ;;
    *"info lockState"*) echo x >> "$FAKE_PHONE/asked"; echo "{\"result\":{\"deviceIdentifier\":\"FAKE\",\"passcodeRequired\":$locked,\"unlockedSinceBoot\":true}}" ;;
    *"info details"*) echo '{"result":{"deviceProperties":{"osVersionNumber":"26.0"}}}' ;;
    *"install app"*) echo x >> "$FAKE_PHONE/installs"
        if $locked; then echo "ERROR: The device is locked. (DeviceLocked)" >&2; exit 1; fi; echo "App installed:" ;;
    *show-sdk-version*) echo 27.0 ;;
esac
EOF
cat > "$tmp/scan/Demo/build.sh" <<'EOF'
#!/bin/bash
cd "$(dirname "$0")"; mkdir -p build/Demo.app; touch build/Demo.app/embedded.mobileprovision
echo "→ Installing to device FAKE"
xcrun devicectl device install app --device FAKE build/Demo.app 2>&1
EOF
chmod +x "$tmp/bin/xcrun" "$tmp/scan/Demo/build.sh"

# shellcheck disable=SC2046
if ! swiftc -target arm64-apple-macos14 -o "$app/MacOS/locked-phone" tests/drive/locked-phone/main.swift \
    $(find Sources -name '*.swift' ! -name ReSignApp.swift) 2> "$tmp/err"; then
    echo "✗ locked-phone: the harness didn't compile. Update tests/drive/locked-phone/main.swift to match what changed:"
    grep "error:" "$tmp/err" | sed 's/^/    /' | head -20
    exit 1
fi
PATH="$tmp/bin:$PATH" CFFIXED_USER_HOME="$tmp/home" "$app/MacOS/locked-phone" "$tmp"
