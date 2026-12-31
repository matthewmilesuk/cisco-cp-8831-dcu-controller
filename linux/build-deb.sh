#!/bin/sh
# Makes a package for Debian, Ubuntu and Raspberry Pi OS. It does not need root.
#
#     linux/build-deb.sh [folder]         where to put it, usually build/
#
# It puts the same files in the same places as install.sh.
set -eu
umask 022

here=$(cd "$(dirname "$0")/.." && pwd)
version=${VERSION:-$(cat "$here/linux/version.txt")}
out=${1:-$here/build}
command -v dpkg-deb >/dev/null || { echo "This needs dpkg-deb, so run it on Debian or a relative."; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
root=$work/root
app=$root/opt/softkey
doc=$root/usr/share/doc/softkey
mkdir -p "$app/linux" "$root/etc/softkey/plugins" "$root/etc/udev/rules.d" "$root/etc/systemd/system" "$root/usr/bin" "$root/usr/sbin" "$doc" "$root/DEBIAN" "$out"

cp "$here"/linux/*.py "$here/linux/javascript.js" "$here/linux/README.md" "$here/linux/config.example.toml" "$here/linux/60-softkey.rules" "$app/linux/"
echo "$version" > "$app/linux/version.txt"
cp -R "$here/plugins" "$here/cisco_8831_dcu.py" "$here/LICENSE" "$app/"
find "$app" -name __pycache__ -prune -exec rm -rf {} +
cp "$here/linux/config.example.toml" "$root/etc/softkey/config.toml"
cp "$here/linux/60-softkey.rules" "$root/etc/udev/rules.d/"
cp "$here/linux/softkey.service" "$root/etc/systemd/system/"
cp "$here/LICENSE" "$doc/copyright"
ln -s /opt/softkey/linux/softkey.py "$root/usr/bin/softkey"
ln -s /opt/softkey/linux/update.py "$root/usr/sbin/softkey-update"

chmod -R u=rwX,go=rX "$root"
chmod 750 "$root/etc/softkey"
chmod 640 "$root/etc/softkey/config.toml"

size=$(du -sk "$root" | cut -f1)
sed -e "s/@VERSION@/$version/" -e "s/@SIZE@/$size/" "$here/linux/debian/control" > "$root/DEBIAN/control"
cp "$here/linux/debian/conffiles" "$root/DEBIAN/"
(cd "$root" && find opt usr etc/systemd -type f -exec md5sum {} +) > "$root/DEBIAN/md5sums"
for script in preinst postinst prerm postrm; do
    install -m 755 "$here/linux/debian/$script" "$root/DEBIAN/$script"
done
chmod 644 "$root/DEBIAN/control" "$root/DEBIAN/conffiles" "$root/DEBIAN/md5sums"

# xz rather than Ubuntu's usual zstd, so every system can open it
dpkg-deb --root-owner-group -Zxz --build "$root" "$out/softkey_${version}_all.deb"
