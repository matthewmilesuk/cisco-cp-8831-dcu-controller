# Using it from Python
One file, no app needed. It works on Linux and macOS, and suits a Raspberry Pi or a headless server.

## Getting started
```
pip install -r requirements.txt      # needs Python 3.10 or later
python3 example/system_info.py
```

`cisco_8831_dcu.py` is the whole driver, and starts with a short example of its own.

## Permission on Linux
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

## Security notes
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
