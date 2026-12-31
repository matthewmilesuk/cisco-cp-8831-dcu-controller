# Bluetooth
> **Setting up the ESP32 version's Wi-Fi over Bluetooth is built.** See [Setting up Wi-Fi](#setting-up-wi-fi). It hasn't been tried on a real board or phone yet. The rest of this page is still a design.

**A design, not a feature yet.** The dial pad plugs into a small ESP32-S3 board, and the board talks to your computer by Bluetooth. The [packet format](../protocol/link.md) is written and tested with a pretend radio. Nothing here has been tried on a real board, dial pad or computer.

## In short
- Bluetooth can work, in two ways: as a **plain keyboard** with no app, or as a **link for the Softkey app**.
- It's quick enough. A usual page should take a fraction of a second, and a clock tick far less.
- The **network should come first**. It needs no pairing, serves several computers and uses the same packet format. Bluetooth is for a computer that isn't on the same network, or where you'd rather keep it off the network.
- The keyboard mode can't mute your microphone reliably, which is one of the best uses for the dial pad. That needs the app.

The ESP32-S3 has Bluetooth Low Energy only, not the older Classic kind, so it can't pretend to be a headset. Everything below is Low Energy.

Things marked † are from general knowledge and weren't checked against official documents. Test those first.

## Without an app: a Bluetooth keyboard
The board says it's a keyboard with media keys. Any computer or phone can pair with it, and nothing is installed. The board draws the screen by itself, so it shows its own pages (clock, servers) and not what your computer is doing.

| Key | Sends |
| :--- | :--- |
| 0 to 9, `*`, `#`, up, down, centre | The same keys. The centre one is Return. |
| Volume up and down | The media keys for volume |
| Call | Play or pause |
| Mute | Mutes the **speakers**. See below for the microphone. |
| Soft keys | F13 to F16, which you can give a job in your own shortcuts |

| | Volume, play | Numbers and arrows | Soft keys | Microphone mute |
| :--- | :--- | :--- | :--- | :--- |
| **macOS** | Yes † | Yes † | Yes, once you set up shortcuts. F14 and F15 may change the brightness. † | No standard key that we know of † |
| **Windows 11** | Yes † | Yes † | Needs another program to use them † | [No](https://learn.microsoft.com/en-us/answers/questions/5860057/windows-support-for-usb-hid-hutrr110-system-microp), as of April 2026 |
| **Linux** | Yes, on a desktop † | Yes † | Yes, in most desktops † | Perhaps, on a recent kernel and desktop † |
| **iPhone** | Yes † | Yes † | Little use † | No † |

### What it doesn't do well
- **Microphone mute.** There is a standard "mute the microphone" key, but a Microsoft forum moderator says Windows doesn't act on it. They suggest behaving like a phone headset instead. That might work in Teams, but it's a guess over Bluetooth Low Energy, and apps differ. A shortcut such as Teams' own only works in that one app. Worst of all, the board can't find out whether the microphone is really off, so **its light could be wrong. It should not show one in this mode.**
- **It types into whatever is in front.** Press 5 and a 5 appears in your document. Number keys should be off unless you ask for them.
- **iPhone:** the on-screen keyboard hides while a keyboard is connected. † So offer a "media keys only" choice, which should avoid it.
- **One computer at a time.** You choose which from the dial pad.

## With the app: the Softkey link
The app draws pages and hears keys exactly as it does over USB. Only the last step changes.

### The service
| | UUID | |
| :--- | :--- | :--- |
| Service | `56fda242-8f20-4a4c-b3b9-2dfa7d592e1d` | |
| To the board | `56fda243-…` (the rest the same) | Write without response |
| From the board | `56fda244-…` | Notify |

Each write or notification is one [frame](../protocol/link.md). Both need an encrypted connection made with a passkey, including switching notifications on, as those carry what you press.

**Why not simply send the 64-byte packets?** It would work, but each row wastes 14 bytes and most rows are nearly empty or match the one above. Squashing them costs about 40 lines of code.

### Sizes
Measured with pages from the Linux app, in frames of up to 244 bytes:

| | Rows | As USB packets | On the link | Frames |
| :--- | ---: | ---: | ---: | ---: |
| Blank screen | 162 | 10,368 | 7 | 1 |
| Home, tiles, bars or clock, drawn in full | 162 | 10,368 | 2,200 to 3,300 | 10 to 15 |
| Home, one minute later | 11 | 704 | 288 | 2 |
| A bar moves | 18 | 1,152 | 462 | 3 |
| Big clock, one minute later | 47 | 3,008 | 1,209 | 6 |
| A dithered picture | 162 | 10,368 | 8,521 | 40 |
| Random dots, the worst there is | 162 | 10,368 | 8,789 | 41 |

### Speed
Estimates, not measurements. Bluetooth sends in bursts at a regular interval that the computer decides. How many frames fit in a burst also depends on the computer.

| | 15 ms, 8 a burst | 15 ms, 4 a burst | 30 ms, 4 a burst |
| :--- | ---: | ---: | ---: |
| A few changed rows (2 frames) | 15 ms | 15 ms | 30 ms |
| A usual page (15 frames) | 30 ms | 60 ms | 120 ms |
| The worst page (41 frames) | 90 ms | 165 ms | 330 ms |

- Double those if Wi-Fi is busy on the same board, and allow more in a crowded room.
- The best the radio could do is about 1.4 Mbit/s, by adding up the time each packet takes. Espressif [measured 1.35](https://docs.espressif.com/projects/esp-faq/en/latest/software-framework/bt/ble.html) between two of these boards, so the sums are about right. A computer is likely to be slower than that.
- The board's own USB connection to the dial pad could turn out to be the slow part. If the dial pad only takes one packet each millisecond, a full screen takes 162 ms whatever we do. Measure that first.
- It's fine for pages. It isn't for video.

### Pairing and security
Without care, someone nearby could draw on your screen or read your key presses. So:

1. **Pairing is off until you turn it on at the dial pad**, by holding a key. It turns off after two minutes or one success.
2. **The dial pad shows six digits and you type them into the computer.** They're new and random every time. That proves you can see the screen, and stops anyone in the middle.
3. **No digits, no access.** Some devices offer to pair without them. The board refuses those (in Bluetooth terms: Secure Connections only, bonding, and protection from a person in the middle required for every read, write and subscription).
4. **The computer is remembered**, so this happens once. The board keeps a short list, and forgetting one is done at the dial pad or its web page.
5. **Only four kinds of message exist**: rows, backlight, contrast and lights. The board builds the USB packets itself, so nothing sent by Bluetooth can reach the dial pad's firmware update.
6. **The board's Bluetooth name gives nothing away**: "Softkey" and two characters, not whose it is or where.

What's left: someone who takes the board could read its saved keys from the chip, unless its storage is encrypted. A paired computer is trusted completely, like one with the cable plugged in. And anyone can jam a radio.

If the board forgets a computer but the computer remembers the board, connecting fails until you remove it in the computer's own Bluetooth settings. The app should say so in plain words.

### Several computers nearby
- Only paired computers can connect at all.
- **One computer has the dial pad at a time.** Others that connect are told it's in use and wait. They see no keys and draw nothing.
- You switch from the dial pad: hold a key, and pick a computer from a list. Not first come, first served, or your laptop could take it when you walk in.
- Espressif suggests [no more than three connections](https://docs.espressif.com/projects/esp-faq/en/latest/software-framework/bt/ble.html) for the original ESP32. Start with that limit here, or connect one at a time.
- The two modes should be a setting, one or the other. Otherwise a computer running the app would also get a keyboard typing numbers.

### Sharing the radio with Wi-Fi
The S3 has one 2.4 GHz radio, and Wi-Fi and Bluetooth [take turns](https://docs.espressif.com/projects/esp-idf/en/stable/esp32s3/api-guides/coexist.html). With both connected, each gets about half the time. That's supported and fine for this.

- When the board makes **its own Wi-Fi network**, such as for first setup, Espressif lists Bluetooth alongside it as unstable. So turn Bluetooth off during setup.
- **The Ethernet board avoids the problem.** With the network on a cable, Bluetooth has the radio to itself. It's the better choice if you want both.
- Both together also use more memory. Measure it with plugins running before promising it.

## Setting up Wi-Fi
This part is built, in [the ESP32 firmware](../esp32/README.md#wi-fi-from-the-dial-pad). It uses [Espressif's own way of doing it](https://docs.espressif.com/projects/esp-idf/en/stable/esp32s3/api-reference/provisioning/provisioning.html), so their free phone app works, and their code for other apps does too. It has nothing to do with the link above, and is never on at the same time.

| | |
| :--- | :--- |
| Name | `PROV_Softkey-` and four characters |
| Service | `1775244d-6b43-439b-877c-060f2d9bed07` |
| `prov-session`, `ff51` | Proves the code and agrees a key |
| `prov-scan`, `ff50` | Lists the networks nearby |
| `prov-config`, `ff52` | Sends the name and password, then asks how it went |
| `prov-ctrl`, `ff4f` | Starts again after a failure |
| `proto-ver`, `ff53` | `{"prov":{"ver":"v1.1","sec_ver":2,"sec_patch_ver":1,"cap":["wifi_scan"]}}`. The only one that answers without the code. |

The rest of each address is the service's: `prov-session` is `1775ff51-6b43-439b-877c-060f2d9bed07`. The QR code is `{"ver":"v1","name":"PROV_Softkey-1234","username":"wifiprov","pop":"123456","transport":"ble"}`, where `pop` is the code.

**How it's kept safe**
- **Security version 2 only.** The code is proved with SRP6a, which never sends it, and can't be guessed from a recording. Everything after that is AES-256-GCM. Versions 0 (nothing) and 1 aren't in the firmware.
- **The code** is six random digits, new each time it's turned on, and is only on the dial pad's screen. The website's picture of the screen is blank meanwhile. It isn't logged.
- **Three wrong codes** turn Bluetooth off. That's a 3 in a million chance for a guesser, each time someone turns it on. A person nearby could use this to be a nuisance, but not to get in.
- **It's only turned on at the dial pad**, and goes off after five minutes, when you go back, or eight seconds after joining. Then Bluetooth is shut down.
- A network that doesn't work never replaces one that did.

**Why not [Improv](https://www.improv-wifi.com/ble/)?** It's simpler and works from a web page. But its page describes the Wi-Fi password being sent as it is, with no mention of encryption. Someone nearby could pick it up.

## In each app
### Mac
A second `Connection`, using Apple's CoreBluetooth. Nothing above it changes.
- macOS asks once whether Softkey may use Bluetooth. The app needs a sentence in its `Info.plist` to say why (`NSBluetoothAlwaysUsageDescription`), or it's stopped at once. † Ask only when someone chooses Bluetooth, never at first launch. If they said no, point to Privacy & Security > Bluetooth.
- The app isn't signed with a developer account, so macOS may ask again after each update. † Worth testing early.
- Using the protected service makes macOS show its own box for the six digits. † The app doesn't handle them.
- Ask for the frame size with `maximumWriteValueLength(for: .withoutResponse)`, and wait for `canSendWriteWithoutResponse`. †
- No admin rights. † About 200 lines, plus a page to choose the board.

### Linux
Through BlueZ, the usual Bluetooth service, over D-Bus.
- The simplest way is the `bleak` library, which also covers Windows and Mac. † It would be an extra dependency, only needed for Bluetooth.
- Pair once with `bluetoothctl`, which asks for the digits. That suits a server with no screen.
- The `softkey` user may need to be allowed to use Bluetooth, which the installer could do. † The service's own limits need checking too.
- **Few servers have Bluetooth**, and a virtual machine or container rarely does. Use the network or USB there.

### Windows
Through Windows' own Bluetooth functions (WinRT). Microsoft says [ordinary desktop programs can use them](https://learn.microsoft.com/en-us/windows/uwp/devices-sensors/bluetooth-dev-faq), and since Windows 10 an app can connect without pairing first. Ours will need pairing, because the board insists.
- No driver, and no admin rights as far as we know. † The documents don't mention admin rights either way.
- Pair in Windows Settings, or from the app. Setting [`MaintainConnection`](https://learn.microsoft.com/en-us/windows/apps/develop/devices-sensors/gatt-client) asks Windows to reconnect whenever the board is near.
- A work computer may have Bluetooth, or pairing, turned off by its owner.

See [the Windows plan](windows.md) for where this fits.

## What to try first
With a board and no dial pad, in this order. Each is an hour or two, and any of them could change the plan.

1. Pair a Mac, a Windows PC and a Linux machine with a test service that needs a passkey. Does each ask for the digits, and does each reconnect after a restart?
2. Send 41 frames, and time it on each. Then again with Wi-Fi busy.
3. Does a standard user on Windows manage all of that?
4. With a dial pad: how fast can the board fill its screen?
