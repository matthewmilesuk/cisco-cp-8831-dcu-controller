#!/usr/bin/env python3
"""
Softkey for Linux: a dial pad as the face of a server.

    python3 linux/softkey.py [--config FILE] [--check] [--check-updates]

With no settings at all, it shows this machine's name, address and health. It
does not need root, only permission to use the dial pad. See linux/README.md.
"""
import argparse
import json
import logging
import math
import os
import queue
import random
import signal
import stat
import sys
import threading
import time
import tomllib
from pathlib import Path

import usb.core

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent), str(HERE)]

import health       # noqa: E402
import pages        # noqa: E402
import plugins      # noqa: E402
import updates      # noqa: E402
from cisco_8831_dcu import PID, VID, CiscoDCU       # noqa: E402

log = logging.getLogger('softkey')

# What the driver calls each key, and what plugins call it
KEYS = {'top1': 'soft1', 'top2': 'soft2', 'top3': 'soft3', 'top4': 'soft4', 'enter': 'ok', 'star': '*', 'hash': '#',
        'volume_up': 'volumeUp', 'volume_down': 'volumeDown', 'speaker': 'call'}
SLOTS = ['soft1', 'soft2', 'soft3', *'123456789']
USUAL_KEYS = {'soft1': 'this-computer/load', 'soft2': 'clock/clock', 'soft3': 'clock/timer',
              '1': 'clock/world', '2': 'clock/stopwatch'}
HEALTH_EVERY = 30           # seconds
RESTART_AFTER = 60          # seconds before a stopped plugin is tried again
ANSWER_FOR = 5              # seconds that what a volume key did can show over another page
FIND_EVERY = 2              # seconds between looks for a dial pad
CONFIRM_WITHIN = 15         # seconds to type the code
NOT_DONE_FOR = 3            # seconds to say that nothing was done
FIRST_UPDATE_CHECK = 60     # seconds after starting, if the daily check is on
UPDATES_EVERY = 86400       # seconds, or an hour if GitHub couldn't be reached


class BadConfig(Exception):
    """The settings file needs changing"""


class Config:
    def __init__(self, path=None):
        values = {}
        self.folder = Path(path).parent if path else None
        if path:
            try:
                values = tomllib.loads(Path(path).read_text())
            except (OSError, tomllib.TOMLDecodeError, UnicodeDecodeError) as e:
                raise BadConfig(f'{path}: {e}') from e
        self.path = path
        screen = self._table(values, 'screen')
        self.contrast = self._number(screen, 'contrast', 15, 1, 30)
        self.dim_after = self._number(screen, 'dim_after', 15, 0, 100_000)
        self.hours = str(self._number(screen, 'clock', 24, 12, 24))
        self.keys = {**USUAL_KEYS, **{str(k): v for k, v in self._table(values, 'keys').items()}}
        self.plugins = self._table(values, 'plugins')
        self.usb_id = self._usb_id(values.get('usb_id'))
        self.daily_check = self._table(values, 'updates').get('daily_check', False)
        if type(self.daily_check) is not bool:
            raise BadConfig('daily_check should be true or false')
        for slot in self.keys:
            if slot not in SLOTS:
                raise BadConfig(f'[keys] {slot}: use soft1 to soft3, or 1 to 9')

    @staticmethod
    def _table(values, name):
        table = values.get(name, {})
        if not isinstance(table, dict):
            raise BadConfig(f'{name} should be a section, [{name}]')
        return table

    @staticmethod
    def _number(values, name, usual, low, high):
        value = values.get(name, usual)
        if type(value) is not int or not low <= value <= high:
            raise BadConfig(f'{name} should be a number from {low} to {high}')
        return value

    @staticmethod
    def _usb_id(text):
        if text is None:
            return VID, PID
        try:
            vendor, product = (int(part, 16) for part in text.split(':'))
            return vendor, product
        except (AttributeError, ValueError):
            raise BadConfig('usb_id should look like "1cbe:0009"') from None

    def chosen(self, plugin):
        chosen = self.plugins.get(plugin.id, {})
        return chosen if isinstance(chosen, dict) else {}

    def is_on(self, plugin):
        """The basics are on until you turn them off. Anything else is off until you turn it on."""
        return self.chosen(plugin).get('on', plugin.is_basic) is True

    def settings(self, plugin):
        """Plugins get every setting as text"""
        def text(value):
            return ('true' if value else 'false') if isinstance(value, bool) else str(value).strip('\n')
        return {key: text(value) for key, value in self.chosen(plugin).items() if key not in ('on', 'everywhere')}

    def has_everywhere(self, plugin, key):
        """Whether it gets this key from any page. You can refuse with everywhere = false."""
        needs = plugin.everywhere_needs
        if needs and not self.settings(plugin).get(needs, '').strip():
            return False
        return key in plugin.everywhere and self.is_on(plugin) and self.chosen(plugin).get('everywhere', True) is True

    def remarks(self, found):
        """Things in the file that will not do what someone hoped"""
        known = {plugin.id: plugin for plugin in found}
        for name in self.plugins:
            if name not in known:
                yield f'[plugins.{name}]: there is no plugin called that'
        for plugin in found:
            for key in self.settings(plugin):
                if key not in plugin.settings:
                    yield f'[plugins.{plugin.id}] {key}: it has no setting called that'
            secret = any(s.get('kind') == 'secret' and self.settings(plugin).get(k) for k, s in plugin.settings.items())
            if secret and os.stat(self.path).st_mode & stat.S_IROTH:
                yield f'{self.path} holds a password or key, and everyone on this machine can read it'
        for slot, page in self.keys.items():
            plugin = known.get(page.split('/')[0]) if isinstance(page, str) else None
            if page and (not plugin or page.partition('/')[2] not in plugin.page_info):
                yield f'[keys] {slot}: there is no page called {page}'


class Question:
    """"Are you sure?" for one key press. The key is only sent once the code has been typed."""

    def __init__(self, plugin, page, key, text):
        self.plugin, self.page, self.key, self.text = plugin, page, key, text
        # Two different digits, so one key bouncing or leaned on can't be the answer
        self.code = ''.join(random.SystemRandom().sample('0123456789', 2))
        self.typed = ''
        self.why_not = None         # once it is over without a yes
        self.ends = time.monotonic() + CONFIRM_WITHIN

    @staticmethod
    def needed(plugin, page, key):
        """What to ask before sending this key, or None if it can just be sent"""
        confirm = (plugin.pages.get(page) or {}).get('confirm')
        if confirm is None or (isinstance(confirm, dict) and key not in confirm):
            return None
        text = confirm[key] if isinstance(confirm, dict) else None      # if it makes no sense, ask about every key
        return (pages.text_of(text) if isinstance(text, str) else '') or 'Are you sure?'

    def check(self):
        """Give up if time is up, or if the page now means something else"""
        if self.why_not is None:
            if time.monotonic() >= self.ends:
                self.give_up('Time ran out')
            elif self.needed(self.plugin, self.page, self.key) != self.text:
                self.give_up('The page changed')

    def give_up(self, why):
        self.why_not = why
        self.ends = time.monotonic() + NOT_DONE_FOR

    @property
    def is_finished(self):
        return self.why_not is not None and time.monotonic() >= self.ends

    def picture(self):
        if self.why_not:
            return pages.draw({'title': self.text, 'big': 'Not done', 'lines': [self.why_not]}, ['Back'])
        left = max(math.ceil(self.ends - time.monotonic()), 0)
        content = {'title': self.text, 'detail': f'{left} s', 'big': self.code,
                   'lines': [f'You typed {self.typed}' if self.typed else 'To go ahead, type this on the number keys']}
        return pages.draw(content, ['Cancel'])


class Softkey:
    def __init__(self, config):
        self.config = config
        self.events = queue.Queue()
        self.plugins, problems = [], []
        folders = [(HERE.parent / 'plugins/basics', True), (HERE.parent / 'plugins/optional', False)]
        if config.folder:
            folders.append((config.folder / 'plugins', False))
        for folder, is_basic in folders:
            found, wrong = plugins.find(folder, is_basic, self.events)
            problems += wrong
            for plugin in found:
                if any(plugin.id == other.id for other in self.plugins):
                    problems.append(f'{plugin.folder}: another plugin already uses this id')
                else:
                    self.plugins.append(plugin)
        self.remarks = problems + list(config.remarks(self.plugins))
        self.dcu = None
        self.route = 'home'         # or 'more', 'about', or (plugin, page id)
        self.updates = updates.Updates()
        self.update = 'Press Check to look for a newer version', None      # what to say about it, and the version if there is one
        self._looking = threading.Lock()
        self.question = None        # a key waiting to be confirmed
        self.health = health.check()
        self.is_dim = False
        self.last_use = time.monotonic()
        self._refreshed = 0
        self._answering = None, 0   # who last had a key from any page, and until when its alert shows on any page
        self._retry = {}
        self._stopping = threading.Event()

    # Running

    def run(self):
        for remark in self.remarks:
            log.warning(remark)
        for plugin in self.plugins:
            if self.config.is_on(plugin):
                plugin.start(self.config.settings(plugin))
        for work in (self._watch_unit, self._watch_health, *([self._watch_updates] if self.config.daily_check else [])):
            threading.Thread(target=work, daemon=True).start()
        try:
            next_tick = 0
            while not self._stopping.is_set():
                now = time.monotonic()
                if now >= next_tick:
                    self.tick()
                    next_tick = now + 1
                try:
                    self.handle(self.events.get(timeout=max(next_tick - time.monotonic(), 0.01)))
                    # Take everything that is waiting before drawing once
                    while True:
                        self.handle(self.events.get_nowait())
                except queue.Empty:
                    pass
                self.show()
        finally:
            self.close()

    def stop(self, *_):
        self._stopping.set()
        self.events.put(None)

    def close(self):
        """Leave the unit dark and empty, not showing an old page"""
        self._stopping.set()
        for ending in [plugin.stop() for plugin in self.plugins]:
            if ending:
                ending.join()
        if self.dcu:
            try:
                self.dcu.lcd.clear()
                self.dcu.lcd.backlight(False)
                self.dcu.led.mute('off')
            except usb.core.USBError as e:
                log.debug('Could not clear the screen: %s', e)
            self.dcu.close()

    def _watch_unit(self):
        """Wait for a dial pad, then pass on its keys. The driver copes with unplugging."""
        said = None
        while not self._stopping.is_set():
            try:
                dcu = CiscoDCU(reconnect=True, usb_id=self.config.usb_id)
                break
            except (usb.core.USBError, usb.core.NoBackendError, RuntimeError) as e:
                if str(e) != said:
                    said = str(e)
                    log.warning('Waiting for a dial pad: %s', said)
                self._stopping.wait(FIND_EVERY)
        else:
            return
        log.info('Dial pad connected')
        self.events.put(('unit', dcu))
        while not self._stopping.is_set():
            event = dcu.get_keypress(timeout=0.5)
            if event:
                self.events.put(('key', KEYS.get(event['key'], event['key'])))

    def _watch_health(self):
        while not self._stopping.wait(HEALTH_EVERY):
            self.events.put(('health', health.check()))

    def _watch_updates(self):
        wait = FIRST_UPDATE_CHECK
        while not self._stopping.wait(wait):
            wait = UPDATES_EVERY if self._look_for_update() else 3600

    def _look_for_update(self):
        """On a thread of its own. False if GitHub couldn't be reached."""
        with self._looking:
            self.events.put(('update', ('Looking', self.update[1])))
            said, version = 'You have the latest version', None
            try:
                if new := self.updates.look():
                    said, version = f'{new.version} is ready. To install it:', new.version
            except updates.Problem as e:
                said = str(e)
            log.info('Updates: %s', f'{version} is ready. To install it: sudo softkey-update' if version else said)
        self.events.put(('update', (said, version)))
        return said != updates.UNREACHABLE

    def handle(self, event):
        if event is None:
            return
        if len(event) == 3:
            return self.hear(*event)
        kind, value = event
        if kind == 'unit':
            self.dcu = value
            self.dcu.lcd.contrast(self.config.contrast)
            self.wake()
        elif kind == 'health':
            if value['problems'] and value['problems'] != self.health['problems']:
                self.wake()
            self.health = value
        elif kind == 'update':
            self.update = value
        elif kind == 'key':
            self.press(value)

    def hear(self, plugin, run_number, line):
        """A line from a plugin"""
        if run_number != plugin.run_number or not plugin.is_running:
            return
        if line is None:
            plugin.ended()
            self._retry[plugin] = time.monotonic() + RESTART_AFTER
            return log.warning('%s: %s', plugin.name, plugin.problem)
        if not line:
            return
        try:
            message = json.loads(line)
            kind = message['type']
        except (ValueError, KeyError, TypeError, RecursionError):
            return log.info('%s: %s', plugin.name, line[:500])
        if kind == 'page' and message.get('page') in plugin.page_info and isinstance(message.get('content'), dict):
            plugin.pages[message['page']] = message['content']
        elif kind == 'alert':
            new = pages.text_of(message.get('text')) or None
            if new and new != plugin.alert:
                self.wake()
            plugin.alert = new
        elif kind == 'home':
            if self.route[0] is plugin:
                self.go('home')
        elif kind == 'log':
            log.info('%s: %s', plugin.name, pages.text_of(message.get('text'))[:500])
        else:
            log.info('%s: not understood: %s', plugin.name, line[:200])

    def tick(self):
        now = time.monotonic()
        self.check_question()
        for plugin, when in list(self._retry.items()):
            if now >= when:
                del self._retry[plugin]
                plugin.start(self.config.settings(plugin))
        if isinstance(self.route, tuple):
            plugin, page = self.route
            every = plugin.page_info[page].get('refresh')
            if isinstance(every, (int, float)) and now - self._refreshed >= max(every, 1) - 0.2:
                self.refresh()
        if self.config.dim_after and not self.is_dim and now - self.last_use > self.config.dim_after * 60:
            self.is_dim = True
            self.set_light()

    # Keys and pages

    def page_on(self, slot):
        """(plugin, page id), or None"""
        name, _, page = str(self.config.keys.get(slot) or '').partition('/')
        for plugin in self.plugins:
            if plugin.id == name and page in plugin.page_info and self.config.is_on(plugin):
                return plugin, page
        return None

    def name_on(self, slot):
        found = self.page_on(slot)
        return found[0].page_info[found[1]].get('name', '') if found else ''

    def press(self, key):
        was_dim = self.is_dim
        self.wake()
        self.check_question()
        for plugin in self.plugins if not self.question else []:
            if plugin.is_running and self.config.has_everywhere(plugin, key):
                self._answering = plugin, time.monotonic() + ANSWER_FOR
                return plugin.send({'type': 'key', 'page': None, 'key': key})
        if was_dim:
            return          # the first press only lights it, so nothing is pressed blind
        if key == 'ok':
            return self.go('home')
        if self.question:
            return self.answer(key)
        if isinstance(self.route, tuple):
            plugin, page = self.route
            text = Question.needed(plugin, page, key)
            if key == 'soft1':
                self.go('home')
            elif text:
                self.question = Question(plugin, page, key, text)
            else:
                plugin.send({'type': 'key', 'page': page, 'key': key})
        elif self.route == 'home' and key == 'soft4':
            self.go('more')
        elif self.route == 'more' and key == 'soft1':
            self.go('home')
        elif self.route == 'more' and key == 'soft4':
            self.go('about')
        elif self.route == 'about':
            if key == 'soft1':
                self.go('more')
            elif key == 'soft2' and not self._looking.locked():
                threading.Thread(target=self._look_for_update, daemon=True).start()
        elif key in SLOTS and key.isdigit() == (self.route == 'more') and self.page_on(key):
            self.go(self.page_on(key))

    def check_question(self):
        if self.question:
            self.question.check()
            if self.question.is_finished:
                self.question = None

    def answer(self, key):
        """A key while a question is up. None of these go to the plugin."""
        asked = self.question
        if key == 'soft1':
            self.question = None
        elif asked.why_not is None and key.isdigit():
            asked.typed += key
            if asked.typed == asked.code:
                self.question = None
                log.info('%s: %s Confirmed', asked.plugin.name, asked.text)
                asked.plugin.send({'type': 'key', 'page': asked.page, 'key': asked.key, 'confirmed': True})
            elif len(asked.typed) == len(asked.code):
                asked.give_up('That was not the code')

    def go(self, route):
        self.route = route
        self.question = None
        if isinstance(route, tuple):
            self.refresh()

    def refresh(self):
        plugin, page = self.route
        self._refreshed = time.monotonic()
        plugin.send({'type': 'refresh', 'page': page, 'hours': self.config.hours})

    def wake(self):
        self.last_use = time.monotonic()
        self.is_dim = False
        self.set_light()

    def set_light(self):
        if self.dcu:
            self.dcu.lcd.backlight(not self.is_dim)

    # Drawing

    def show(self):
        if self.dcu:
            try:
                self.dcu.lcd.screen(self.picture())
            except usb.core.USBTimeoutError as e:
                log.warning('The dial pad is slow to answer: %s', e)

    def picture(self):
        if self.question:
            return self.question.picture()
        if self.route == 'home':
            return self.home()
        answering, until = self._answering
        note = answering.alert if answering and time.monotonic() < until else None
        if self.route == 'more':
            tiles = [{'text': self.name_on(str(n))} for n in range(1, 10)]
            return pages.draw({'tiles': tiles}, ['Back', '', '', 'About'], note)
        if self.route == 'about':
            return pages.draw(self.about(), ['Back', 'Check'], note)
        plugin, page = self.route
        content = plugin.pages.get(page)
        if content is None:
            content = {'title': plugin.page_info[page].get('name'), 'lines': [plugin.problem or 'Loading']}
        try:
            return pages.draw(content, ['Back', *pages.list_of(content.get('keys'), 3)], note)
        except (ValueError, TypeError, OSError) as e:
            log.warning('%s: could not draw its page: %s', plugin.name, e)
            return pages.draw({'title': plugin.name, 'lines': ['Could not draw this page']}, ['Back'])

    def about(self):
        said, version = self.update
        how = 'sudo softkey-update' if updates.IS_INSTALLED else 'git pull'
        return {'title': 'Softkey', 'detail': updates.VERSION, 'lines': [*pages.wrap(said), *([how] if version else [])]}

    def home(self):
        notes = self.health['problems'] + [p.alert for p in self.plugins if p.alert]
        notes += [f'{p.name} stopped' for p in self.plugins if p.problem]
        note = f'{notes[0]} +{len(notes) - 1}' if len(notes) > 1 else notes[0] if notes else None
        clock = time.strftime('%H:%M') if self.config.hours == '24' else time.strftime('%I:%M %p').lstrip('0')
        content = {'title': self.health['name'], 'detail': clock, 'big': self.health['address'],
                   'lines': [' '] if note else [self.health['remark'], *([f'Softkey {self.update[1]} is ready: see More, About'] if self.update[1] else [])]}
        return pages.draw(content, [self.name_on(slot) for slot in SLOTS[:3]] + ['More'], note)


def usual_config():
    """/etc for the service, otherwise your own, otherwise nothing at all"""
    mine = Path(os.environ.get('XDG_CONFIG_HOME') or Path.home() / '.config') / 'softkey/config.toml'
    return next((str(path) for path in (mine, Path('/etc/softkey/config.toml')) if path.is_file()), None)


def check_updates(source):
    try:
        new = source.look()
    except updates.NothingYet as e:
        return print(e)
    except updates.Problem as e:
        sys.exit(str(e))
    if not new:
        return print(f'You have the latest version, {source.installed}.')
    print(f'Softkey {new.version} is ready. You have {source.installed}.')
    if new.notes:
        print(new.notes)
    print('To install it:', 'sudo softkey-update' if updates.IS_INSTALLED else 'git pull')


def main():
    parser = argparse.ArgumentParser(description='Softkey for Linux: a dial pad as the face of a server')
    parser.add_argument('--config', help='settings file (usually ~/.config/softkey/config.toml, then /etc/softkey/config.toml)')
    parser.add_argument('--check', action='store_true', help='check the settings and plugins, then stop')
    parser.add_argument('--check-updates', action='store_true', help='look for a newer version, then stop')
    options = parser.parse_args()
    if options.check_updates:
        return check_updates(updates.Updates())
    logging.basicConfig(level=logging.INFO, format='%(message)s')
    try:
        app = Softkey(Config(options.config or usual_config()))
    except BadConfig as e:
        sys.exit(f'Settings: {e}')
    if options.check:
        for plugin in app.plugins:
            print(f'{"on " if app.config.is_on(plugin) else "off"}  {plugin.id}: {", ".join(f"{plugin.id}/{page}" for page in plugin.page_info)}')
        for remark in app.remarks:
            print(f'Look at: {remark}')
        sys.exit(1 if app.remarks else 0)
    signal.signal(signal.SIGTERM, app.stop)
    signal.signal(signal.SIGINT, app.stop)
    app.run()


if __name__ == '__main__':
    main()
