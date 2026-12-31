# Home Assistant
Turns the dial pad into a remote control for [Home Assistant](https://www.home-assistant.io): lights, switches, scenes and speakers on the number keys, and sensors at a glance. The same plugin is meant for Linux, Mac and ESP32.

**Not yet tried with a real Home Assistant.** So far it has only been tested on Linux and Mac, with a pretend one.

## Setting it up
**1. Make a separate user.** The dial pad's token can do whatever its user can, so don't use your own.

1. In Home Assistant, as yourself, open **Settings > People > Users** and add a user, such as `Dial pad`. Leave **Administrator** off. If it's offered, turn on **Can only log in from the local network**.
2. Log in as that user. A private browser window saves logging yourself out.
3. Open that user's profile, by choosing the name at the bottom left. Under **Security**, make a **long-lived access token**. It's only shown once.

This keeps your settings, users and apps safe if the token gets out. It doesn't limit it to the things you list: Home Assistant lets every ordinary user control every device, locks included. If a dial pad is lost, delete its token from the same page.

**2. Fill in the settings.** On a Mac, choose Plugins > Home Assistant, turn it on and fill them in there. The token is kept in your keychain. On Linux:

```toml
[keys]
3 = "home-assistant/house"

[plugins.home-assistant]
on = true
address = "http://homeassistant.local:8123"
token = "the long-lived access token"
player = "media_player.kitchen"     # for the volume keys. Leave it out if you don't want that.
items = """
Lamp = light.lamp
Film = scene.film
Lounge = sensor.lounge_temperature
Front door = lock.front_door
"""
```

Entity IDs are under **Settings > Devices & services > Entities**. Use the address Home Assistant really answers on. One that sends you on somewhere else won't work, because the token isn't passed along.

With plain `http`, anyone who can watch your network can read the token. With `https`, the certificate has to be one the machine trusts.

## Using it
Solid black means on, open, unlocked or playing. A cross means Home Assistant has no such entity, or a lock or alarm needs you. A `?` means it's unavailable.

| Its number key | |
| :--- | :--- |
| Lights, switches, fans, helpers that are on or off | Turns it on or off |
| Speakers and TVs | Pauses or plays what's on, otherwise turns it on or off |
| Scenes and scripts | Runs it |
| Sensors, heating and anything else | Shows more about it |
| Locks, alarms, covers and garage doors | Shows how it is. They can't be worked from here for now, as nothing proves who is pressing the keys. |

**Volume and mute** work your chosen speaker from any page, and show the level for a moment. To keep those keys for other things, leave the speaker empty. Or on Linux, put `everywhere = false` in this plugin's section, and on a Mac, turn it off in the plugin's settings.

It asks Home Assistant for news every 5 seconds while its page is showing, and not at all the rest of the time.

## Using the keys in automations
Every key you press on this page, except Back and Home, can start an automation. Home Assistant only takes events from administrators, so a small script passes them on. Under **Settings > Automations & scenes > Scripts**, make one, choose **Edit in YAML**, and save it with the entity ID `script.softkey_key`:

```yaml
alias: Softkey key
mode: queued
fields:
  key:
    description: The key that was pressed
sequence:
  - event: softkey_key
    event_data:
      key: "{{ key }}"
```

Then use it as a trigger:

```yaml
triggers:
  - trigger: event
    event_type: softkey_key
    event_data:
      key: star
```

The keys are `number0` to `number9`, `star`, `hash`, `soft2` to `soft4`, `up`, `down` and `call`. A number that has something on it does that too, so the others are the ones to use. Restart Softkey after adding the script, as it only looks for it once.

With an administrator's token you could choose **Directly, as an administrator** and do without the script, but the separate user is safer. **No** turns this off.

## If it isn't working
| It says | |
| :--- | :--- |
| Wrong token | Make a new one. It stops after one refusal, as Home Assistant can be set to block an address that keeps failing. |
| Can't reach it | Check the address, and that this machine can get to it |
| Not allowed | The token was deleted, or its user has been limited |
| A cross on a tile | Press its number to see the entity ID it looked for |
