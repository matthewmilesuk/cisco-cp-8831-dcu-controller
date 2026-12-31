# Softkey on an ESP32
Runs the dial pad entirely by itself. No server and no computer: just the dial pad, a small board and power. You set it up from a web page on your phone.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/website-dark.png">
  <img alt="The website’s Overview: facts about the board, the dial pad with working keys, what its keys open, a graph of the chip’s temperature, plugins and recent activity. It’s a pretend board, so the readings are made up." src="images/website.png">
</picture>

> **Where it's up to:** early. On a real ESP32-S3-ETH, version 0.1.0 was set up from a phone, joined a home Wi-Fi network and showed its website. It also ran plugins, and stored an update and went back from a bad one. That was all with a *pretend* dial pad. **It hasn't yet been tried with a real dial pad or a network cable.** The [full list](#what-has-been-tested) is below.

## What it does
- **A page of its own:** its name, address and the time, with a clock, timer, stopwatch and world clock out of the box.
- **Plugins in JavaScript,** the same ones as on Linux. Servers and Home Assistant are included, and off until you turn them on. Add your own from a `.zip`, a folder or a link.
- **[A website](#the-website)** with the live screen and working keys. Choose what each key opens, see how the board is doing, and change plugins, Wi-Fi, time and updates.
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
./fetch.sh                      # QuickJS-ng and three small libraries, each checked against a known checksum
idf.py set-target esp32s3
idf.py build
idf.py -p PORT flash
```

If it can't connect, hold **BOOT**, press and let go of **RESET**, then let go of **BOOT**. On the ESP32-S3-ETH you'll need to do this every time after the first, because Softkey takes over the USB. Later versions can go on through the website instead.

This wipes whatever the board was running before. To keep a copy: `esptool.py -p PORT read_flash 0 0x1000000 backup.bin`. Treat that file as private, as it can hold your Wi-Fi password.

## Setting it up
1. **Get it on the network.** With a cable, do nothing. Otherwise the dial pad lists the Wi-Fi networks nearby: see [below](#wi-fi-from-the-dial-pad).
2. **Open the address on the dial pad's screen** in a web browser.
3. **Set a password.** A code appears on the dial pad, to show that it's you who has it.

### Wi-Fi from the dial pad
![Six of the dial pad's pages: a list of networks, typing a password, choosing a symbol, a wrong password, a QR code for a phone, and the address once it has joined](images/wifi.png)

**Up** and **Down** move through the list, and the **centre key** chooses. Then type the password as on an old phone:

| Key | Gives |
| :--- | :--- |
| 2 to 9 | Its letters, then its number. Press 2 twice for `b`. |
| 1 | `. , - _ @ ! ? ' " / : ( )` then 1 |
| 0 | A space, then 0 |
| # | `# $ % & * + = ; < > [ ] { } \ \| ^ ~` and `` ` `` |
| * | Changes between abc, ABC and 123 |
| Hold a key | Its number, straight away |
| Up, Down | Move back and forward |
| Centre key | Keeps this letter now, for two in a row from the same key |

- Only the letter you've just typed is shown. **Show** shows them all.
- **Another network**, at the end of the list, is for one that hides its name.
- If the password is wrong, **Try again** goes back with what you typed still there.
- **Phone** opens a hotspot instead. Point your phone's camera at the code to join it, then choose your Wi-Fi on the page that opens.
- **Bluetooth** is a third way, with a code: see below.
- Networks that want a user name as well, as in many offices and schools, can't be used. Nor can very old security, such as WEP.

**With Bluetooth:** get Espressif's free app, ESP BLE Provisioning, on an iPhone or Android phone. Press **Bluetooth** on the dial pad, scan its QR code in the app, then choose your Wi-Fi there. If you can't scan it, choose the dial pad's name in the app and type the six digits.

- The code is new and random every time, and only ever on the dial pad's screen. It locks what the phone sends, so someone nearby can't read your Wi-Fi password.
- Three wrong codes turn it off. So do five minutes, going back, and joining. It's never on unless you ask for it at the dial pad.
- Only setting up Wi-Fi goes this way. The dial pad can't be used over Bluetooth yet.

To change it later, press **More**, **About**, then **Wi-Fi**. **Password**, beside it, forgets the website's password, after asking for a code. Both can only be done at the dial pad. While you're choosing Wi-Fi, the website and the API see a blank page, not your typing.

If your Wi-Fi can't be reached for a minute, the list comes back, and Softkey carries on trying the network it has. A new one that doesn't work never replaces one that did.

## The website
![On a phone: the Overview, choosing what a key opens, a plugin that needs a look, and the activity list](images/website-phone.png)

| | |
| :--- | :--- |
| **Overview** | The dial pad, live, with keys that work. On a computer you can type on it too: numbers, `*`, `#`, the up and down arrows, Enter for the centre key and Escape for soft key 1. Below it are the chip's temperature, how the network has been, your plugins, and what happened lately. |
| **Keys** | What each key opens. Choose one from the list, or on the drawing of the dial pad. |
| **Plugins** | Turn them on and off, change their settings, and add your own. |
| **Activity** | Alerts, plugin problems, Wi-Fi changes, updates and restarts. |
| **Settings** | Everything else, by subject. |

- It follows your phone or computer between light and dark, and has a layout of its own for phones. It all works from a keyboard.
- **The graph and the activity list are only kept in memory,** so a restart empties them. They go back a day, and 100 things. If there was no reading, there's a gap.
- **Activity never lists which keys were pressed, or anything typed.** It says when Wi-Fi changed, but not its name. It does show the words of alerts, as the dial pad did.
- Nothing is fetched from anywhere else, so it works without the internet. That includes the page on the hotspot. It's 87 KB the first time, and the font, which is over half of that, isn't asked for again.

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
**Check for updates** asks this project's releases on GitHub, and only when you press it, unless you turn on the daily check. The list of versions has to be signed by the owner of this repository, and the file has to match it. There are no releases yet, so for now it says "No updates yet". You can also choose a `softkey.bin` yourself.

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
| [`web/`](web) | The website. No framework and nothing from elsewhere. Colours, sizes and shared parts come from `design.css`, which isn't edited here. What it lacks is in `softkey.css`. |
| [`plugins/`](plugins) | The ones built in, along with [Home Assistant](../plugins/optional/home-assistant) |
| [`tests/`](tests) | See below |

It never changes the dial pad's own firmware. It only sends the screen, backlight, contrast and light commands, and leaves a dial pad alone if it's waiting for new firmware.

## Testing
```
make -f tests/Makefile && python3 -m unittest discover -s tests -p test_host.py     # on this computer, about two minutes
python3 -m unittest discover -s tests -p test_website.py                            # the website, in Chrome
tests/build_qemu.sh && python3 -m unittest discover -s tests -p test_qemu.py        # the real firmware, emulated
build-host/softkey-host 8080 /tmp/softkey                                           # try the website, at http://127.0.0.1:8080
```

These need Pillow, OpenCV (to read the QR code), the DejaVu fonts, OpenSSL and zlib. The website's need Playwright and Chrome. The last needs ESP-IDF's QEMU. Its Bluetooth test also needs `IDF_PATH`, protobuf and cryptography, or is left out. If ESP-IDF's own Python has no Pillow, build with it, then run the tests from another terminal.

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
| Website: password, signing in | ✓ | ✓ | ✓ |
| The website's new look (0.4.0), in Chrome | ✓ | Served, not looked at | **Not yet** |
| History and activity | ✓ | ✓, without a temperature | **Not yet** |
| Adding a plugin from a file | ✓ | ✓ | Through the console |
| Adding from an https link | | ✓ | |
| Settings kept through a restart | ✓ | ✓ | ✓ |
| Storing an update, keeping it, going back | | | ✓ |
| Sending an update through the website | | Refusals only | |
| Checking GitHub for updates, with a stand-in | ✓ | | |
| Finding the W5500 network chip | | | ✓ |
| Finding Wi-Fi networks, setting up from a phone over the hotspot, joining, the website over Wi-Fi | Pretend | | ✓ |
| Choosing Wi-Fi and typing its password on the dial pad, and its QR code | ✓ | Pretend Wi-Fi | **Not yet** |
| Setting up over Bluetooth: its pages, code and limits | ✓ | The real messages, but not by radio | **Not yet** |
| **A network cable** | Pretend | Emulated | **Not yet** |
| **A real dial pad over USB** | | | **Not yet** |
| **A plain N16R8 board, PoE** | | | **Not yet** |

The QR code is read back by a test, but no phone has been pointed at one on a real screen.

## Credits
The website's letters are [Inter](https://rsms.me/inter/), under the [SIL Open Font License](web/OFL-Inter.txt). The dial pad's are [DejaVu Sans Condensed Bold](https://dejavu-fonts.github.io), whose [licence](https://dejavu-fonts.github.io/License.html) allows it. Plugins run in [QuickJS-ng](https://github.com/quickjs-ng/quickjs) (MIT). Storage is [littlefs](https://github.com/littlefs-project/littlefs) (BSD) through [esp_littlefs](https://github.com/joltwallet/esp_littlefs) (MIT). QR codes are made by [Nayuki's generator](https://www.nayuki.io/page/qr-code-generator-library) (MIT). Signatures are checked with [Monocypher](https://monocypher.org) (public domain). Time zones come from the [IANA list](https://www.iana.org/time-zones). The ESP32-S3-ETH's pins are from [Waveshare's circuit diagram](https://files.waveshare.com/wiki/ESP32-S3-ETH/ESP32-S3-ETH-Schematic.pdf).
