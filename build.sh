#!/bin/bash
# 用法：./build.sh          只编译
#       ./build.sh install  编译并装到 .env.local 里指定的手机
set -e
cd "$(dirname "$0")"
[ -f .env.local ] && set -a && . ./.env.local && set +a
: "${DEVELOPMENT_TEAM:?请在 .env.local 里设置 DEVELOPMENT_TEAM}"
: "${BUNDLE_PREFIX:?请在 .env.local 里设置 BUNDLE_PREFIX}"
: "${DEVICE_ID:?请在 .env.local 里设置 DEVICE_ID}"
xcodegen generate
xcodebuild -project CapsVoiceKB.xcodeproj -scheme CapsVoice \
  -destination "id=$DEVICE_ID" -allowProvisioningUpdates \
  -derivedDataPath build build
if [ "$1" = "install" ]; then
  xcrun devicectl device install app --device "$DEVICE_ID" \
    build/Build/Products/Debug-iphoneos/CapsVoice.app
fi
