#!/bin/bash
# Downloads the official Encore-Lite rootless package and extracts the parts
# EncoreTroll bundles: compatibility libraries, data files, markers, licenses.
# Usage: scripts/fetch-resources.sh <output-dir>   (output = EncoreResources)
set -euo pipefail

OUT="${1:?usage: fetch-resources.sh <output-dir>}"
VERSION="0.6.8"
DEB="dev.px86.encore-lite_${VERSION}_iphoneos-arm64.deb"
URL="https://repo.px86.dev/debs/${DEB}"
SHA256="74afa40d26cca83a2ee459f7f8e73c680d324872d18d5c296486220fc9dd1ac0"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "下载 Encore-Lite ${VERSION} 官方包…"
curl -fL --retry 3 -o "$WORK/$DEB" "$URL"
echo "${SHA256}  $WORK/$DEB" | shasum -a 256 -c - >/dev/null || {
    echo "SHA256 校验失败，包可能已更新；请核对 https://repo.px86.dev/Packages 后更新本脚本" >&2
    exit 1
}

# A .deb is an ar archive containing data.tar.* (xz in this package).
mkdir -p "$WORK/deb" "$WORK/root"
(cd "$WORK/deb" && ar x "$WORK/$DEB")
DATA_TAR="$(ls "$WORK"/deb/data.tar.* | head -n 1)"
tar -xf "$DATA_TAR" -C "$WORK/root"

JB="$WORK/root/var/jb"
rm -rf "$OUT"
mkdir -p "$OUT/data" "$OUT/libraries" "$OUT/licenses"

# iOS 16 (the main target): data files + libraries + UIKit shim + markers.
cp "$JB/usr/share/encore-lite/catalog.tsv" "$JB/usr/share/encore-lite/forced.txt" \
   "$JB/usr/share/encore-lite/split-overlays.txt" "$OUT/data/"
cp "$JB/usr/lib/encore-lite/EncoreApps16.dylib" \
   "$JB/usr/lib/encore-lite/libswiftObservation.dylib" \
   "$JB/usr/lib/encore-lite/libswiftSynchronization.dylib" \
   "$JB/usr/lib/encore-lite/libswift_errno.dylib" \
   "$JB/usr/lib/encore-lite/libswift_stdio.dylib" \
   "$JB/usr/lib/encore-lite/libswift_signal.dylib" \
   "$JB/usr/lib/encore-lite/ImagePlayground" \
   "$JB/usr/lib/encore-lite/ContactProvider" \
   "$JB/Library/MobileSubstrate/DynamicLibraries/EncoreUIKit16.dylib" \
   "$OUT/libraries/"
if [ -d "$JB/usr/lib/encore-lite/encore27" ]; then
    cp -R "$JB/usr/lib/encore-lite/encore27" "$OUT/libraries/"
fi

# iOS 17.0–17.3 (TrollStore also exists there): one folder per minor version,
# matching trollSystemResource() in Patcher/main.mm.
for minor in 17.0 17.1 17.2 17.3; do
    if [ -d "$JB/usr/lib/encore-lite/$minor" ]; then
        mkdir -p "$OUT/$minor/data" "$OUT/$minor/libraries"
        cp "$JB/usr/share/encore-lite/$minor/catalog.tsv" \
           "$JB/usr/share/encore-lite/$minor/forced.txt" \
           "$JB/usr/share/encore-lite/$minor/split-overlays.txt" "$OUT/$minor/data/"
        cp "$JB/usr/lib/encore-lite/$minor/"* "$OUT/$minor/libraries/"
        if [ -d "$JB/usr/lib/encore-lite/encore27" ]; then
            cp -R "$JB/usr/lib/encore-lite/encore27" "$OUT/$minor/libraries/"
        fi
    fi
done

cp "$JB/usr/share/doc/encore-lite/"* "$OUT/licenses/"
echo "$VERSION" > "$OUT/ENCORE-LITE-VERSION"
echo "资源已提取到 $OUT"
find "$OUT" -type f | sort
