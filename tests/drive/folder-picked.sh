#!/bin/bash
# Feature check: picking a folder builds its projects right away and drops them into the list once,
# and one with more than three new projects asks which to watch before building any
# (dev/features/settings.md). Runs the real popup, scheduler and build runner with a home, projects and
# defaults of their own, against a stand-in `xcrun` with an unlocked phone.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
app="$tmp/FolderPicked.app/Contents"   # notifications need a bundle around the binary
mkdir -p "$tmp/home" "$tmp/bin" "$app/MacOS"
plutil -create xml1 "$app/Info.plist"
plutil -insert CFBundleIdentifier -string "com.example.resign-folder-picked-drive" "$app/Info.plist"
plutil -insert CFBundleExecutable -string folder-picked "$app/Info.plist"

cat > "$tmp/bin/xcrun" <<'EOF'
#!/bin/bash
# The answers below are shaped like devicectl's, read from a real iPhone (iOS 27, Xcode 27.1).
case "$*" in
    *"list devices"*) echo '{"result":{"devices":[{"identifier":"FAKE","hardwareProperties":{"platform":"iOS"},"deviceProperties":{"name":"Test iPhone"}}]}}' ;;
    *"info lockState"*) echo "{\"result\":{\"deviceIdentifier\":\"FAKE\",\"passcodeRequired\":false,\"unlockedSinceBoot\":true}}" ;;
    *"info details"*) echo '{"result":{"deviceProperties":{"osVersionNumber":"26.0"}}}' ;;
    *"install app"*) echo "App installed:" ;;
    *show-sdk-version*) echo 27.0 ;;
esac
EOF
for path in scan/One scan/Two scan/Three many/A many/B many/C many/D many/E; do
    name=$(basename "$path")
    mkdir -p "$tmp/$path/$name.xcodeproj"
    echo 'SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 17.0; TARGETED_DEVICE_FAMILY = "1";' > "$tmp/$path/$name.xcodeproj/project.pbxproj"
    cat > "$tmp/$path/build.sh" <<EOF
#!/bin/bash
cd "\$(dirname "\$0")"; mkdir -p build/$name.app; touch build/$name.app/embedded.mobileprovision
echo "→ Installing to device FAKE"
xcrun devicectl device install app --device FAKE build/$name.app 2>&1
EOF
    chmod +x "$tmp/$path/build.sh"
done
chmod +x "$tmp/bin/xcrun"

# shellcheck disable=SC2046
if ! swiftc -target arm64-apple-macos14 -o "$app/MacOS/folder-picked" tests/drive/folder-picked/main.swift \
    $(find Sources -name '*.swift' ! -name ReSignApp.swift) 2> "$tmp/err"; then
    echo "✗ folder-picked: the harness didn't compile. Update tests/drive/folder-picked/main.swift to match what changed:"
    grep "error:" "$tmp/err" | sed 's/^/    /' | head -20
    exit 1
fi
PATH="$tmp/bin:$PATH" CFFIXED_USER_HOME="$tmp/home" "$app/MacOS/folder-picked" "$tmp"
