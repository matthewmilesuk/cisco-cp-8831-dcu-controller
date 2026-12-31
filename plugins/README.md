# Writing a plugin
The same plugins run on [Mac](../mac/README.md) and [Linux](../linux/README.md). A plugin is a folder with a `plugin.json` and a program in any language. The app runs the program and they swap lines of JSON: it reads from standard input and writes to standard output. In the app, **Make a Plugin > New Plugin** gives you a working one to change. [`basics/this-computer`](basics/this-computer) is a short, complete example. [`optional/servers`](optional/servers) shows how to keep watch in the background.

## plugin.json
```json
{
  "id": "my-plugin",
  "name": "My Plugin",
  "summary": "What it does, in a few words",
  "version": "1.0",
  "author": "You",
  "symbol": "star",
  "run": ["python3", "plugin.py"],
  "pages": [{ "id": "main", "name": "Main", "refresh": 30 }],
  "settings": [
    { "key": "address", "label": "Server Address", "kind": "text" },
    { "key": "token", "label": "API Key", "kind": "secret" },
    { "key": "units", "label": "Units", "kind": "choice", "initial": "Celsius", "options": ["Celsius", "Fahrenheit"] },
    { "key": "rooms", "label": "Rooms", "kind": "lines", "hint": "One to a line" },
    { "key": "sound", "label": "Play a Sound", "kind": "toggle", "initial": "false" }
  ],
  "uses": ["Your server, over the network"]
}
```
- `symbol` is a name from Apple's SF Symbols. `author`, `symbol`, `refresh`, `settings` and `uses` can be left out.
- `refresh` is how many seconds between updates while the page is on screen.
- `run` starts in the plugin's own folder.
- Settings always arrive as text, so a toggle is `"true"` or `"false"`. Changing one restarts the plugin.

**Never put an address, name or key of your own in the plugin.** Ask for it as a setting, so the folder is safe to share. Secrets are kept in the keychain.

## What the app sends
| Message | When |
| :--- | :--- |
| `{"type":"start","settings":{"address":"…"}}` | Once, first |
| `{"type":"refresh","page":"main","hours":"24"}` | It wants that page now. `hours` is `24` or `12`, how the person likes the time. |
| `{"type":"key","page":"main","key":"soft2"}` | A key was pressed on your page |
| `{"type":"stop"}` | Time to finish. Input then closes, and you have a second. |

Keys are `soft2` `soft3` `soft4`, `0` to `9`, `*` and `#`, `up`, `down`, `call`, `mute`, `volumeUp` and `volumeDown`. You never get `soft1` or `ok`, because they are always Back and Home. Volume and mute only reach you if the person has turned off the app's own use of them.

## What you send
| Message | |
| :--- | :--- |
| `{"type":"page","page":"main","content":{…}}` | Show this. Send it whenever something changes, not only when asked. |
| `{"type":"home"}` | Go back to the home page |
| `{"type":"alert","text":"NAS is down","sound":true}` | Something they should know now. It shows on the home page and turns the light on. Send an empty `text` when it is over. `sound` is optional. |
| `{"type":"log","text":"…"}` | Shown under Messages in the app. So is anything written to standard error. |

One message to a line, and flush after each (`print(…, flush=True)` in Python).

## Page content
Everything is optional. Say what you have, and the app lays it out.

| | |
| :--- | :--- |
| `title`, `detail` | Top left and top right |
| `big` | The one thing people look for |
| `lines` | A list of plain text |
| `bars` | Up to 3: `{"label":"Disk","value":0.8,"text":"80 GB"}`. `value` is 0 to 1. |
| `tiles` | Up to 9, laid out like the number keys: `{"text":"Plex","state":"ok"}` |
| `keys` | Labels for soft keys 2 to 4 |
| `image` | Draw it all yourself: 396 x 162 pixels, 50 bytes a row, first pixel in the highest bit, 1 is dark. That's 8100 bytes, as base64. |

A tile's `state` is `plain`, `on`, `ok` or `bad`. `on` and `bad` are solid black, so they stand out across a room. Use `bad` only for things someone should do something about.

If a key does something you can't undo, ask first.

## Trust
A plugin is an ordinary program with the same access as any other app you run. The app shows what a plugin says it uses, but can't check it. New ones start switched off. Read them before you turn them on.
