# Softkey for Linux
Gives a server a face. Plug in a dial pad and it shows the machine's name, its address and whether all is well, without setting anything up. It runs the same [plugins](../plugins/README.md) as the Mac app.

**Not yet tried with a real dial pad.** So far it has only been tested with the [pretend one](../PYTHON.md#trying-it-without-the-hardware).

## Installing
For Debian 12 or later, Ubuntu 24.04 or later, and Raspberry Pi OS based on those:

```
git clone https://github.com/matthewmilesuk/cisco-cp-8831-dcu-controller softkey
sudo softkey/linux/install.sh
```

This needs root once, to set up the service and allow the dial pad to be used. After that Softkey runs as its own user, called `softkey`, and never as root. To update it, see [below](#updating). `--uninstall` takes it off and keeps your settings.

### As a package
If you'd rather have a package, build one. There isn't one to download yet.

```
softkey/linux/build-deb.sh
sudo apt install ./softkey/build/softkey_*_all.deb
```

It puts the same files in the same places, so use one way or the other. If you've used `install.sh` before, the package takes over and keeps your settings. If you've changed the settings, it may ask which file you want: keep yours.

| | |
| :--- | :--- |
| `sudo apt remove softkey` | Takes it off. Your settings and plugins stay. |
| `sudo apt purge softkey` | Takes everything off, **including your settings and any plugins you added to `/etc/softkey/plugins`**. |

## Updating
```
softkey --check-updates     # is there a newer one?
sudo softkey-update         # install it
```

**There's nothing to find yet.** The first release comes once Softkey has been tried with a real dial pad. Until then, download the new version and run `install.sh` again, or build and install the package again.

You can also look from the dial pad: press **More**, **About**, then **Check**. To have it look once a day, set `daily_check = true` in the settings. It's off to begin with. When there's a new version, a line on the home page says so. It doesn't turn the light on, and nothing is installed until you run the command.

`softkey-update` says what it will do, then asks. After that it:

1. **Checks it's really ours.** The list of versions is signed, and says exactly what each file should be. Anything else is refused. It never goes back to an older version.
2. **Keeps the version you have,** in `/var/cache/softkey`.
3. **Installs the new one** with `apt`. Your settings and plugins stay as they are.
4. **Watches the service** for a few seconds. If it doesn't stay up, the old version is put back.

If you used `install.sh`, this swaps it for the package, in the same places.

The service itself has no part in this. It can look for a new version, but has no rights to install one. All it sends to GitHub is an ordinary request, with nothing about you or your machine.

## Using it
| Key | |
| :--- | :--- |
| Centre key | Home: name, address and health |
| Under the screen | Load, Clock, Timer and More |
| Numbers, in More | World clock, stopwatch and anything you add |
| About, in More | Its version, and checking for a newer one |

A solid black note on the home page means something needs you: a service that failed, a disk over 90% full, memory nearly gone, or news from a plugin. New ones turn the light on. In the dark, the first key press only turns the light on.

Where the machine has them, it also watches:

- **ZFS pools** that are degraded, faulted or stuck.
- **Linux software RAID** with a disk missing, or still rebuilding.
- **Temperatures** of the processor, disks and other parts that say what their limit is. It speaks up 5 degrees before the point where a part protects itself, or at its recommended limit if that's all it gives. A processor counts as too hot at 95°C at the latest, or 80°C on a Raspberry Pi and similar boards. Motherboard sensors are left out, as they often have nothing connected and read as nonsense. Checking a hard disk's temperature may stop some disks from going to sleep. That only happens if you've loaded the `drivetemp` module.

ZFS can also find errors in a pool that is still online. The service isn't allowed to ask about those, as it has no access to ZFS itself. To allow it, run `sudo systemctl edit softkey`, add these lines and restart it. ZFS still decides what an ordinary user may do.

```
[Service]
DeviceAllow=/dev/zfs rw
```

If a plugin says a key needs confirming, Softkey asks first. It shows a two-digit code for you to type on the number keys within 15 seconds. Any other ending, such as the wrong code, Cancel or running out of time, means nothing is done.

## Settings
They're in `/etc/softkey/config.toml`, with notes on each one. This shows a page of servers on number 3:

```toml
[keys]
3 = "servers/all"

[plugins.servers]
on = true
servers = """
Router = 192.0.2.1
Plex = plex.example:32400
"""
```

Then check it, and start using it:

```
sudo softkey --config /etc/softkey/config.toml --check
sudo systemctl restart softkey
```

`--check` also lists every plugin and page. To see what Softkey has to say, use `journalctl -u softkey`.

## Adding plugins
Put the plugin's folder in `/etc/softkey/plugins` and turn it on in the settings. Nothing you add runs until you do. Plugins run as the `softkey` user with little access to the rest of the machine: they can't change files, see home folders or become root. If one needs more, `sudo systemctl edit softkey` lets you allow it.

Passwords and keys for plugins go in the settings file, which only root and Softkey can read. Other plugins run as the same user, so they could read it too.

### Plugins in JavaScript
A plugin with `"script"` in its `plugin.json` is the kind that also runs on an ESP32. Here it needs Node.js, which isn't installed until you want it, as it's fairly big:

```
sudo apt install nodejs
```

Node is the only suitable JavaScript engine that both Debian 12 and 13 have as a package. QuickJS, which the ESP32 uses, only arrives in Debian 13.

- **It can only go where it says.** `hosts` in `plugin.json` lists the places it may contact, and that's checked again if one sends it elsewhere. It has no way to open files or start programs. This keeps honest plugins honest, but Node doesn't promise to hold a hostile one, so still read them first.
- **It's stopped if it goes over a limit:** 2 seconds without a break, 1 MB of memory, a 64 KB script, 256 KB in one reply, or 4 requests at once. Softkey says which, then tries again after a minute. Memory is checked between pieces of work, so it can go over for a moment.
- **Some can have the volume and mute keys from any page.** `--check` doesn't show this, but `"everywhere"` in `plugin.json` does. To refuse, put `everywhere = false` in that plugin's section.
- **Small things it keeps** go in `/var/lib/softkey`, or `~/.local/state/softkey` if you haven't installed it.
- **A private certificate** works if this machine trusts it.

## In a container or virtual machine
Pass the dial pad through as a USB device. For an unprivileged Proxmox container, permission has to be given on the host. It's simpler to run Softkey on the host itself, or in a virtual machine.

## Without installing
It also runs from the folder you downloaded, as you, if you're [allowed to use the dial pad](../PYTHON.md#permission-on-linux). It needs Python 3.11 or later with Pillow and pyusb.

```
python3 linux/softkey.py
```

Your settings then go in `~/.config/softkey/config.toml`.
