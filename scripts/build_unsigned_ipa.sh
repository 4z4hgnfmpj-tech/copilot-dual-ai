#!/usr/bin/env bash
# 构建「未签名」IPA —— 给 SideStore / AltStore / TrollStore / Sideloadly 侧签用。
#
# 用法：
#   bash scripts/build_unsigned_ipa.sh              # 在本机 macOS 上构建
#   VERSION=1.0.1 bash scripts/build_unsigned_ipa.sh
#
# 需要 macOS + Xcode 命令行工具。不需要任何 Apple 账号。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT/ios/CoPilot.xcodeproj"
SCHEME="CoPilot"
BUILD_DIR="$ROOT/build"
DIST_DIR="$ROOT/dist"
VERSION="${VERSION:-1.0.0}"
# App 内的版本号跟随 VERSION，避免出现「文件名是 1.0.1、包内还是 1.0.0」
MARKETING_VERSION="${MARKETING_VERSION:-$VERSION}"
# build 号用于区分同版本的不同构建，发布新版时递增
CURRENT_PROJECT_VERSION="${CURRENT_PROJECT_VERSION:-2}"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "✗ 构建 iOS 需要 macOS + Xcode。请用 GitHub Actions（.github/workflows/ios-unsigned-ipa.yml）。" >&2
  exit 1
fi

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "✗ 找不到 xcodebuild，请先安装 Xcode 并执行 xcode-select --install。" >&2
  exit 1
fi

echo "==> Xcode: $(xcodebuild -version | tr '\n' ' ')"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR" "$DIST_DIR"

echo "==> 编译 Release（真机 arm64，不签名）"
set -o pipefail
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath "$BUILD_DIR/DerivedData" \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGN_ENTITLEMENTS="" \
  DEVELOPMENT_TEAM="" \
  MARKETING_VERSION="$MARKETING_VERSION" \
  CURRENT_PROJECT_VERSION="${CURRENT_PROJECT_VERSION:-1}" \
  build 2>&1 | tee "$BUILD_DIR/xcodebuild.log"

APP_DIR="$(find "$BUILD_DIR/DerivedData/Build/Products/Release-iphoneos" -maxdepth 1 -name '*.app' | head -n 1)"
if [[ -z "$APP_DIR" ]]; then
  echo "✗ 没有找到 .app，请看 $BUILD_DIR/xcodebuild.log" >&2
  exit 1
fi

echo "==> 打包 IPA"
rm -rf "$DIST_DIR/Payload"
mkdir -p "$DIST_DIR/Payload"
cp -R "$APP_DIR" "$DIST_DIR/Payload/"
IPA="$DIST_DIR/CoPilot-${VERSION}-unsigned.ipa"
rm -f "$IPA"
(cd "$DIST_DIR" && zip -qry "$(basename "$IPA")" Payload)

echo "==> 校验"
if [[ ! -f "$IPA" ]]; then
  echo "✗ IPA 生成失败" >&2
  exit 1
fi
ls -lh "$IPA"
shasum -a 256 "$IPA" | tee "$IPA.sha256"
echo "✓ 完成：$IPA"
echo "  下一步：把 .ipa 发到手机，用 SideStore / AltStore / Sideloadly / TrollStore 安装。"
