# Softkey link
How a dial pad on a small board (an ESP32) talks to Softkey on a computer without a USB cable. It carries the same packets as [USB](payload_description.md), made about four times smaller. It was designed for Bluetooth, and works as it is over a WebSocket too.

- [`softkey_link.py`](softkey_link.py) is a working version of both ends, in plain Python.
- [`vectors/link.txt`](vectors/link.txt) has examples that every version must agree with.

**Only tested with a pretend radio and a pretend dial pad.** Nothing here has been near a real one yet.

## Frames
A frame is one Bluetooth write, one Bluetooth notification or one binary WebSocket message. It is never split, so there is nothing to put back together.

```
number | kind, size, body | kind, size, body | …
```
- `number` is one byte. It starts at 0 when you connect and goes up by one for each frame, going round after 255. Each direction has its own.
- `kind` and `size` are one byte each. `size` is the length of `body`.
- A frame is 55 to 244 bytes at most. 244 fits exactly in one Bluetooth packet, and 55 is one row that would not squash. Use the largest the connection allows. If it allows less than 55, don't connect.

## Messages
The first five kinds have the same number as the USB command they stand for.

| Kind | From | Body |
| :--- | :--- | :--- |
| `0x42` rows | App | First row, how many rows, then the pixels for all of them |
| `0x4A` backlight | App | 0 or 1 |
| `0x4C` contrast | App | 1 to 30 |
| `0x50` light | App | Bytes 4 to 6 of the USB packet, as they are |
| `0x30` key | Board | Bytes 4 to 7 of the USB packet, as they are |
| `0x01` hello | Board | Version (1), window, then the dial pad: 0 not there, 1 ready, 2 in use by another computer |
| `0x02` taken | Board | Number of the last frame passed on to the dial pad |
| `0x03` lost | Board | Nothing. A frame went missing. |

**Pixels** are the 50 bytes USB uses, either as they are (exactly 50 bytes) or squashed (fewer). Squashing is PackBits, as used in TIFF files: a byte `n` under 128 means `n + 1` plain bytes follow, and over 128 means the next byte is repeated `257 - n` times. 128 isn't used. A row that doesn't get smaller is sent as it is. Neighbouring rows that match go in one message, so a blank screen is 7 bytes.

## Rules
1. The board says hello as soon as the app is listening, and again whenever the dial pad comes or goes. The app sends nothing before that.
2. The board says `taken` once a frame's packets have gone to the dial pad. The app never has more than `window` frames that aren't taken yet. That's what stops a fast computer from filling up a small board.
3. After a hello that says ready, or a `lost`, the app sends the whole screen and all the settings again. Rows can safely be sent twice.
4. If nothing is taken for 5 seconds, the app disconnects and starts again. The very last frame going missing looks like this.
5. If a page changes while the last one is still going, skip to the newest. The Mac app's `DialPad` already works this way.
6. Check a whole frame before using any of it. If it breaks these rules, disconnect.
7. **The board only ever sends the dial pad the four app messages above, which it builds itself.** Other USB commands, the dial pad's serial console and firmware update can't be reached from here.

The link has no security of its own. That comes from what carries it: see [Bluetooth](../docs/bluetooth.md#pairing-and-security). Over a network it needs a login and encryption.

## Using it from an app
It fits below everything the apps have now. On the Mac it would be another `Connection`, next to USB and the pretend one. In Python it takes the place of the USB endpoint, as in `tests/test_link.py`. Pages, plugins and keys don't change.
