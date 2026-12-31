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

## Now: real hardware
V01, V02 and V03 units are on their way. For each one:

- [ ] Does macOS let the app open it, and what is its USB ID?
- [ ] Do the screen, contrast, backlight and all 23 keys behave as expected?
- [ ] Which byte is red for the lights?
- [ ] Is the screen readable with the backlight off?
- [ ] What happens when the cable is really pulled, and when the Mac really sleeps?
- [ ] How much power does it use?
- [ ] Write up what differs between versions

## Next: more for servers
- [ ] Try it for real on a server and a Raspberry Pi
- [x] Confirm steps: a plugin can have Softkey ask for a code before a key does anything disruptive
- [ ] A plugin that uses them, such as for restarting a service
- [x] A proper package for Debian and Raspberry Pi OS, which you build yourself for now
- [x] More health checks: ZFS pools, software RAID and temperatures
- [ ] Settings from another computer, without editing a file

## Next: more for the Mac app
- [ ] Downloads on the releases page
- [ ] Adding a plugin from a link, as well as a folder
- [ ] Better mute for calls
- [ ] Confirm steps, as on Linux
- [ ] Home Assistant plugin: rooms, scenes and sensors
- [ ] Calendar plugin: what's next, and how long until it starts

## Later: no computer needed
An ESP32 version. The dial pad plugs into a small board that joins the network, with a web page for setting it up.

- [ ] Prove an ESP32-S3 can run the dial pad. The original ESP32 can't, as it has no USB.
- [ ] Act as a network link first, so Softkey elsewhere can draw the pages
- [ ] Then a few pages of its own, a web page with a login, and updates over the network
- [ ] A version powered over Ethernet, so one cable does everything
- [ ] A 3D printable stand

## Maybe
- Using the phone's wired microphones
- More than one dial pad on a computer
- Windows

## Not planned
- **Changing the dial pad's firmware.** It works well as it is, and a mistake could leave it dead.
- **Anything that needs an account or the cloud.** Plugins can use online services if you choose, but Softkey itself won't.
