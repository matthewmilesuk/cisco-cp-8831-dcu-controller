# Softkey for Mac
Turns the 8831 dial pad into a screen and keypad for your Mac. What it shows comes from plugins, and [anyone can write one](PLUGINS.md).

It needs an Apple silicon Mac with macOS 26 or later. It never asks for admin rights: macOS lets ordinary apps use this kind of USB device.

**Not yet tried with a real dial pad.** So far it has only been tested with a pretend one that follows the notes in `protocol/`. You can use the pretend one too, from the Dial Pad menu.

## Installing
Open the `.dmg` and drag Softkey to Applications, or to the Applications folder inside your home folder if you don't have admin rights.

The app isn't signed with an Apple developer account, so macOS blocks it the first time. Open System Settings > Privacy & Security, scroll down and choose Open Anyway. If you'd rather not, build it yourself, which avoids the warning.

## Building
The Command Line Tools are enough (`xcode-select --install`). Xcode also works: open `Package.swift`.

```
scripts/build.sh          # build/Softkey.app and a .dmg
scripts/build.sh debug    # the app only, for working on it
scripts/test.sh
```

## What's where
| | |
| :--- | :--- |
| `Sources/DCUKit` | The dial pad itself: USB, packets, drawing, and running plugins. No windows. |
| `Sources/Softkey` | The app |
| `Plugins` | Plugins that come with the app |
| `../protocol/vectors` | The exact bytes to expect, shared with the Python driver's tests |

## What it keeps, and where
- Settings: `~/Library/Application Support/Softkey/settings.json`
- Plugins you add: `~/Library/Application Support/Softkey/Plugins`
- Passwords and API keys: your login keychain, never in a file

## Still to find out from a real unit
- Whether macOS lets the app open the unit, and whether a V02 has the same USB ID. If not, Hardware > Not Finding It? lets you pick it by hand.
- Which byte is red for the key lights
- How it copes with being unplugged for real

The app has no way to change the unit's firmware, on purpose.
