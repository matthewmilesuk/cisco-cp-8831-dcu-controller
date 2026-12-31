#!/bin/sh
# Really installs, updates and goes back, with apt and dpkg, in a throwaway copy of this system.
# Nothing here is changed: everything written goes into memory and is dropped at the end.
#
#     sudo tests/try_updates.sh
#
# It needs Debian or Ubuntu, and the packages that linux/install.sh installs. systemctl is a stand-in,
# so it doesn't show that the real service starts.
set -eu
[ "$(id -u)" = 0 ] || { echo "Please run this with sudo."; exit 1; }
here=$(cd "$(dirname "$0")/.." && pwd)
export here
exec unshare --mount sh -eu -c '
    mount --make-rprivate /
    space=$(mktemp -d)
    mount -t tmpfs none "$space"
    mkdir "$space/written" "$space/work" "$space/root"
    mount -t overlay none -o "lowerdir=/,upperdir=$space/written,workdir=$space/work" "$space/root"
    mount --rbind /proc "$space/root/proc"
    mount --rbind /dev "$space/root/dev"
    mount -t tmpfs none "$space/root/run"
    touch "$space/root/run/throwaway"
    exec chroot "$space/root" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root ${https_proxy:+https_proxy=$https_proxy} ${http_proxy:+http_proxy=$http_proxy} python3 -B "$here/tests/try_updates.py"
'
