# Writing a plugin
The same plugins run on [Mac](../mac/README.md) and [Linux](../linux/README.md). A plugin is a folder with a `plugin.json` and either a script or a program:

- **[JavaScript](#javascript)** is the easy way. There is nothing to install, and it can only connect to the places it lists. The Mac app runs these now. Linux and the ESP32 version are to follow, with the same folder working on all of them.
- **A program in any language** can do anything an app can. The app runs it and they swap lines of JSON: it reads from standard input and writes to standard output. These work on Mac and Linux.

In the app, **Make a Plugin > New Plugin** gives you a working one to change. [`basics/this-computer`](basics/this-computer) is a short, complete example. [`optional/servers`](optional/servers) shows how to keep watch in the background.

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
- `run` starts in the plugin's own folder. A JavaScript plugin has `script` instead.
- Settings always arrive as text, so a toggle is `"true"` or `"false"`. Changing one restarts the plugin.

**Never put an address, name or key of your own in the plugin.** Ask for it as a setting, so the folder is safe to share. Secrets are kept in the keychain.

## JavaScript
Put `"script": "plugin.js"` in `plugin.json` instead of `run`, and list where it connects:

```json
"script": "plugin.js",
"hosts": ["api.example.com", "setting:address"],
"everywhere": ["mute"]
```
- `hosts` are the only places the script can reach. `setting:address` means whatever host is in the setting called `address`. A web page that sends it anywhere else is not followed. Leave `hosts` out if it doesn't connect to anything.
- `everywhere` is for keys it wants from any page. It can only be `volumeUp`, `volumeDown` and `mute`. The person can say no in its settings. If they don't, the key goes to the plugin instead of changing the computer's own volume or microphone. An `alert` within 2 seconds of one shows over any page for a moment, then goes, so use it to say what the key did. To take the keys only once a setting is filled in, use `{ "keys": ["mute"], "needs": "player" }`.

```js
on('refresh', async page => {
  const reply = await http(`http://${settings.address}/status`, { headers: { 'X-Key': settings.token } })
  show(page, { title: 'Server', big: reply.json().state, keys: ['Again'] })
})
on('key', (key, page) => { if (key === 'soft2') show(page, { big: 'Pressed' }) })
```

The script runs once at the start, then waits. It has ordinary JavaScript and these:

| | |
| :--- | :--- |
| `settings` | The settings, all text |
| `show(page, content)` | Show a page. See [Page content](#page-content). |
| `alert(text, { sound: true })` | Something they should know now. `alert('')` when it's over. |
| `home()`, `log(text)` | Go to the home page, or write to Messages in the app |
| `on('refresh', (page, { hours }) => …)` | It wants that page now. `hours` is `'24'` or `'12'`. |
| `on('key', (key, page, { confirmed }) => …)` | A key was pressed. `page` is `null` for one from `everywhere`. `confirmed` is `true` only when Softkey asked first and the person typed the code. Don't do anything disruptive without it. |
| `on('stop', () => …)` | Time to finish. You have a second. |
| `await http(url, { method, headers, body, timeout })` | Gives `{ status, headers, text, json() }`. Header names are in small letters. It fails if there is no reply. `timeout` is in seconds, usually 10 and at most 60. |
| `await connect(host, port, seconds)` | `true` if something answers there |
| `await ping(host, seconds)` | `true` if it answers a ping |
| `every(seconds, fn)`, `after(seconds, fn)` | Do something again and again, or once. Both give an id for `cancel(id)`. |
| `time('Europe/London')` | `{ hour, minute, second, day, date, month, year, weekday }`, or `null` if there's no such place. Leave the place out for local time. `day` is a number, `date` is `'2026-12-31'` and `weekday` is `'Thursday'`. |
| `store.get(key)`, `store.set(key, text)` | Small values kept after a restart: up to 32, of 4,000 characters each. `null` if there isn't one. They aren't encrypted, so keep passwords in a `secret` setting. |

`await` only works inside an `async` function. `import`, `eval` and `new Function` aren't there, as a plugin is one file. If a website sends `http` on to another address, any `Authorization`, `Cookie` or `X-Api-Key` header is left behind, and it won't go from `https` to `http`.

**Limits:** 64 KB of script, 2 seconds without a break, 1 MB of memory, 256 KB for each reply and 4 requests at once. `connect` and `ping` count as requests. A reply that is too big only fails that request. Going over any of the others stops the plugin, and nothing else. A Mac allows about 64 MB of memory, because its engine is bigger, but keep under 1 MB if you want it to work on small boards.

The rest of this page is for programs, apart from [Page content](#page-content).

## What the app sends
| Message | When |
| :--- | :--- |
| `{"type":"start","settings":{"address":"…"}}` | Once, first |
| `{"type":"refresh","page":"main","hours":"24"}` | It wants that page now. `hours` is `24` or `12`, how the person likes the time. |
| `{"type":"key","page":"main","key":"soft2"}` | A key was pressed on your page |
| `{"type":"key","page":"main","key":"soft2","confirmed":true}` | The same, after the person typed the code to confirm it. See [Asking first](#asking-first). |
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
| `confirm` | Keys to ask about before you get them: `{"soft2":"Restart nginx?"}`. See [Asking first](#asking-first). |
| `image` | Draw it all yourself: 396 x 162 pixels, 50 bytes a row, first pixel in the highest bit, 1 is dark. That's 8100 bytes, as base64. |

A tile's `state` is `plain`, `on`, `ok` or `bad`. `on` and `bad` are solid black, so they stand out across a room. Use `bad` only for things someone should do something about.

## Asking first
Nothing proves who is pressing the keys, or that they meant to. If a key does something disruptive, or that can't be undone, list it in `confirm` with the question to ask:

```json
{"type":"page","page":"main","content":{
  "title":"nginx", "big":"Running", "keys":["Restart"],
  "confirm":{"soft2":"Restart nginx?"}}}
```

The app does the asking, so it looks and works the same everywhere and a plugin can't get it wrong. When the key is pressed, you hear nothing. The app shows your question with a random two-digit code. Only when that code has been typed on the number keys do you get the key, with `"confirmed":true`.

**Before doing anything disruptive, check for `"confirmed":true`.** An older app doesn't know about `confirm` and sends the key straight away, without it. When it's missing, do nothing and show a line saying that Softkey needs updating.

- Any key you can be sent can be in `confirm`. Keys that aren't in it work as usual.
- Name the thing in the question, and keep it to about 30 characters.
- You aren't told if the person says no.
- You still get `refresh`, and can still send pages. If the question for that key changes or goes, the app drops it, so nobody agrees to one thing and gets another.

**The Linux version does this now. The Mac app doesn't yet**, so there the key arrives without `confirmed`.

### For anyone writing an app that runs plugins
1. When a key is about to be sent to a plugin, look in `confirm` in the last content it sent for that page. If the key isn't there, send it as usual, without `confirmed`. `soft1` and `ok` are never sent, so are never asked about.
2. If it is there, send nothing. Show the question, a code and the time left. If the text is empty or isn't text, ask "Are you sure?". If `confirm` itself isn't an object, ask that about every key.
3. The code is two different digits, chosen at random each time. There are 15 seconds from the key press to type it, and typing doesn't add more.
4. While the question is up, no key goes to the plugin. Number keys go towards the code, `soft1` cancels, `ok` cancels and goes home, and the rest do nothing.
5. If both digits are right, send the first key with `"confirmed":true` and go back to the page.
6. If they're wrong, time runs out, or the question for that key is no longer the same, send nothing. Say so for about 3 seconds, and keep other keys from the plugin during that time so a late digit isn't taken as a new key press. Wait for both digits before saying they're wrong, for the same reason.
7. Drop the question if the person leaves the page, or the plugin goes home, stops or restarts.

## In JavaScript
A plugin can be one JavaScript file instead of a program. Then the same folder works on Linux, and soon on the Mac and the ESP32. On Linux it needs Node (`sudo apt install nodejs`). Leave out `run` and add:

```json
"script": "plugin.js",
"hosts": ["api.example.com", "setting:address"]
```

`hosts` is the only places it may go. `setting:address` means whatever is in that setting. To have the volume or mute keys from any page, add `"everywhere": { "keys": ["volumeUp", "volumeDown"], "needs": "player" }`, where `needs` is a setting that has to be filled in first.

The script runs once, and has only these:

| | |
| :--- | :--- |
| `settings` | Your settings, as text |
| `show(page, content)` `alert(text, {sound})` `home()` `log(text)` | The same as the messages above |
| `on("refresh", (page, {hours}) => …)` | It wants that page now |
| `on("key", (key, page, {confirmed}) => …)` | `page` is null for a key from another page |
| `on("stop", () => …)` | Time to finish |
| `await http(url, {method, headers, body, timeout})` | Gives `status`, `headers`, `text` and `json()` |
| `await connect(host, port, seconds)` `await ping(host, seconds)` | true or false |
| `every(seconds, fn)` `after(seconds, fn)` `cancel(id)` | Timers |
| `time(zone)` | `hour`, `minute`, `second`, `day`, `date`, `weekday`, `month` and `year` |
| `store.get(key)` `store.set(key, text)` | Small values, kept across restarts |

Limits: 1 MB of memory, 2 seconds without a break, 64 KB of script, 256 KB in a reply and four requests at once. `import` and `eval` aren't there. [`optional/home-assistant`](optional/home-assistant) is a full example.

## Trust
A plugin that is a program has the same access as any other app you run. The app shows what it says it uses, but can't check it.

A JavaScript plugin can't see your files or other apps, and can only connect to the hosts it lists. It can still send those hosts anything you put in its settings.

New ones start switched off. Read them before you turn them on.
