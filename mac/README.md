# Softkey for Mac
Turns the 8831 dial pad into a screen and keypad for your Mac. What it shows comes from plugins, and [anyone can write one](../plugins/README.md).

**Overview** shows the dial pad, what's on its keys, how busy your Mac is and, with the Servers plugin, whether each server has answered in the last hour and how quickly. The readings are real, start when you open Softkey and aren't kept when you quit. **Keys** lists what each key opens. Choose one to try it on the dial pad and change its settings.

Out of the box you get a clock, world clock, timer, stopwatch, your Mac's address and how busy it is. The volume and mute keys work from any page. Everything else is a plugin, and all of them can be turned off.

It needs an Apple silicon Mac with macOS 26 or later. It never asks for admin rights: macOS lets ordinary apps use this kind of USB device.

**Not yet tried with a real dial pad.** So far it has only been tested with a pretend one that follows the notes in `protocol/`. You can use the pretend one too, from the Dial Pad menu.

## Installing
Open the `.dmg` and drag Softkey to Applications, or to the Applications folder inside your home folder if you don't have admin rights.

The app isn't signed with an Apple developer account, so macOS blocks it the first time. Open System Settings > Privacy & Security, scroll down and choose Open Anyway. If you'd rather not, build it yourself, which avoids the warning.

## Adding plugins
Choose Plugins, then the plus button. You can add one from a folder, or from a link to:
- a `.zip` file on any website, as long as the link starts with `https`
- a plugin's folder on GitHub, such as `https://github.com/someone/plugins/tree/main/my-plugin`

With a link, you see its name, what it says it uses, where it can connect and where it came from before it's added. Nothing in it runs until you turn it on. Softkey refuses anything over 5 MB to download, and any with links to other files or odd file names. Private GitHub folders don't work, and nor do branches with a `/` in their name.

It isn't updated by itself. To get a newer version, remove it and add it again.

## Updating
Choose Softkey > Check for Updates. It looks at this project's releases on GitHub, and nothing is installed until you say so. In Settings you can have it look once a day, which is off at first. Your settings and plugins are kept.

- Every update is signed, and Softkey refuses one that isn't ours or has been changed. It never goes back to an older version.
- It needs no admin rights. The new version takes the old one's place, and if it doesn't start within 30 seconds, the old one is put back.
- If your copy can't be replaced, for example because it's still on the disk image, Softkey opens the download for you to drag across yourself.

**Not switched on yet.** There are no releases, and no key to sign them with, so for now it says updates aren't set up.

## Building
The Command Line Tools are enough (`xcode-select --install`). Xcode also works: open `Package.swift`.

```
scripts/build.sh          # build/Softkey.app and a .dmg
scripts/build.sh debug    # the app only, for working on it
scripts/test.sh
```

### Making a release
[`tools/updates.swift`](../tools/updates.swift) signs the list of updates that goes with each release. Its first lines say how. The private key is made once, and must never be in this repository. The public half goes in `Sources/DCUKit/Updates.swift`.

A debug build can try an update from a folder on your own Mac, using `SOFTKEY_TEST_ADDRESS` and `SOFTKEY_TEST_KEY`. A release build ignores both.

## What's where
| | |
| :--- | :--- |
| `Sources/DCUKit` | The dial pad itself: USB, packets, drawing, and running plugins. No windows. |
| `Sources/Softkey` | The app |
| `Sources/DCUKit/Design.swift` | Every colour and size the app uses. They match `../esp32/web/design.css`, and a test fails if they stop matching. |
| `Sources/softkey-script` | Runs a JavaScript plugin. Each has a copy of its own, so one that goes wrong can be stopped without harming the rest. |
| `../plugins/basics` | The basics. They come with the app and start switched on. |
| `../plugins/optional` | Optional ones. They come with the app and start switched off. |
| `../protocol/vectors` | The exact bytes to expect, shared with the Python driver's tests |

## What it keeps, and where
- Settings: `~/Library/Application Support/Softkey/settings.json`
- Plugins you add: `~/Library/Application Support/Softkey/Plugins`
- Small values that JavaScript plugins keep: `~/Library/Application Support/Softkey/Store`
- Passwords and API keys: your login keychain, never in a file

## Good to know
- **Volume and microphone:** these are the Mac's own, so they apply to every app. A few outputs (many monitors) have no volume to change, and a few microphones can't be muted. The app says so rather than pretending. If you quit while muted, the microphone stays muted.
- **Locked or asleep:** the backlight goes off, your pages are hidden and only volume and mute work.
- **Keys that need confirming:** if a plugin says a key does something disruptive, Softkey shows a two-digit code to type on the number keys within 15 seconds. Any other ending, such as the wrong code, Cancel, Home or locking the Mac, means nothing is done.
- **In the dark:** the first key press only turns the light on.
- **Calendar:** off until you turn it on, and then macOS asks if Softkey may see your calendars. It needs full access, as macOS has nothing smaller, but only reads them. It shows what's next, with a light, silent reminder beforehand if you want one. Events you've declined are left out. If you said no, change it in System Settings > Privacy & Security > Calendars. As the app isn't signed by an Apple developer, macOS may ask again after each update.
- **Now Playing:** an optional plugin for Music and Spotify. macOS asks before letting Softkey talk to each one. If you said no, change it in System Settings > Privacy & Security > Automation.
- **Local network:** macOS may ask to allow this when you turn on a plugin like Servers or Home Assistant. If you say no, everything looks down. Change it in System Settings > Privacy & Security > Local Network.

## Still to find out from a real unit
- Whether macOS lets the app open the unit, and whether a V02 has the same USB ID. If not, Hardware > Choose it by hand lets you pick it.
- Which byte is red for the key lights. The mute key can only be red, so it's sent both. The call key may light up purple until this is settled.
- How it copes with being unplugged for real

The app has no way to change the unit's firmware, on purpose.
