# cisco-cp-8831-dcu-controller
Using the Cisco 8831-dcu as a cheap display and keypad for your project:
![example screen](./pictures/unit02_dot_graphics_thumb.jpg)

## Hardware Revisions
Currently this applies to the V01 model (`CP-8831-DCU-S-V01`). It contains a Texas Instruments `LM3S5R31 ARM Cortex-M3` microcontroller.

The V02 and V03 model switches a ST (STMicroelectronics) microcontroller. A `STM32F401` in both versions I have observed.

As far as I can tell the communication protocol is identical. The USB device/vendor ID may be different.

## Getting started
```
pip install -r requirements.txt      # needs Python 3.10 or later
python3 example/system_info.py
```

`cisco_8831_dcu.py` is the whole driver, and starts with a short example of its own.

## Mac app
There's an app for Apple silicon Macs in [`mac/`](mac/README.md), with [plugins anyone can write](mac/PLUGINS.md).

## USB Cable
I believe this is the biggest hurdle that has stopped anyone casually poking this device:
- The stock USB connection is a male MicroUSB. The sort I would most commonly associate with a 2010 era phone charger.
- Within the unit it connects with a JST connector (The cable end says HR 12). It is 1cm wide with 5 pins (5v, data+ and data-,ground, shield).
- A molded grommet is attached to the cable and screwed down at the entry-point into the case.
- Within my sheath the cable is colour-coded well. Red/Black/Green/White + outer shield

The best (cheapest) method I have used is to take a regular USB-A cable and splice it onto the end that would plug into the 8831 base unit.
- An adapter for plugging this isn't a regular PC is not common (i.e a reverse USB OTG) cable. 
- There appears to be a "USB 2.0 Male to Micro USB Female Connector Adapter" which would most likely work.
- The "USB-A male to USB-A male" does have some uses, but feels like a power extension cord with 2 male sockets (most use cases it is a bad idea).

### USB Device Permission
By default only root can open the device. This lets one group in as well, so the program using the screen does not need to run as root:

```
sudo groupadd --system dcu
sudo usermod -aG dcu YOUR_USER      # log out and in again afterwards
```

Save the rules below, then reload with `sudo udevadm control --reload && sudo udevadm trigger`.

```
#/etc/udev/rules.d/99-lcd-keypad.rules
#Product: Composite HID Mouse and CDC Serial Example (the dcu group has read/write)
SUBSYSTEM=="usb", ATTRS{idVendor}=="1cbe", ATTRS{idProduct}=="0009", MODE="0660", GROUP="dcu"

#Product: Device Firmware Upgrade (root only)
SUBSYSTEM=="usb", ATTRS{idVendor}=="1cbe", ATTRS{idProduct}=="00ff", MODE="0600"
```

### Security notes
- Anyone who can open the device can read every key pressed and draw anything on the screen. That is why the rule names a group and does not use `MODE="0666"`.
- The unit also appears as a serial port (`/dev/ttyACM0`) with a console that needs no password. Its `bdfu` command starts firmware update mode. On most systems the `dialout` group can open it, so be careful who is in that group.
- Nothing proves who is pressing the keys. If a key does something disruptive, ask for confirmation first.
- The last picture stays on the screen after your program ends. Call `dcu.lcd.clear()` first if it should not.
- `1cbe:0009` is Texas Instruments' ID for its example code, so another TI based gadget may have it too.

## Trying it without the hardware
`simulator.py` stands in for the USB device and draws the screen to an image. It needs no DCU, only the packages in `requirements.txt`. Your program does not need to change:

```
python3 simulator.py example/system_info.py --keys "down down" --seconds 2 --save shot.png
```

The picture is updated as the screen changes, so you can leave it open in a viewer that reloads. Leave out `--seconds` to keep running until Ctrl+C. It can also be used from Python, see the top of the file.

It follows the notes in `protocol/`, so it cannot show real USB timing, what contrast looks like, or anything not yet written down.

Tests: `python3 -m unittest discover tests`

## Terminology
| Term | Description |
| :--- | :--- |
| CP-8831-DCU-S= | Spare Cisco Unified IP Conference Phone 8831 Display Control Unit (DCU) |
| Wired control panel | The panel allows easy control of the unit and viewing of the display without having to move the entire unit. |
| Display | The conference station has a large high-resolution, graphical 3.5-inch backlit display (396 x 162 pixels). |
| Display Control Unit | Written on the PCB as "Beignet - Display Control Unit (2) 1000705-00 Rev D" |

## Specifications
| Type | Measurement |
| :--- | :--- |
| Features | Adjustable display brightness (this is currently questionable as the contrast seems to be the only thing to adjust) | 
| Dimensions | Control panel: 5.75 x 5.0 x 1.0 in. (14.61 x 12.7 x 2.54 cm) |
| Weight | DCU 0.56 lbs. (253.0 grams) |
| Display | 3.25 x 1.5 in. (8.26 x 3.81 cm); 396 x 162 pixels. |

## Known Firmware Versions: 
| Microcontroller | Phone Firmware package | Filename within rootfs | Firmware Version String |
| --- | --- | --- | --- |
| ST | cmterm-8831-sip.10-3-1SR6-4.cop.sgn | `/sbin/beignet_dcu_st.dfu` | Revolabs dcu dcu7938.9-3-2-1-01 @30333+Tue Jan 7 18:23:40 EST 2020 |
| LM3S5R31 | cmterm-8831-sip.10-3-1SR6-4.cop.sgn | `/sbin/beignet_dcu.dfu` | Revolabs dcu dcu7938.9-3-2-1-01 @30333+Tue Jan 7 18:23:40 EST 2020 |
| LM3S5R31 | sip8831.9-3-3-5 | unknown | Revolabs dcu dcu7938.9-3-2-1-01 @10543+Fri Mar 29 12:48:10 EDT 2013 |

### Firmware hints:
The Cisco 7937G is a variant of the Polycom IP 7000 and has the same programming instructions. The 7937G connects to the "Revolabs Single Channel System" via a 10-pin network cable. [Revolabs Ip Phone Ip7000 User Manual](https://usermanual.wiki/Revolabs/RevolabsIpPhoneIp7000UsersManual523886.1844482001.pdf)
It almost looks from the dcu7938 designation this controller is the next iteration of the Cisco 7937G Unified IP Conference Station (CP-7937G). It does feature a lower resolution screen (255 x 128), but appears very similar in most ways (except for having a cable).
