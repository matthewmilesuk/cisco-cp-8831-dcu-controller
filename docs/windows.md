# Windows
**A plan, not an app yet.** Nothing here has been tried on a Windows PC.

## In short
**Leave the USB cable out of it.** Plug the dial pad into an ESP32 board and let Windows talk to the board:

1. **Nothing on Windows at all.** The board runs its own pages: clock, servers and so on. Your PC doesn't need to know.
2. **A small app over the network**, for the things only your PC can do: volume, microphone mute and what's playing.
3. **The same app over [Bluetooth](bluetooth.md)**, for a PC that isn't on the same network.

None of these need a driver. USB straight into a Windows PC stays possible for people who can install one, but it shouldn't be the main way.

Things marked † are from general knowledge and weren't checked against official documents.

## Why USB is awkward
Windows only lets an ordinary program use a USB device if a suitable driver is attached to it. There are three ways to get one without installing anything:

| Way in | The dial pad |
| :--- | :--- |
| **WinUSB**, for unusual devices. Windows 8 and later attach it [by themselves](https://learn.microsoft.com/en-us/windows-hardware/drivers/usbcon/automatic-installation-of-winusb), if the device says "WINUSB" in a special descriptor. | Almost certainly doesn't say it. It was made to be plugged into a phone. |
| **HID**, for keyboards, mice and gadgets like them. No driver needed. † | It calls itself a "HID Mouse", but that name comes from Texas Instruments' example code. Linux only finds a serial port on it, which suggests the screen part isn't HID. |
| **Serial port.** Windows 10 and later have a driver. † | It has one, but only for a text console. It isn't known to give key presses, and it can start firmware update, so we leave it alone. |

We can't add the descriptor, because it lives in the dial pad's firmware and Softkey never changes that.

That leaves installing a driver. Microsoft's own WinUSB can be used, but it needs [a small settings file (INF) and a signed catalogue](https://learn.microsoft.com/en-us/windows-hardware/drivers/usbcon/winusb-installation). Adding a driver to Windows needs an administrator. † Signing it properly means a paid certificate and an account with Microsoft. † Free tools such as Zadig get round that by making a certificate and trusting it on your PC †, which is a lot to ask of someone for a dial pad.

**This is still partly a guess**, because nobody has written down the dial pad's descriptors. V02 and V03 have a different chip and could differ. Checking takes five minutes: see below.

### Could the board pretend to be a friendlier USB device?
Not a single ESP32-S3. Its one USB controller is busy being the computer that the dial pad is plugged into. † Many boards do have a second socket with a serial chip on it. The [Softkey link](../protocol/link.md) could run over that with a small addition to mark where each frame starts, and some of those chips need no driver. † It's a fair backup for a PC with neither network nor Bluetooth.

## The choices
| | Admin rights | Works today on the PC | Effort | |
| :--- | :--- | :--- | :--- | :--- |
| **Board on its own** | No | Nothing to install | None beyond the board | **Start here** |
| **App, over the network** | No | Needs the app | 1 to 2 weeks | **Then this** |
| **App, over Bluetooth** | No, as far as we know | Needs the app, and pairing | 1 week more | Later |
| **Bluetooth keyboard** | No | Volume and play, but no microphone mute | A few days, all on the board | A nice extra |
| **App, over USB with a driver** | Once, to install it | Needs the app and the driver | 1 week more, and the signing | Only if people ask |

The efforts are rough guesses for one person, and don't include the board's own software.

### Why the network before Bluetooth
- The app connects **out** to the board. Windows' firewall usually only asks about programs that wait for connections, so there's no prompt. †
- The board needs its network side anyway, for its web page.
- One board can serve several computers, further away, with no pairing.
- It can use the same packet format, so little is wasted when Bluetooth is added.

It must have a login and encryption. Key presses and microphone control shouldn't cross the network in the open.

## The app
Small, and in the notification area by the clock. It doesn't need to be a copy of the Mac app, because the board already does the pages.

- Volume and microphone mute for the whole PC, which an ordinary user can change. † It can read the real state back, so **the mute light tells the truth**. That's the main reason to have an app at all.
- Now Playing.
- Later, plugins that need to run on the PC.

It should run from a folder in your own account, with no installer that asks for an administrator. Two things to be open about:
- Windows will warn about an app that isn't signed. †
- A work PC may block unknown apps completely. That's its owner's choice and we shouldn't try to get round it. The board on its own still works.

What to write it in is best decided after the first step. C# gets to sound, Bluetooth and the notification area most directly. † Python could share code with Linux, but makes a bigger download.

## First step
**Find out what the dial pad says it is**, before writing anything:

1. On Linux, with each of V01, V02 and V03: `lsusb -v -d 1cbe:0009`. Look at `bInterfaceClass` for interface 0. `255` means the guess above is right. `3` means HID, and Windows USB may be easy after all.
2. Plug it into a Windows PC, signed in as a standard user. In Device Manager, see what it's listed under and if anything has a yellow mark. Don't install anything, and don't open its serial port.
3. Add the result to `HARDWARE.md`.

If it's `255`, go ahead with the board. Then the next step is a tiny Windows program, run as a standard user, that connects to the board over the network, shows a test page and prints key presses. If that works, the rest is ordinary app work.
