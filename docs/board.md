# Inside the dial pad

![Drawing of both sides of the board](images/board.svg)

This comes from looking closely at photos and at [this teardown video](https://www.youtube.com/watch?v=kZ04cMz3mjo), which shows both sides of the board. Nothing here has been measured yet. The board in the video is marked "Display Control Unit (2) 1000705-00 Rev D". Others may differ, so we plan a [teardown of each version](teardowns.md).

## The USB cable unplugs
You don't have to cut anything. Inside, the cable ends in a white five-way plug, which goes into the socket beside the screen's ribbon. A small lead made for that socket could connect something else, such as an ESP32 inside the case, and the original cable can go back at any time.

The likely order, from the white dot at the end nearest the ribbon:

| Contact | Wire | Likely job |
|---|---|---|
| 1 | Red | 5 V |
| 2 | White | Data − |
| 3 | Green | Data + |
| 4, 5 | Dark | Ground and shield, not sure which is which |

**Check it with a meter before you connect anything.** With the cable unplugged at both ends, find which contact in the white plug goes to which in the micro USB plug. Power the wrong way round could ruin the board.

The plug looks like a JST PH, with contacts 2 mm apart. Measure yours before you buy one.

## Other things on the board
- **Main chip:** LM3S5R31.
- **Keys:** 23 pads, the same as the number of keys. There are no hidden ones.
- **Lights:** Mute has one small light. Speaker has a larger one. Select has a hole for one, but nothing fitted.
- **Three empty holes and an empty chip spot:** probably a serial port that was never fitted.
- **Debug pads:** leave these alone. Softkey never changes the dial pad's firmware.
- **Space:** the lower half of the chip side is nearly bare. How much height there is with the case shut isn't known.

## Credit
The photos of both sides of the board and of the plug inside are in [this teardown video on YouTube](https://www.youtube.com/watch?v=kZ04cMz3mjo). Thank you to whoever made it. The drawing here is our own.
