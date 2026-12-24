#!/bin/bash
# 发版：按 VERSION 文件的版本号，编通用二进制（Apple 芯片 + Intel）、临时签名、打 zip 并算 SHA-256，
# 先跑个人信息检查和单测，打包前后各检查一次安装包，再 push，最后用 gh 建 GitHub Release（标签 v<版本号>），上传 zip 和校验和文件。
#
# 每个版本还要签一份更新说明 build/update.json，和 zip 一起上传，装着旧版的人才能自动更新。
# 签名用钥匙串里的私钥（见 scripts/update-key.sh），中途系统会弹窗问，点「允许」。
#
# 发版说明写在 docs/release-notes/v<版本号>.md，发版时在末尾补上校验和。
#
# PICTOR_REUSE_BUILD=1：不重新构建，直接打包 build/app.noindex/Pictor.app（要求它是当前提交构建的通用二进制）。
set -euo pipefail

cd "$(dirname "$0")/.."
VERSION=$(tr -d '[:space:]' < VERSION)
TAG="v$VERSION"
APP="build/app.noindex/Pictor.app"
ZIP="build/Pictor-$VERSION.zip"
SUM="$ZIP.sha256"
MANIFEST="build/update.json"
NOTES_SOURCE="docs/release-notes/$TAG.md"
BUNDLE_ID="io.github.maxiaoyancn.pictor"

if [[ -n "$(git status --porcelain)" ]]; then
    echo "有没提交的改动，先提交再发版。"
    exit 1
fi
if [[ ! -f "$NOTES_SOURCE" ]]; then
    echo "没有发版说明 ${NOTES_SOURCE}。"
    exit 1
fi
if gh release view "$TAG" >/dev/null 2>&1; then
    echo "Release $TAG 已经存在。要发新版先改 VERSION。"
    exit 1
fi

echo "==> 个人信息检查"
./scripts/check-privacy.sh

echo "==> 单测"
DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer} swift test

BUILD_NUMBER=$(git rev-list --count HEAD)
if [[ "${PICTOR_REUSE_BUILD:-0}" == "1" ]]; then
    BUILT=$(defaults read "$PWD/$APP/Contents/Info.plist" CFBundleVersion 2>/dev/null || echo none)
    [[ "$BUILT" == "$BUILD_NUMBER" ]] || { echo "$APP 不是当前提交构建的（构建号 ${BUILT}，应为 ${BUILD_NUMBER}）"; exit 1; }
    echo "==> 复用 ${APP}（构建号 ${BUILT}）"
else
    echo "==> 构建通用二进制"
    DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer} ./scripts/build-app.sh
fi
# 标签、下载地址都按 VERSION 拼，包里的版本不一样的话，用户那边会下载不到。
BUILT_VERSION=$(defaults read "$PWD/$APP/Contents/Info.plist" CFBundleShortVersionString)
[[ "$BUILT_VERSION" == "$VERSION" ]] || { echo "App 里的版本是 ${BUILT_VERSION}，和 VERSION 文件的 ${VERSION} 不一样"; exit 1; }
codesign --verify --strict "$APP"
codesign -d -r- "$APP" 2>&1 | grep -q "designated => identifier \"$BUNDLE_ID\"" \
    || { echo "签名的指定要求不是只认 Bundle ID"; exit 1; }
ARCHS=$(lipo -archs "$APP/Contents/MacOS/Pictor")
[[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]] || { echo "不是通用二进制：$ARCHS"; exit 1; }

./scripts/check-package.sh "$APP"

echo "==> 打包 $ZIP"
rm -f "$ZIP" "$SUM"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
(cd build && shasum -a 256 "Pictor-$VERSION.zip") > "$SUM"
cat "$SUM"
HASH=$(cut -d' ' -f1 "$SUM")
./scripts/check-package.sh "$ZIP"

echo "==> 签名更新说明（系统会弹窗问能不能用签名密钥，点「允许」）"
rm -f "$MANIFEST"
./scripts/update-key.sh sign "$APP" "$ZIP" "$NOTES_SOURCE" "$MANIFEST"
# 让刚编好的 App 用自己带的公钥验一遍。这一步不过，发出去的更新谁也装不上。
"$APP/Contents/MacOS/Pictor" --verify-update "$MANIFEST" "$ZIP"

echo "==> push"
git push origin HEAD

NOTES=$(mktemp)
trap 'rm -f "$NOTES"' EXIT
cat "$NOTES_SOURCE" > "$NOTES"
cat >> "$NOTES" <<NOTES_EOF

---

## 校验和 / Checksum

\`Pictor-$VERSION.zip\` SHA-256：

\`\`\`
$HASH
\`\`\`

下载后核对 / Verify after downloading：\`shasum -a 256 -c Pictor-$VERSION.zip.sha256\`
NOTES_EOF

echo "==> 建 GitHub Release $TAG"
gh release create "$TAG" "$ZIP" "$SUM" "$MANIFEST" --title "Pictor $VERSION" --notes-file "$NOTES" --target "$(git rev-parse HEAD)"
echo "==> 完成"
