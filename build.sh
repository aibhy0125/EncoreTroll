#!/bin/bash
# Builds EncoreTroll.tipa on macOS (Xcode or Command Line Tools with the
# iPhoneOS SDK). The GitHub Actions workflow runs this exact script, so a
# cloud build and a local build produce the same thing.
#
# Requirements: Xcode CLT, git, curl, and a host `ldid` for signing the app
# itself (brew install ldid). Everything else is fetched/built here:
#   - Encore-Lite compatibility libraries/data from the official package
#     (scripts/fetch-resources.sh, SHA256-pinned)
#   - ldid for arm64 iOS, compiled from ProcursusTeam/ldid at a pinned commit
#     with -DLDID_NOSMIME -DLDID_NOPLIST (adhoc signing only; uses
#     CommonCrypto + CoreFoundation, so no OpenSSL/libplist cross-build)
set -euo pipefail
cd "$(dirname "$0")"

LDID_REPO="https://github.com/ProcursusTeam/ldid.git"
LDID_COMMIT="ec3af45e12e60355d13d2caed08070b4ccb64e3b"   # v2.1.0

command -v xcrun >/dev/null || { echo "需要 Xcode 或 Command Line Tools（xcrun 不可用）" >&2; exit 1; }
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
[ -d "$SDK" ] || { echo "找不到 iPhoneOS SDK：$SDK" >&2; exit 1; }
if ! command -v ldid >/dev/null; then
    if command -v brew >/dev/null; then
        echo "安装宿主机 ldid（用于给 App 本身签名）…"
        brew install ldid
    else
        echo "需要宿主机 ldid：brew install ldid" >&2
        exit 1
    fi
fi

BUILD="build"
APP="$BUILD/Payload/EncoreTroll.app"
rm -rf "$BUILD/Payload"
mkdir -p "$APP" dist

# --- Encore-Lite resources (cached between runs) -----------------------------
if [ ! -f "$BUILD/EncoreResources/ENCORE-LITE-VERSION" ]; then
    bash scripts/fetch-resources.sh "$BUILD/EncoreResources"
fi
cp -R "$BUILD/EncoreResources" "$APP/EncoreResources"

# --- ldid for arm64 iOS (bundled; signs converted apps on-device) ------------
if [ ! -d "$BUILD/ldid-src/.git" ]; then
    git clone --filter=blob:none "$LDID_REPO" "$BUILD/ldid-src"
fi
git -C "$BUILD/ldid-src" checkout --quiet "$LDID_COMMIT"
echo "编译 ldid（arm64 iOS）…"
clang++ -arch arm64 -isysroot "$SDK" -miphoneos-version-min=16.0 -O2 \
    -DLDID_NOSMIME -DLDID_NOPLIST -DLDID_NOFLAGT \
    "$BUILD/ldid-src/ldid.cpp" -framework CoreFoundation \
    -o "$APP/ldid"

# --- encore-helper: Encore-Lite's patcher in TrollStore mode ------------------
echo "编译 encore-helper…"
clang++ -arch arm64 -isysroot "$SDK" -miphoneos-version-min=16.0 -O2 \
    -std=c++17 -fobjc-arc -Wall -Wno-missing-field-initializers \
    -DENCORE_TROLLSTORE=1 -DENCORE_JAILBREAK=1 \
    Patcher/main.mm Patcher/rewrite.cpp Patcher/fixups.cpp Patcher/exports.cpp \
    Patcher/metallib.cpp Patcher/ipa.cpp Patcher/unzip.cpp \
    -framework Foundation -framework UserNotifications -lz \
    -o "$APP/encore-helper"

# --- the app ------------------------------------------------------------------
echo "编译 EncoreTroll App…"
clang -arch arm64 -isysroot "$SDK" -miphoneos-version-min=16.0 -O2 \
    -fobjc-arc -Wall \
    App/main.m \
    -framework UIKit -framework Foundation -framework UniformTypeIdentifiers \
    -o "$APP/EncoreTroll"

cp App/Info.plist "$APP/Info.plist"
# Icons: use the repo PNGs if present, else generate simple ones (the GitHub
# snapshot push used to publish this project cannot carry binary files).
if [ -f App/AppIcon60x60@2x.png ]; then
    cp App/AppIcon60x60@2x.png App/AppIcon60x60@3x.png "$APP/"
else
    python3 - "$APP" <<'PYEOF'
import struct, sys, zlib
def png(path, size):
    raw = b''.join(b'\x00' + bytes((32, 122, 204)) * size for _ in range(size))
    def chunk(kind, data):
        c = kind + data
        return struct.pack('>I', len(data)) + c + struct.pack('>I', zlib.crc32(c))
    data = (b'\x89PNG\r\n\x1a\n'
            + chunk(b'IHDR', struct.pack('>IIBBBBB', size, size, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))
    open(path, 'wb').write(data)
png(sys.argv[1] + '/AppIcon60x60@2x.png', 120)
png(sys.argv[1] + '/AppIcon60x60@3x.png', 180)
PYEOF
fi
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/EncoreResources/licenses/" 2>/dev/null || true

strip -x "$APP/EncoreTroll" "$APP/encore-helper" "$APP/ldid" || true
chmod +x "$APP/EncoreTroll" "$APP/encore-helper" "$APP/ldid"

# --- sign with entitlements (TrollStore preserves them on install) ------------
echo "签名…"
ldid -Cadhoc -SApp/entitlements.plist "$APP/EncoreTroll"
ldid -Cadhoc -SHelper/entitlements.plist "$APP/encore-helper"
ldid -Cadhoc -SHelper/entitlements.plist "$APP/ldid"

# --- package .tipa -------------------------------------------------------------
rm -f dist/EncoreTroll.tipa
(cd "$BUILD" && zip -qry ../dist/EncoreTroll.tipa Payload)
echo "完成：dist/EncoreTroll.tipa"
ls -lh dist/EncoreTroll.tipa
unzip -l dist/EncoreTroll.tipa | head -40
