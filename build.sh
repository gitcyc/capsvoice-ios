#!/bin/bash
# 用法：./build.sh                 只编译
#       ./build.sh install         编译并装到 .env.local 里的 DEVICE_ID
#       ./build.sh install <UDID>  编译并装到指定手机（多台手机时用）
set -e
export PATH=/opt/homebrew/bin:$PATH
cd "$(dirname "$0")"
[ -f .env.local ] && set -a && . ./.env.local && set +a
[ -n "$2" ] && DEVICE_ID="$2"
: "${DEVELOPMENT_TEAM:?请在 .env.local 里设置 DEVELOPMENT_TEAM}"
: "${BUNDLE_PREFIX:?请在 .env.local 里设置 BUNDLE_PREFIX}"
: "${DEVICE_ID:?请在 .env.local 里设置 DEVICE_ID，或作为第二个参数传入}"
[ -f Vendor/rime/lib/librime.a ] || { echo "缺少 Rime 引擎，请先运行 ./scripts/setup-rime.sh"; exit 1; }
xcodegen generate
xcodebuild -project CapsVoiceKB.xcodeproj -scheme CapsVoice \
  -destination "id=$DEVICE_ID" -allowProvisioningUpdates \
  -derivedDataPath build build
if [ "$1" = "install" ]; then
  xcrun devicectl device install app --device "$DEVICE_ID" \
    build/Build/Products/Debug-iphoneos/CapsVoice.app
fi
