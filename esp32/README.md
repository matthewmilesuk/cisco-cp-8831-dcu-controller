# Softkey on an ESP32
Runs the dial pad entirely by itself. No server and no computer: just the dial pad, a small board and power. You set it up from a web page on your phone.

![The website on a phone: the dial pad with working keys, the list of plugins, and a plugin being looked at before it's added](images/website.png)

> **Where it's up to:** early. On a real ESP32-S3-ETH it starts, finds Wi-Fi networks, opens its set-up hotspot, runs plugins, and stores an update and goes back from a bad one. That was all with a *pretend* dial pad. **It hasn't yet been tried with a real dial pad, a network cable or a home Wi-Fi network.** The [full list](#what-has-been-tested) is below.

## What it does
- **A page of its own:** its name, address and the time, with a clock, timer, stopwatch and world clock out of the box.
- **Plugins in JavaScript,** the same ones as on Linux. Servers and Home Assistant are included, and off until you turn them on. Add your own from a `.zip`, a folder or a link.
- **A website** with the live screen and working keys. Choose what each key opens, and change plugins, Wi-Fi, time and updates.
- **Wired or Wi-Fi.** A cable is used first, if the board has a socket and one is plugged in.
- **An API,** so other systems can press keys, show an alert or read the screen.

## Which board
Either of these. The firmware is the same, as it looks for the network socket when it starts.

| | |
| :--- | :--- |
| **ESP32-S3 N16R8 development board** | Wi-Fi only. The cheapest. |
| **Waveshare ESP32-S3-ETH** | Has a network socket as well as Wi-Fi, and can take a power over Ethernet (PoE) board, so one cable does everything. |

It has to be an ESP32-**S3** with **16 MB of flash and 8 MB of octal PSRAM**. An original ESP32 has no USB, and boards with less memory won't start.

## Wiring
The dial pad is an ordinary USB device, so it's four wires to its [USB plug](../HARDWARE.md#usb-cable). Go by the names printed on the board.

| Dial pad | Usual colour | Development board | Waveshare ESP32-S3-ETH |
| :--- | :--- | :--- | :--- |
| 5 V | Red | `5V` | `VBUS` |
| D- | White | `19` | `GP19` |
| D+ | Green | `20` | `GP20` |
| Ground | Black | `GND` | `GND` |

- **Check with a meter first.** Cable colours vary, and 5 V on the wrong wire can destroy the dial pad.
- On many development boards the `5V` pin isn't joined to the USB socket until you bridge a pad marked `IN-OUT`. Check there's 5 V on it.
- Keep the two data wires short, the same length, and twisted together.
- Allow for a 5 V, 1 A supply. Nobody has measured what the dial pad uses yet.
- Never power the dial pad from the board's 3.3 V pin.

> ### ⚠️ Never have USB-C and PoE connected at the same time
> On the ESP32-S3-ETH, the maker's circuit diagram joins the USB-C socket's 5 V straight to the PoE board's 5 V, with nothing between them. With both connected, each pushes current into the other. That could damage the board, the network switch or your computer. **Unplug the network cable before you plug in USB-C.** A network cable that carries no power is fine.

**The USB-C socket shares the dial pad's data wires.** On the ESP32-S3-ETH, and on a development board's socket marked `USB`, GPIO19 and 20 go to both. So unplug the dial pad before connecting a computer there. On a development board, use the other socket, marked `COM` or `UART`, for power and for putting Softkey on.

## Putting it on
You need [ESP-IDF 5.5](https://docs.espressif.com/projects/esp-idf/en/v5.5/esp32s3/get-started/). There's nothing to download yet.

```
. $IDF_PATH/export.sh
cd esp32
./fetch.sh                      # QuickJS-ng, littlefs and Monocypher, each checked against a known checksum
idf.py set-target esp32s3
idf.py build
idf.py -p PORT flash
```

If it can't connect, hold **BOOT**, press and let go of **RESET**, then let go of **BOOT**. On the ESP32-S3-ETH you'll need to do this every time after the first, because Softkey takes over the USB. Later versions can go on through the website instead.

This wipes whatever the board was running before. To keep a copy: `esptool.py -p PORT read_flash 0 0x1000000 backup.bin`. Treat that file as private, as it can hold your Wi-Fi password.

## Setting it up
1. **Get it on the network.** With a cable, do nothing. Otherwise the dial pad shows a hotspot's name and password. Join it with your phone, choose your Wi-Fi, and put its password in.
2. **Open the address on the dial pad's screen** in a web browser.
3. **Set a password.** A code appears on the dial pad, to show that it's you who has it.

To do it again, press **More**, then **About** on the dial pad. **Wi-Fi** opens the hotspot, and **Password** forgets the website's password. Both ask for a code first, and can only be done at the dial pad.

If it can't join your Wi-Fi for a minute, the hotspot comes back, but it keeps the network you saved and carries on trying. A new network that doesn't work never replaces one that did.

## Keeping it safe
- **The website is plain http.** Someone else on your network could read what you type, including the password. Use one you don't use anywhere else. **Never open it to the internet.**
- The password is stored as a slow, salted hash. Wrong ones mean a longer and longer wait.
- It only answers to its own address and name, and ignores requests that come from other websites. If you've given it another name on your network, add it in Settings.
- Settings marked secret, and the Wi-Fi password, are never sent back to the page. They **are** stored unencrypted on the board, so anyone holding it could get them out.
- A plugin can only reach the hosts it lists, even when a server sends it on somewhere else. It has no files and no other access. It's stopped if it uses over 1 MB, or runs for 2 seconds without a break.
- `https` addresses need a certificate from a well-known authority. One you signed yourself is refused. Expiry dates aren't checked.

## The API
Make a key in **Settings > Other systems**. It's shown once.

```
curl -H "Authorization: Bearer sk_…" -d '{"text":"Someone is at the door","seconds":60}' http://192.0.2.10/api/v1/alert
curl -H "Authorization: Bearer sk_…" -d '{"key":"soft2"}' http://192.0.2.10/api/v1/key
curl -H "Authorization: Bearer sk_…" http://192.0.2.10/api/v1/screen > screen.pbm
```

An alert stays until it's sent again with empty `text`, its `seconds` are up, or someone presses the centre key on the home page. Key names are in [Writing a plugin](../plugins/README.md#what-the-app-sends), plus `soft1` and `ok`. A key can do what someone standing at the dial pad can, apart from Wi-Fi and the password.

## Updates
**Check for updates** asks this project's releases on GitHub, and only when you press it, unless you turn on the daily check. The list of versions has to be signed by the owner of this repository, and the file has to match it. **The signing key hasn't been made yet, so for now it says updates aren't set up.** You can also choose a `softkey.bin` yourself.

The board keeps two copies of the program. A new one has to run for half a minute and be reachable, or the one before comes back. Settings and plugins are kept.

## Plugins
The same as [everywhere else](../plugins/README.md), with these differences:
- Only ones with a `"script"` work. Ones that run a program need a computer.
- Eight can be on at once. An alert's `sound` does nothing, as there's no speaker.
- `"setting:KEY"` in `hosts` also works for a `lines` setting. Each line then gives a host, with or without `Name =` in front.

## How it's put together
| | |
| :--- | :--- |
| [`core/`](core) | Everything that matters, in plain C++ that also runs on a computer: pages, keys, plugins, the website's addresses, Wi-Fi decisions |
| [`main/`](main) | The board: network, USB, storage, the web server |
| [`web/`](web) | The website. No framework and nothing from elsewhere. |
| [`plugins/`](plugins) | The ones built in, along with [Home Assistant](../plugins/optional/home-assistant) |
| [`tests/`](tests) | See below |

It never changes the dial pad's own firmware. It only sends the screen, backlight, contrast and light commands, and leaves a dial pad alone if it's waiting for new firmware.

## Testing
```
make -f tests/Makefile && python3 -m unittest discover -s tests -p test_host.py     # on this computer, about 30 seconds
tests/build_qemu.sh && python3 -m unittest discover -s tests -p test_qemu.py        # the real firmware, emulated
build-host/softkey-host 8080 /tmp/softkey                                           # try the website, at http://127.0.0.1:8080
```

These need Pillow, the DejaVu fonts, OpenSSL and zlib. The second needs ESP-IDF's QEMU. If ESP-IDF's own Python has no Pillow, build with it, then run the tests from another terminal.

**A real board without a dial pad:** this build has a pretend one, and keeps the console on the USB socket. Its commands are at the top of [`pad_pretend.cpp`](main/pad_pretend.cpp).

```
idf.py -B build-trial -DSDKCONFIG=build-trial/sdkconfig -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.trial" -p PORT flash monitor
```

### What has been tested
| | Computer | QEMU | Real ESP32-S3-ETH |
| :--- | :---: | :---: | :---: |
| Pages, keys, questions, alerts | ✓ | ✓ | Some |
| Plugins, and their limits | ✓ | ✓ | ✓ |
| Home Assistant and Servers, against stand-ins | ✓ | Home Assistant | |
| Website: password, login, adding a plugin | ✓ | ✓ | Through the console |
| Adding from an https link | | ✓ | |
| Settings kept through a restart | ✓ | ✓ | ✓ |
| Storing an update, keeping it, going back | | | ✓ |
| Sending an update through the website | | Refusals only | |
| Checking GitHub for updates, with a stand-in | ✓ | | |
| Finding the W5500 network chip | | | ✓ |
| Finding Wi-Fi networks, opening the hotspot | Pretend | | ✓ |
| **Joining Wi-Fi, using the hotspot, a network cable, internet time** | Pretend | Cable | **Not yet** |
| **A real dial pad over USB** | | | **Not yet** |
| **A plain N16R8 board, PoE** | | | **Not yet** |

## Credits
The screen's letters are [DejaVu Sans Condensed Bold](https://dejavu-fonts.github.io), whose [licence](https://dejavu-fonts.github.io/License.html) allows it. Plugins run in [QuickJS-ng](https://github.com/quickjs-ng/quickjs) (MIT). Storage is [littlefs](https://github.com/littlefs-project/littlefs) (BSD) through [esp_littlefs](https://github.com/joltwallet/esp_littlefs) (MIT). Signatures are checked with [Monocypher](https://monocypher.org) (public domain). Time zones come from the [IANA list](https://www.iana.org/time-zones). The ESP32-S3-ETH's pins are from [Waveshare's circuit diagram](https://files.waveshare.com/wiki/ESP32-S3-ETH/ESP32-S3-ETH-Schematic.pdf).
