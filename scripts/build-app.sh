#!/bin/bash
# Lefordítja az appot, és dist/nCore.app néven összecsomagolja.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP=dist/nCore.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
[ -f Resources/AppIcon.icns ] || swift scripts/make-icon.swift Resources/AppIcon.icns
cp Resources/AppIcon.icns Resources/tmdb-logo.svg "$APP/Contents/Resources/"
cp .build/release/nCoreApp "$APP/Contents/MacOS/nCore"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>nCore</string>
<key>CFBundleExecutable</key><string>nCore</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>local.ncore.mac</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.9.1</string>
<key>CFBundleVersion</key><string>15</string>
<key>CFBundleDevelopmentRegion</key><string>hu</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<!-- http csak külső képekhez kell, ezek kiszolgálói előre nem ismertek. A többi kérést a kód is https-re korlátozza. -->
<key>NSAppTransportSecurity</key><dict>
<key>NSAllowsArbitraryLoads</key><true/>
<key>NSExceptionDomains</key><dict>
<key>ncore.pro</key><dict><key>NSIncludesSubdomains</key><true/><key>NSExceptionAllowsInsecureHTTPLoads</key><false/></dict>
<key>themoviedb.org</key><dict><key>NSIncludesSubdomains</key><true/><key>NSExceptionAllowsInsecureHTTPLoads</key><false/></dict>
<key>tmdb.org</key><dict><key>NSIncludesSubdomains</key><true/><key>NSExceptionAllowsInsecureHTTPLoads</key><false/></dict>
<key>imdbws.com</key><dict><key>NSIncludesSubdomains</key><true/><key>NSExceptionAllowsInsecureHTTPLoads</key><false/></dict>
</dict></dict>
</dict></plist>
P
codesign --force --sign - "$APP"
echo "Kész: $PWD/$APP"
