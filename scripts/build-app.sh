#!/bin/bash
# 编译 Pictor 并拼成 build/app.noindex/Pictor.app，然后用临时签名（ad-hoc）签名。
#
# 产物放在以 .noindex 结尾的目录里：Spotlight 不收录这种目录，
# 本机搜 Pictor 时只会出现「应用程序」里装的那份，不会多出一份构建产物。
#
# 临时签名的「签名指纹」每次构建都不一样。默认情况下 macOS 记授权时认的就是这个指纹，
# 每装一个新版都得重新授权。所以这里给签名写上固定的「指定要求」（designated requirement）：
# 只认 Bundle ID。macOS 记下的授权条件就变成「Bundle ID 是 io.github.maxiaoyancn.pictor」，
# 以后的版本都满足，更新后授权保留。
# 代价：别的程序如果也自称这个 Bundle ID，也满足这个条件。
#
# 默认编通用二进制（Apple 芯片 + Intel）；开发中途快速试跑可以设 PICTOR_NATIVE=1 只编本机芯片。
# 需要完整的 Xcode（设置界面用到的 SwiftUI 宏只有 Xcode 带）。
set -euo pipefail

if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == *CommandLineTools* && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

cd "$(dirname "$0")/.."
ROOT=$(pwd)
APP="$ROOT/build/app.noindex/Pictor.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
VERSION=$(tr -d '[:space:]' < VERSION)
BUILD_NUMBER=$(git rev-list --count HEAD 2>/dev/null || echo 1)

ARCH_FLAGS=(--arch arm64 --arch x86_64)
ARCH_LABEL="通用二进制"
if [[ "${PICTOR_NATIVE:-0}" == "1" ]]; then
    ARCH_FLAGS=()
    ARCH_LABEL="本机芯片"
fi

echo "==> 编译（release，${ARCH_LABEL}）"
swift build -c release --product Pictor "${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}"
BIN_DIR=$(swift build -c release "${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}" --show-bin-path)

echo "==> 拼装 $APP"
"$LSREGISTER" -u "$APP" 2>/dev/null || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Pictor" "$APP/Contents/MacOS/Pictor"
# 去掉调试符号：里面记着源码和编译中间文件在本机的完整路径。要在签名之前做，签完再改签名就失效了。
strip -S -no_code_signature_warning "$APP/Contents/MacOS/Pictor"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" Resources/Info.plist > "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# 「关于」页上作者的微信二维码。
if [[ -f Resources/wechat-qr.png ]]; then
    cp Resources/wechat-qr.png "$APP/Contents/Resources/wechat-qr.png"
fi
for lproj in Resources/*.lproj; do
    cp -R "$lproj" "$APP/Contents/Resources/"
done
plutil -lint "$APP/Contents/Info.plist" >/dev/null

BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")
echo "==> 临时签名（ad-hoc），指定要求只认 Bundle ID $BUNDLE_ID"
codesign --force --options runtime --timestamp=none --sign - \
    --entitlements Resources/Pictor.entitlements \
    --requirements "=designated => identifier \"$BUNDLE_ID\"" "$APP"
codesign --verify --strict "$APP"

echo "==> 完成：${APP}（版本 ${VERSION}，构建号 ${BUILD_NUMBER}，${ARCH_LABEL}）"
