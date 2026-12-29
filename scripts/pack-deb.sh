#!/bin/sh
# 免 brew / 免 dpkg-deb：从 theos staging 用 tar + 手写 ar 组装 deb。
# 供 macos-15-intel 入口使用（那边 brew 装 dpkg/ldid 太慢）。
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

STAGE=".theos/_"
[ -d "$STAGE" ] || { echo "缺少 ${STAGE}，先 make all/stage"; exit 1; }

VERSION=$(awk '/^Version:/{print $2; exit}' control)
PKG="com.netskao.ccswitchdata_${VERSION}_iphoneos-arm64e.deb"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/root" "$WORK/pkg"
cp -R "$STAGE/." "$WORK/root/"

# 摊平 var/jb 前缀（rootless staging 带前缀）
if [ -d "$WORK/root/var/jb" ]; then
    (cd "$WORK/root/var/jb" && find . -mindepth 1 -maxdepth 1 -exec cp -R {} "$WORK/root/" \;)
    rm -rf "$WORK/root/var"
fi

# control：统一写死架构与 Installed-Size
mkdir -p "$WORK/root/DEBIAN"
cp control "$WORK/root/DEBIAN/control"
sed -e '/^Architecture:/d' -e '/^Installed-Size:/d' "$WORK/root/DEBIAN/control" > "$WORK/root/DEBIAN/control.new"
mv "$WORK/root/DEBIAN/control.new" "$WORK/root/DEBIAN/control"
printf 'Architecture: iphoneos-arm64e\n' >> "$WORK/root/DEBIAN/control"
printf 'Installed-Size: %s\n' "$(du -sk "$WORK/root" | cut -f1)" >> "$WORK/root/DEBIAN/control"
chmod 0755 "$WORK/root/DEBIAN"
chmod 0644 "$WORK/root/DEBIAN/control"

# 权限恢复原版规格（目录 755、文件 644、可执行 755）
find "$WORK/root" -type d -exec chmod 0755 {} +
find "$WORK/root" -type f -exec chmod 0644 {} +
MOD="$WORK/root/Library/ControlCenter/Bundles/CCSwitchMergeModule.bundle/CCSwitchMergeModule"
TOOL="$WORK/root/usr/local/bin/CCSwitchMergeTool"
[ -f "$MOD" ] || { echo "缺少模块二进制"; exit 1; }
[ -f "$TOOL" ] || { echo "缺少工具二进制"; exit 1; }
chmod 0755 "$MOD" "$TOOL"
# 校验真二进制 filetype 6（防 dSYM 空壳）
python3 - "$MOD" "$TOOL" <<'PY_FT'
import struct,sys
for path in sys.argv[1:]:
    d=open(path,'rb').read()
    off=0
    if d[:4]==bytes.fromhex('cafebabe'):
        off=struct.unpack('>I',d[16:20])[0]
    magic,ct,cs,ft=struct.unpack_from('<IiiI',d,off)
    print(path,'filetype',ft)
    assert ft in (2,6), 'bad filetype'
PY_FT
# ad-hoc 重签：模块普通签，工具带 CommCenter 权限签
codesign -f -s - --digest-algorithm sha256 -i CCSwitchMergeModule "$MOD"
codesign -f -s - --digest-algorithm sha256 -i CCSwitchMergeTool --entitlements "$ROOT/Tool/entitlements.plist" "$TOOL"
# control 无空行断言
if grep -q '^$' "$WORK/root/DEBIAN/control"; then echo "control 有空行"; exit 1; fi

if tar --version 2>/dev/null | grep -q 'GNU tar'; then
    TAR_OWN="--owner=0 --group=0"
else
    TAR_OWN="--uid 0 --gid 0"
fi
printf '2.0\n' > "$WORK/pkg/debian-binary"
(cd "$WORK/root/DEBIAN" && COPYFILE_DISABLE=1 tar $TAR_OWN --format=ustar -cJf "$WORK/pkg/control.tar.xz" ./control)
(cd "$WORK/root" && COPYFILE_DISABLE=1 tar $TAR_OWN --format=ustar -cJf "$WORK/pkg/data.tar.xz" ./Library ./usr)

mkdir -p packages
rm -f "packages/$PKG"
# 手写 ar 归档：macOS 的 ar 会写 BSD 扩展名，dpkg 不认
python3 - "$ROOT/packages/$PKG" "$WORK/pkg/debian-binary" "$WORK/pkg/control.tar.xz" "$WORK/pkg/data.tar.xz" <<'PY_AR'
import sys, os
out, members = sys.argv[1], sys.argv[2:]
with open(out, 'wb') as fp:
    fp.write(b'!<arch>\n')
    for path in members:
        data = open(path, 'rb').read()
        name = os.path.basename(path)
        header = ('%-16s%-12d%-6d%-6d%-8s%-10d`\n' % (name, 0, 0, 0, '100644', len(data))).encode()
        assert len(header) == 60, header
        fp.write(header)
        fp.write(data)
        if len(data) % 2:
            fp.write(b'\n')
PY_AR
echo "已生成 packages/$PKG"
