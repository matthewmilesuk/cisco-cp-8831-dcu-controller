# Softkey
**Turn the dial pad from an old Cisco conference phone into a screen and keypad for your computer.**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-dark.png">
  <img alt="The Softkey app’s Overview, with facts about the Mac, the dial pad, what its keys open, and a graph of how busy the Mac is. The readings are made up for the picture." src="docs/images/overview.png">
</picture>

The Cisco 8831 conference phone has a separate dial pad on a cable: a crisp 396 x 162 backlit screen, 23 proper keys and a couple of lights. Inside, it's an ordinary USB device. Softkey gives it a new job on your desk or in your rack, showing the time, your servers or your music, with real keys to press.

> **Where it's up to:** early, and moving quickly. Mark's original Python driver was built on a real V01 dial pad. The fixes made to it here, the Mac app, the Linux service and the ESP32 version have so far only been tested with a pretend one. V01, V02 and V03 units are on their way.

## Why bother?
- **It's good hardware going to waste.** These were built for boardrooms and end up in skips when the phones are replaced. Spare dial pads can be found for a few pounds, and nothing at that price has a screen and keys this nice.
- **Some things deserve a screen of their own.** Is the server up? Is my microphone off? How long is left? You shouldn't have to find a window for that.
- **Servers have no face.** A box in a cupboard could show its address and say what's wrong with it, without anyone fetching a monitor.
- **Real keys are better for some jobs.** Mute is one. You can find it without looking.
- **It should belong to you.** No account, no cloud, no firmware changes, and no admin rights to run it. Everything is here to read and change.

## What you can do with it
| | |
| :--- | :--- |
| **[Mac app](mac/README.md)** | A native app for Apple silicon. Clock, timer, stopwatch, world clock and your Mac's address out of the box, and the volume and mute keys work from any page. |
| **[Linux service](linux/README.md)** | Gives a server a face: its name, address and health, with nothing to set up. |
| **[ESP32 version](esp32/README.md)** | Needs no computer. The dial pad plugs into a small board, and you set it up from a web page. |
| **[Plugins](plugins/README.md)** | Everything else is optional. Servers, Now Playing, Home Assistant and, on the Mac, Calendar are included, and you can write your own in JavaScript or any other language. The JavaScript ones run on Mac, Linux and the ESP32. |
| **[Python driver](PYTHON.md)** | One small file, for your own project. |
| **[Simulator](PYTHON.md#trying-it-without-the-hardware)** | Try all of it without owning a dial pad. The Mac app has one built in too. |

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/plugins-dark.png">
  <img alt="The Plugins area, with Clock and This Computer under Basics, and Home Assistant, Now Playing, Servers and Calendar under Optional" src="docs/images/plugins.png">
</picture>

## Getting started
1. **Find a dial pad.** Look for `CP-8831-DCU-S`, or a whole 8831 phone. Check the USB plug is still on the cable. [More on the hardware and versions](HARDWARE.md). [What's inside](docs/board.md).
2. **Connect it.** It has a male micro USB plug, so you'll need an adapter or a [small cable job](HARDWARE.md#usb-cable).
3. **Choose your software.** On a Mac, [build the app](mac/README.md#building). On a server or Raspberry Pi, [install the service](linux/README.md). With no computer at all, use [an ESP32](esp32/README.md). To make something of your own, start with [the Python driver](PYTHON.md).

No dial pad yet? Do step 3 anyway and use the pretend one.

## How it fits together
```mermaid
flowchart LR
    P1[Clock] <--> App
    P2[Servers] <--> App
    P3[Your plugin] <--> App
    App[Softkey for Mac or Linux<br>lays out pages, handles keys] <--> Kit[Driver<br>speaks the protocol]
    Kit <-->|USB| Pad[Dial pad]
    Kit <--> Sim[Pretend dial pad]
```

- **A plugin says what to show, not how.** It sends "Plex is down" and the app lays that out for the screen, so every page looks right and plugins stay short.
- **Each plugin is its own program.** If one crashes, only that one stops.
- **Only changes are sent.** The screen is redrawn a row at a time, and comes back by itself after sleep or a pulled cable.
- **One set of rules.** The Mac app's driver and the Python one, which Linux uses, are both tested against the same [exact bytes](protocol/vectors), taken from the original driver.

## Roadmap
**Now:** test all three hardware versions. **Next:** more plugins, downloads, and safe ways to restart things from the keys. **Also being built:** an ESP32 version with a web page, so it needs no computer at all.

[See the full roadmap](ROADMAP.md)

## Helping out
Ideas, plugins and test results are all welcome, especially from anyone with a V02 or V03. If you're changing code, start from the `dev` branch and run the tests:

```
python3 -m unittest discover tests      # the driver, simulator and Linux service
mac/scripts/test.sh                     # the Mac app
```

Please keep addresses, names and keys out of anything you share. Plugins should ask for those as settings.

## Safety
- Softkey never changes the dial pad's firmware, on purpose. A failed update could leave it dead.
- A plugin that is a program can do anything any other program can. One in JavaScript is held to the places it lists, and has no way to open your files. Only turn on ones you trust.
- Nothing proves who is pressing the keys, so anything disruptive should ask first. [More security notes](PYTHON.md#security-notes).

## Thanks
This is a fork of [mark-desborough/cisco-cp-8831-dcu-controller](https://github.com/mark-desborough/cisco-cp-8831-dcu-controller). Mark took the dial pad apart, worked out how to talk to it and shared the lot. None of this would exist without that work.

Much of the code added in this fork was written with Claude, an AI model made by Anthropic.

[MIT licence](LICENSE). Not connected with or approved by Cisco. Cisco's names belong to Cisco and are only used here to say which hardware this works with.
