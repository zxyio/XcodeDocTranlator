#!/bin/zsh

set -euo pipefail

SCRIPT_DIR=${0:A:h}
PROJECT_DIR=${SCRIPT_DIR:h}
APP_DIR="${PROJECT_DIR}/dist/Xcode 文档翻译器.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
XCODE_DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
SWIFT_BIN="${XCODE_DEVELOPER_DIR}/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift"

if [[ ! -x "${SWIFT_BIN}" ]]; then
    echo "未找到完整 Xcode 工具链：${SWIFT_BIN}" >&2
    echo "请先将 Xcode 安装到 /Applications/Xcode.app。" >&2
    exit 1
fi

XCODE_BUILD_VERSION=$(
    env -u SDKROOT -u TOOLCHAINS \
        DEVELOPER_DIR="${XCODE_DEVELOPER_DIR}" \
        /usr/bin/xcodebuild -version |
        /usr/bin/awk '/Build version/ { print $3 }'
)
CACHE_DIR="${TMPDIR%/}/xcode-doc-translator-cache-${XCODE_BUILD_VERSION}"
BUILD_DIR="${TMPDIR%/}/xcode-doc-translator-build-${XCODE_BUILD_VERSION}"

mkdir -p "${CACHE_DIR}/clang" "${CACHE_DIR}/swiftpm" "${CACHE_DIR}/xdg" "${BUILD_DIR}"

run_swift() {
    env -u SDKROOT -u TOOLCHAINS \
        DEVELOPER_DIR="${XCODE_DEVELOPER_DIR}" \
        CLANG_MODULE_CACHE_PATH="${CACHE_DIR}/clang" \
        SWIFTPM_MODULECACHE_OVERRIDE="${CACHE_DIR}/swiftpm" \
        XDG_CACHE_HOME="${CACHE_DIR}/xdg" \
        "${SWIFT_BIN}" "$@"
}

echo "使用 Xcode ${XCODE_BUILD_VERSION} 构建"

run_swift build \
        --disable-sandbox \
        --package-path "${PROJECT_DIR}" \
        --scratch-path "${BUILD_DIR}" \
        -c release

BIN_DIR=$(
    run_swift build \
        --disable-sandbox \
        --package-path "${PROJECT_DIR}" \
        --scratch-path "${BUILD_DIR}" \
        -c release \
        --show-bin-path
)

rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"
cp "${BIN_DIR}/XcodeDocTranslator" "${MACOS_DIR}/XcodeDocTranslator"
cp "${PROJECT_DIR}/Packaging/Info.plist" "${CONTENTS_DIR}/Info.plist"

/usr/bin/xcrun actool "${PROJECT_DIR}/Packaging/Assets.xcassets" \
    --compile "${RESOURCES_DIR}" \
    --platform macosx \
    --minimum-deployment-target 15.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "${BUILD_DIR}/AppIconInfo.plist" \
    --warnings \
    --notices

codesign --force --deep --sign - "${APP_DIR}"

echo "${APP_DIR}"
