#!/bin/sh
# Installs Softkey as a service on Debian, Ubuntu or Raspberry Pi OS.
#
#     sudo linux/install.sh               install, or update to this version
#     sudo linux/install.sh --uninstall   take it off again. Your settings are kept.
#
# This needs root once, to set things up. Softkey itself then runs as its own
# user, with no special rights beyond using the dial pad.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
app=/opt/softkey
settings=/etc/softkey
rule=/etc/udev/rules.d/60-softkey.rules
service=/etc/systemd/system/softkey.service
ping=/etc/sysctl.d/60-softkey.conf
commands="/usr/bin/softkey /usr/sbin/softkey-update"

[ "$(id -u)" = 0 ] || { echo "Please run this with sudo."; exit 1; }
command -v systemctl >/dev/null || { echo "This needs systemd. You can still run linux/softkey.py yourself."; exit 1; }

if [ "$(dpkg-query -W -f '${db:Status-Status}' softkey 2>/dev/null)" = installed ]; then
    echo "Softkey was installed from a package. To update it: sudo softkey-update. To remove it: sudo apt remove softkey."
    exit 1
fi

if [ "${1:-}" = --uninstall ]; then
    systemctl disable --now softkey 2>/dev/null || true
    rm -f "$service" "$rule" "$ping" $commands
    rm -rf "$app" /var/cache/softkey
    systemctl daemon-reload
    if command -v udevadm >/dev/null; then udevadm control --reload 2>/dev/null || true; fi
    if getent passwd softkey >/dev/null; then deluser --quiet --system softkey; fi
    echo "Softkey has been removed."
    [ ! -d "$settings" ] || echo "Your settings are still in $settings."
    exit 0
fi
[ $# = 0 ] || { echo "The only option is --uninstall."; exit 1; }

command -v apt-get >/dev/null || { echo "This installer is for Debian and its relatives. See linux/README.md to do it by hand."; exit 1; }
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    procps python3 python3-pil python3-usb fonts-dejavu-extra adduser iproute2 iputils-ping netcat-openbsd curl openssl ca-certificates
python3 -c 'import sys; sys.exit(sys.version_info < (3, 11))' || { echo "This needs Python 3.11 or later, so Debian 12, Ubuntu 24.04 or newer."; exit 1; }

getent group dcu >/dev/null || addgroup --quiet --system dcu
getent passwd softkey >/dev/null || adduser --quiet --system --group --no-create-home --home /nonexistent softkey

# Some systems let nobody but root use ping. Where that is so, allow it for Softkey and no one else.
# "1 0" is nobody, and in some containers nobody shows as 65534.
case $(tr -s '[:space:]' ' ' < /proc/sys/net/ipv4/ping_group_range) in "1 0 "|"65534 65534 ")
    group=$(getent group softkey | cut -d: -f3)
    echo "net.ipv4.ping_group_range = $group $group" > "$ping"
    sysctl -q -p "$ping" || echo "Could not allow ping. Give servers a port or web address instead." ;;
esac

# A fresh copy each time, so nothing old is left behind
rm -rf "$app.new"
mkdir -p "$app.new"
cp -R "$here/linux" "$here/plugins" "$here/cisco_8831_dcu.py" "$here/LICENSE" "$app.new/"
find "$app.new" -name __pycache__ -prune -exec rm -rf {} +
chown -R root:root "$app.new"
chmod -R u=rwX,go=rX "$app.new"
rm -rf "$app"
mv "$app.new" "$app"
ln -sf "$app/linux/softkey.py" /usr/bin/softkey
ln -sf "$app/linux/update.py" /usr/sbin/softkey-update

# Softkey can read its settings and plugins, but not change them
mkdir -p "$settings/plugins"
[ -f "$settings/config.toml" ] || cp "$here/linux/config.example.toml" "$settings/config.toml"
chown root:softkey "$settings" "$settings/config.toml"
chmod 750 "$settings"
chmod 640 "$settings/config.toml"

mkdir -p "$(dirname "$rule")"
install -m 644 "$here/linux/60-softkey.rules" "$rule"
install -m 644 "$here/linux/softkey.service" "$service"
# Many containers have udevadm but nothing running behind it
if command -v udevadm >/dev/null && udevadm control --reload 2>/dev/null; then
    udevadm trigger --subsystem-match=usb
else
    echo "udev is not running here, as in most containers. Permission to use the dial pad has to come from the host."
fi
systemctl daemon-reload
systemctl enable --quiet softkey
systemctl restart softkey

echo
echo "Softkey is running. Plug in the dial pad if you haven't yet."
echo "  Settings:       $settings/config.toml"
echo "  What it says:   journalctl -u softkey"
echo "  To update it:   sudo softkey-update"
