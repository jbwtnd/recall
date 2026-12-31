#!/bin/bash
set -eu
cd "$(dirname "$0")"
cargo build --release
dir="../Recall.app/Contents"
mkdir -p "$dir/MacOS" "$dir/Resources"
cp target/release/recall "$dir/MacOS/recall-mcp"
cat >"$dir/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.recallvoice.desktop</string>
<key>CFBundleName</key><string>Recall</string>
<key>CFBundleExecutable</key><string>Recall</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSMicrophoneUsageDescription</key><string>Transcribe nearby speech on this Mac. Only text and timestamps are saved.</string>
</dict></plist>
PLIST
swiftc -target arm64-apple-macos26.0 -swift-version 5 -parse-as-library -O Recall.swift -o "$dir/MacOS/Recall"
xattr -d com.apple.FinderInfo ../Recall.app 2>/dev/null || true
codesign --force --deep --sign - ../Recall.app
