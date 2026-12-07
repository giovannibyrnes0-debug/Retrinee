#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
OUT=${OUT:-"$HERE/build/analysis"}
APP="$OUT/AutoMixAnalysisCheck.app"
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
mkdir -p "$APP"
xcrun --sdk iphonesimulator clang -target "$(uname -m)-apple-ios17.0-simulator" -isysroot "$SDK" \
    -fobjc-arc -g -O0 -Wall -Werror -Wno-deprecated-declarations -I"$SRC" \
    "$HERE/analysis-check.m" "$HERE/../scene.m" \
    "$SRC/Shared/AutoMix/RTAnalysisCache.m" "$SRC/Shared/AutoMix/SGAutoMixPixieExports.m" \
    "$SRC/Shared/AutoMix/RTTrackAnalyzer.m" \
    -framework UIKit -framework Foundation -lsqlite3 \
    -o "$APP/AutoMixAnalysisCheck"
python3 - "$APP" <<'PY'
import pathlib, plistlib, sys
app = pathlib.Path(sys.argv[1])
(app / "Info.plist").write_bytes(plistlib.dumps({
    "CFBundleExecutable": "AutoMixAnalysisCheck",
    "CFBundleIdentifier": "com.retrine.automixanalysischeck",
    "CFBundleName": "AutoMixAnalysisCheck",
    "CFBundleVersion": "1",
    "CFBundleShortVersionString": "1.0",
    "UILaunchScreen": {},
    "UIApplicationSceneManifest": {"UIApplicationSupportsMultipleScenes": False,
        "UISceneConfigurations": {"UIWindowSceneSessionRoleApplication": [
            {"UISceneConfigurationName": "Default", "UISceneDelegateClassName": "SGRHarnessScene"}]}}
}))
PY
echo "built $APP"
if [ "$#" -gt 0 ]; then
    UDID=$1
    xcrun simctl install "$UDID" "$APP"
    xcrun simctl launch --console "$UDID" com.retrine.automixanalysischeck
fi
