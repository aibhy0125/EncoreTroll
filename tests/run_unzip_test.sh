#!/bin/bash
# Builds and runs the unzip test with a synthetic IPA-like zip.
set -euxo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
python3 - "$WORK" <<'PY'
import os, sys, zipfile
work = sys.argv[1]
src = os.path.join(work, "src/Payload/Test.app")
os.makedirs(src + "/Frameworks/F.framework/Versions/A")
with open(src + "/Test", "wb") as f: f.write(b"\xcf\xfa\xed\xfe" + b"A" * 100000)
os.chmod(src + "/Test", 0o755)
with open(src + "/Info.plist", "w") as f: f.write("<plist/>")
with open(src + "/Frameworks/F.framework/Versions/A/F", "wb") as f: f.write(b"B" * 5000)
os.symlink("Versions/A/F", src + "/Frameworks/F.framework/F")
os.symlink("../Test", src + "/Frameworks/link-to-main")
with zipfile.ZipFile(os.path.join(work, "test.ipa"), "w", zipfile.ZIP_DEFLATED) as z:
    for root, dirs, files in os.walk(os.path.join(work, "src")):
        for name in dirs + files:
            p = os.path.join(root, name)
            arc = os.path.relpath(p, os.path.join(work, "src"))
            if os.path.islink(p):
                info = zipfile.ZipInfo(arc)
                info.create_system = 3
                info.external_attr = 0o120777 << 16
                z.writestr(info, os.readlink(p))
            elif os.path.isfile(p):
                z.write(p, arc)
# traversal attempt must be rejected
with zipfile.ZipFile(os.path.join(work, "evil.ipa"), "w") as z:
    z.writestr("../evil.txt", "x")
PY
c++ -std=c++17 -O2 -Wall -Wextra -o "$WORK/unzip_test" tests/unzip_test.cpp Patcher/unzip.cpp -lz
"$WORK/unzip_test" "$WORK/test.ipa" "$WORK/out"
test -x "$WORK/out/Payload/Test.app/Test"
test "$(readlink "$WORK/out/Payload/Test.app/Frameworks/F.framework/F")" = "Versions/A/F"
test "$(readlink "$WORK/out/Payload/Test.app/Frameworks/link-to-main")" = "../Test"
python3 -c "import sys; d=open(sys.argv[1],'rb').read(); assert len(d)==100004 and d[4:]==b'A'*100000" "$WORK/out/Payload/Test.app/Test"
if "$WORK/unzip_test" "$WORK/evil.ipa" "$WORK/out2"; then echo "traversal NOT rejected"; exit 1; fi
test ! -e "$WORK/evil.txt"
echo "unzip test passed"
