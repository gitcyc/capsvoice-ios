#!/bin/bash
# 编译 Mac 菜单栏语音输入：./mac/build-mac.sh [install]
# install：复制到 /Applications 并启动
set -e
cd "$(dirname "$0")/.."
OUT=build/mac/CapsVoice.app
rm -rf "$OUT"; mkdir -p "$OUT/Contents/MacOS"
cp mac/Info.plist "$OUT/Contents/"
swiftc -O -target arm64-apple-macos13 -o "$OUT/Contents/MacOS/CapsVoice" \
  mac/main.swift Shared/Hotwords.swift Shared/Config.swift Shared/WebDAVSync.swift Shared/Journal.swift
# 用本机的开发者证书签名（没有就用临时签名）；签名不变，麦克风和辅助功能授权才不会每次重编译后失效
ID=$(security find-identity -v -p codesigning | grep -m1 "Apple Development" | sed 's/.*"\(.*\)"/\1/')
codesign --force --options runtime --entitlements mac/CapsVoice.entitlements -s "${ID:--}" "$OUT"
echo "已生成 $OUT（签名：${ID:-临时}）"
if [ "$1" = install ]; then
  pkill -x CapsVoice || true
  rm -rf /Applications/CapsVoice.app && cp -R "$OUT" /Applications/
  open /Applications/CapsVoice.app
  echo "已安装到 /Applications 并启动"
fi
