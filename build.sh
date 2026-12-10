#!/bin/zsh
set -eu
cd "${0:A:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/build/module-cache"
swift build -c release --disable-sandbox --scratch-path build/swift --cache-path build/cache --manifest-cache local -debug-info-format none
mkdir -p build/SergeoStat.app/Contents/MacOS build/SergeoStat.app/Contents/Resources
cp icon/AppIcon.icns build/SergeoStat.app/Contents/Resources/AppIcon.icns
cp sounds/Notification.mp3 build/SergeoStat.app/Contents/Resources/Notification.mp3
cp build/swift/release/SergeoStat build/SergeoStat.app/Contents/MacOS/SergeoStat
cat > build/SergeoStat.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SergeoStat</string>
<key>CFBundleIdentifier</key><string>io.github.sergeokuznec.sergeostat</string>
<key>CFBundleName</key><string>SergeoStat</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleVersion</key><string>50</string>
<key>CFBundleShortVersionString</key><string>3.0.16</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
xattr -cr build/SergeoStat.app
# One certificate for every release: macOS then knows an update as the same app and keeps the permissions given
# to it. Without that certificate in the keychain, as on anyone else's Mac, the build is signed ad hoc.
identity='SergeoStat Release'
security find-identity -p codesigning | grep -qF "\"$identity\"" || identity=-
codesign --force --sign "$identity" build/SergeoStat.app
if [[ "${1:-}" == install ]]; then
  mkdir -p "$HOME/Applications"
  ditto build/SergeoStat.app "$HOME/Applications/SergeoStat.app"
  open "$HOME/Applications/SergeoStat.app"
elif [[ -n "${1:-}" ]]; then
  print -u2 'Usage: ./build.sh [install]'
  exit 2
fi
