#!/bin/sh
# Builds and runs the GameLink unit tests on the Mac: the parts that need no
# UIKit or device (hold-Select timing, Siri Remote navigation, host actions
# parsing, the Top Shelf model: Steam library, ordering, cache, links; controller
# records: matching, names, player order; mouse mode rules; network path
# decisions; VPN profile import; stream sizes and default bitrate). The Xcode project
# has no test target, so this compiles an XCTest bundle with clang directly.
#
#   GameLinkTests/run-tests.sh
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${TMPDIR:-/tmp}/GameLinkTests"
DEV="$(xcode-select -p)"
FRAMEWORKS="$DEV/Platforms/MacOSX.platform/Developer/Library/Frameworks"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

rm -rf "$OUT"
mkdir -p "$OUT/GameLinkTests.xctest/Contents/MacOS"
cat > "$OUT/GameLinkTests.xctest/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>GameLinkTests</string>
<key>CFBundleIdentifier</key><string>com.gamelink.tests</string>
<key>CFBundlePackageType</key><string>BNDL</string>
</dict></plist>
PLIST

xcrun clang -fobjc-arc -bundle -isysroot "$SDK" \
    -F "$FRAMEWORKS" -framework XCTest -framework Foundation -framework Security -framework CoreGraphics -lxml2 \
    -Wl,-rpath,"$FRAMEWORKS" \
    -I "$ROOT/Limelight/Input" -I "$ROOT/Limelight/Network" -I "$ROOT/GameLink" \
    "$ROOT/Limelight/Input/SelectHoldTracker.m" \
    "$ROOT/Limelight/Input/RemoteNavTracker.m" \
    "$ROOT/GameLink/GLHostActions.m" \
    "$ROOT/GameLink/GLSteamLibrary.m" \
    "$ROOT/GameLink/GLTopShelfModel.m" \
    "$ROOT/GameLink/GLTopShelfLoader.m" \
    "$ROOT/Limelight/Input/GLControllerRegistry.m" \
    "$ROOT/Limelight/Input/GLMouseMode.m" \
    "$ROOT/Limelight/Network/GLNetworkPath.m" \
    "$ROOT/GameLink/GLVPNProfile.m" \
    "$ROOT/GameLink/GLResolution.m" \
    "$ROOT/GameLinkTests/SelectHoldTrackerTests.m" \
    "$ROOT/GameLinkTests/RemoteNavTrackerTests.m" \
    "$ROOT/GameLinkTests/GLHostActionsTests.m" \
    "$ROOT/GameLinkTests/GLTopShelfTests.m" \
    "$ROOT/GameLinkTests/GLControllerRegistryTests.m" \
    "$ROOT/GameLinkTests/GLMouseModeTests.m" \
    "$ROOT/GameLinkTests/GLNetworkPathTests.m" \
    "$ROOT/GameLinkTests/GLVPNProfileTests.m" \
    "$ROOT/GameLinkTests/GLResolutionTests.m" \
    -o "$OUT/GameLinkTests.xctest/Contents/MacOS/GameLinkTests"

xcrun xctest "$OUT/GameLinkTests.xctest"
