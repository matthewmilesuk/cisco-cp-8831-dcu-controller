# Roadmap
Where Softkey is going, roughly in order. There are no dates, as this is a spare-time project. Things may move as we learn more, especially once the real hardware is on the desk.

## Done
- [x] Faults in the original driver fixed: keys lost or repeated, screens not coming back after sleep, unplugging not noticed, Ctrl+C ignored
- [x] A simulator, so nobody needs the hardware to take part
- [x] A native Mac app with plugins, a hardware tester and a guide to making plugins
- [x] Clock, world clock, timer, stopwatch and This Computer
- [x] Volume and mute keys that work from any page
- [x] Dark when idle, locked or asleep
- [x] Optional plugins: Servers and Now Playing
- [x] Linux: the same plugins, as a background service that isn't root
- [x] Linux: a home page with the machine's name, address and health, with no setup
- [x] Mac: plugins written in JavaScript, which can only connect to the places they list
- [x] Mac: adding a plugin from a link, as well as a folder

## Now: real hardware
V01, V02 and V03 units are on their way. For each one:

- [ ] Does macOS let the app open it, and what is its USB ID?
- [ ] Do the screen, contrast, backlight and all 23 keys behave as expected?
- [ ] Which byte is red for the lights?
- [ ] Is the screen readable with the backlight off?
- [ ] What happens when the cable is really pulled, and when the Mac really sleeps?
- [ ] How much power does it use?
- [ ] Measure the [plug inside](docs/board.md), and the space around it
- [ ] A [teardown](docs/teardowns.md) of each version, and a write-up of what differs

## Next: more for servers
- [x] Try it on a real Debian server, with a pretend dial pad
- [ ] Try it on a Raspberry Pi
- [x] Confirm steps: a plugin can have Softkey ask for a code before a key does anything disruptive
- [ ] A plugin that uses them, such as for restarting a service
- [x] A proper package for Debian and Raspberry Pi OS, which you build yourself for now
- [x] More health checks: ZFS pools, software RAID and temperatures
- [ ] Settings from another computer, without editing a file

## Next: more for the Mac app
- [ ] Downloads on the releases page, once it has been tested with a real dial pad
- [x] An Overview, with the dial pad, live readings and how your servers have been
- [ ] Better mute for calls
- [x] Confirm steps, as on Linux
- [x] The Home Assistant plugin, tested with a pretend one so far
- [ ] Home Assistant, for real
- [x] Mac: one look for every screen, light and dark, with colours shared with the ESP32's website
- [x] Calendar plugin: what's next, and how long until it starts. Tested with made-up events so far.

## Next: updates, on every version
- [x] Check for Updates on the Mac and ESP32, which looks at this project's releases and only when you ask, unless you turn on a daily check
- [x] Signed updates, so only a real one can be installed
- [x] Mac: updates itself, with no administrator needed
- [x] Linux: says when there is one, with one command to install it
- [x] ESP32: a button on its website, and back to the old one if the new one doesn't start
- [ ] Tried with a first release, once the real hardware has been tested

## Now: no computer needed
[An ESP32 version](esp32/README.md). The dial pad plugs into a small board that joins the network, with a web page for setting it up. So far it runs on a real board with a pretend dial pad.

- [x] Plugins run on the chip itself
- [x] Pages, plugins and keys, with nothing else needed
- [x] A website with a login: plugins, settings, Wi-Fi and updates
- [x] An Overview on it, with the chip's temperature and a list of what has happened
- [x] Runs on a real Waveshare ESP32-S3-ETH
- [ ] A real dial pad plugged into it
- [x] Joining a real Wi-Fi network, set up from a phone
- [x] Setting up Wi-Fi on the dial pad itself, with its screen and keys, or a hotspot with a QR code (with a pretend dial pad so far)
- [x] Setting up Wi-Fi by Bluetooth, with a code from the dial pad's screen (emulated so far)
- [ ] Using its network socket
- [ ] A plain ESP32-S3 board, with Wi-Fi only
- [ ] Bluetooth, for the apps ([design](docs/bluetooth.md))
- [ ] Powered over Ethernet, so one cable does everything
- [ ] A 3D printable stand, or fitting it inside the case

## Maybe
- Using the phone's wired microphones
- More than one dial pad on a computer
- Windows ([what we know so far](docs/windows.md))

## Not planned
- **Changing the dial pad's firmware.** It works well as it is, and a mistake could leave it dead.
- **Anything that needs an account or the cloud.** Plugins can use online services if you choose, but Softkey itself won't.
