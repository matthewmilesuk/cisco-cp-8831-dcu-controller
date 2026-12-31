"""The Home Assistant plugin, against a pretend Home Assistant"""
import http.server
import json
import queue
import shutil
import sys
import threading
import time
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent), str(HERE.parent / 'linux')]

import plugins      # noqa: E402
from test_linux import LinuxTest, wait      # noqa: E402

FOLDER = HERE.parent / 'plugins/optional/home-assistant'
TOKEN = 'pretend-token'
ITEMS = '''Lamp = light.lamp
Film = scene.film
Lounge = sensor.lounge
Heating = climate.hall
Door = lock.door
Garage = cover.garage
Telly = media_player.telly
Gone = light.gone
Shed = switch.shed'''


class PretendHomeAssistant:
    """Only the parts the plugin uses, with the same answers and the same rules on who may do what"""

    def __init__(self, is_admin=False):
        self.is_admin = is_admin
        self.calls, self.events, self.refusals, self.asked = [], [], 0, 0
        self.now, self.most, self.lock = 0, 0, threading.Lock()
        self.slow = 0
        changed = (datetime.now(timezone.utc) - timedelta(minutes=5, seconds=5)).isoformat()
        self.states = {}
        for entity, state, attributes in (
                ('light.lamp', 'off', {}), ('scene.film', '2026-01-01T10:00:00+00:00', {}),
                ('sensor.lounge', '21.456', {'unit_of_measurement': '°C'}),
                ('climate.hall', 'heat', {'current_temperature': 19.5, 'temperature': 21, 'hvac_action': 'heating'}),
                ('lock.door', 'unlocked', {}), ('cover.garage', 'closed', {}), ('switch.shed', 'unavailable', {}),
                ('media_player.telly', 'playing', {'supported_features': 385}),
                ('media_player.kitchen', 'playing', {'volume_level': 0.4, 'is_volume_muted': False, 'supported_features': 13})):
            self.states[entity] = {'entity_id': entity, 'state': state, 'attributes': attributes, 'last_changed': changed}
        outer = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                with outer.lock:
                    outer.now += 1
                    outer.asked += 1
                    outer.most = max(outer.most, outer.now)
                time.sleep(outer.slow)
                body = json.loads(self.rfile.read(int(self.headers.get('Content-Length', 0))) or '{}')
                status, answer = outer.answer(self.command, self.path, self.headers.get('Authorization'), body)
                with outer.lock:
                    outer.now -= 1
                said = json.dumps(answer).encode()
                try:
                    self.send_response(status)
                    self.send_header('Content-Length', str(len(said)))
                    self.end_headers()
                    self.wfile.write(said)
                except OSError:
                    pass        # it was stopped while waiting

            do_POST = do_GET

            def log_message(self, *_):
                pass

        self.server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.address = f'http://127.0.0.1:{self.server.server_port}'
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()

    def answer(self, method, path, key, body):
        _, api, kind, *rest = path.split('/')
        if api != 'api' or key != f'Bearer {TOKEN}' or (kind == 'events' and not self.is_admin):
            self.refusals += 1
            return 401, {'message': 'Unauthorized'}
        if kind == 'states' and method == 'GET':
            found = self.states.get(rest[0])
            return (200, found) if found else (404, {'message': 'Entity not found.'})
        if kind == 'events':
            self.events.append((rest[0], body))
            return 200, {'message': 'Event fired.'}
        if kind == 'services':
            return self.act(*rest, body)
        return 404, {}

    def act(self, kind, action, body):
        entity = self.states.get(body['entity_id'])
        self.calls.append((f'{kind}.{action}', body))
        if not entity:
            return 200, []
        has = entity['attributes']
        if action == 'toggle':
            entity['state'] = 'off' if entity['state'] == 'on' else 'on'
        elif action == 'media_play_pause':
            entity['state'] = 'paused' if entity['state'] == 'playing' else 'playing'
        elif action == 'volume_set':
            has['volume_level'] = body['volume_level']
        elif action == 'volume_mute':
            has['is_volume_muted'] = body['is_volume_muted']
        elif kind == 'script' and body['entity_id'] == 'script.softkey_key':
            self.events.append(('softkey_key', body['variables']))
        elif action != 'turn_on':
            return 400, {}
        return 200, [entity]


@unittest.skipUnless(shutil.which('node', path=plugins.PATH) or shutil.which('node'), 'needs nodejs')
class HomeAssistantTest(unittest.TestCase):
    def home(self, **options):
        home = PretendHomeAssistant(**options)
        self.addCleanup(home.close)
        return home

    def start(self, home=None, **settings):
        self.events = queue.Queue()
        self.plugin = plugins.Plugin(FOLDER, False, self.events)
        usual = {'address': home.address if home else '', 'token': TOKEN, 'items': ITEMS}
        self.plugin.start({**usual, **settings})
        self.addCleanup(lambda: (ending := self.plugin.stop()) and ending.join())
        self.alerts, self.page = [], {}

    def until(self, what, right):
        end = time.monotonic() + 10
        while not right():
            try:
                line = self.events.get(timeout=max(end - time.monotonic(), 0.01))[2]
            except queue.Empty:
                self.fail(f'Gave up waiting: {what}. The page was {self.page}, alerts {self.alerts}')
            self.assertIsNotNone(line, 'the plugin stopped')
            message = json.loads(line)
            if message['type'] == 'page':
                self.page = message['content']
            elif message['type'] == 'alert':
                self.alerts.append(message['text'])
            elif message['type'] == 'log':
                self.logged = message['text']

    def refresh(self):
        self.page = {}
        self.plugin.send({'type': 'refresh', 'page': 'house', 'hours': '24'})
        self.until('the page', lambda: self.page)

    def press(self, key, page='house'):
        self.plugin.send({'type': 'key', 'page': page, 'key': key})

    def tile(self, number):
        return self.page.get('tiles', [{}] * 9)[number - 1]

    def test_tiles_show_how_things_are(self):
        self.start(self.home())
        self.refresh()
        self.assertEqual(self.page['tiles'], [
            {'text': 'Lamp', 'state': 'plain'}, {'text': 'Film', 'state': 'plain'}, {'text': '21.5° Lounge', 'state': 'plain'},
            {'text': '19.5° Heating', 'state': 'on'}, {'text': 'Door', 'state': 'on'}, {'text': 'Garage', 'state': 'plain'},
            {'text': 'Telly', 'state': 'on'}, {'text': 'Gone', 'state': 'bad'}, {'text': '? Shed'}])

    def test_number_keys_do_things(self):
        home = self.home()
        self.start(home, keys='No')
        self.refresh()
        self.press('1')
        self.until('the lamp', lambda: self.tile(1).get('state') == 'on')
        self.press('2')
        self.until('the scene', lambda: self.page.get('detail') == 'Film: done')
        self.press('7')
        self.until('the telly to pause', lambda: self.tile(7).get('state') == 'plain')
        self.assertEqual([call for call, _ in home.calls], ['light.toggle', 'scene.turn_on', 'media_player.media_play_pause'])
        home.states['media_player.telly']['state'] = 'off'
        self.refresh()
        self.press('7')
        self.until('the telly to come on', lambda: self.tile(7).get('state') == 'on')
        self.assertEqual(home.calls[-1][0], 'media_player.toggle')

    def test_details(self):
        self.start(self.home())
        self.refresh()
        for key, big, lines in (('3', '21.46°C', ['Changed 5 minutes ago']), ('4', '19.5°', ['Set to 21°', 'Heat, heating', 'Changed 5 minutes ago']),
                                ('8', 'Not found', ['Home Assistant has nothing called', 'light.gone']), ('9', 'Unavailable', ['Changed 5 minutes ago'])):
            self.press(key)
            self.until(big, lambda: self.page.get('big') == big)
            self.assertEqual((self.page['lines'], self.page['keys']), (lines, ['All']))
            self.press('soft2')
            self.until('all of them', lambda: 'tiles' in self.page)

    def test_locks_and_garage_doors_are_only_shown(self):
        home = self.home()
        self.start(home)
        self.refresh()
        for key, big in (('5', 'Unlocked'), ('6', 'Closed')):
            self.press(key)
            self.until(big, lambda: self.page.get('big') == big)
            self.press('soft2')
            self.until('all of them', lambda: 'tiles' in self.page)
        self.assertEqual(home.calls, [])

    def test_volume_from_any_page(self):
        home = self.home()
        self.start(home, player='media_player.kitchen')
        kitchen = home.states['media_player.kitchen']['attributes']
        self.press('volumeUp', None)
        self.until('the level', lambda: self.alerts == ['Volume 45%'])
        self.until('it to go again', lambda: self.alerts[-1] == '')
        for _ in range(5):
            self.press('volumeDown', None)
        self.until('five presses', lambda: 'Volume 20%' in self.alerts)
        self.press('mute', None)
        self.until('mute', lambda: 'Muted' in self.alerts)
        wait('it to arrive', lambda: kitchen == {'volume_level': 0.2, 'is_volume_muted': True, 'supported_features': 13})
        self.assertEqual(self.page, {}, 'no page was asked for')

    def test_volume_says_what_is_wrong(self):
        home = self.home()
        del home.states['media_player.kitchen']['attributes']['volume_level']
        home.states['media_player.kitchen']['state'] = 'off'
        self.start(home, player='media_player.kitchen')
        self.press('volumeUp', None)
        self.until('it to say', lambda: 'Speaker is off' in self.alerts)
        self.start(home, player='media_player.nope')
        self.press('volumeUp', None)
        self.until('it to say', lambda: 'No media_player.nope' in self.alerts)
        self.assertEqual(home.calls, [])

    def test_keys_reach_automations_without_an_administrator(self):
        home = self.home()
        home.states['script.softkey_key'] = {'entity_id': 'script.softkey_key', 'state': 'off', 'attributes': {}}
        self.start(home)
        self.refresh()
        for key in ('*', '#', '0', 'soft3', 'up'):
            self.press(key)
        wait('the events', lambda: len(home.events) == 5)
        self.assertEqual({(kind, data['key']) for kind, data in home.events},
                         {('softkey_key', key) for key in ('star', 'hash', 'number0', 'soft3', 'up')})
        self.assertEqual(home.refusals, 0)

    def test_no_script_is_not_a_fault(self):
        home = self.home()
        self.start(home)
        self.refresh()
        self.press('*')
        self.until('the page', lambda: self.page)
        time.sleep(0.3)
        asked = home.asked
        self.press('*')
        time.sleep(0.3)
        self.assertEqual((home.asked, home.calls, home.refusals), (asked, [], 0))

    def test_sending_events_directly(self):
        home = self.home(is_admin=True)
        self.start(home, keys='Directly, as an administrator')
        self.refresh()
        self.press('5')
        wait('the event', lambda: home.events == [('softkey_key', {'key': 'number5'})])
        # Anyone else is refused, and it does not go on trying
        home = self.home()
        self.start(home, keys='Directly, as an administrator')
        self.refresh()
        self.logged = ''
        self.press('*')
        self.until('it to say so', lambda: 'administrator' in self.logged)
        self.press('*')
        self.refresh()
        self.assertEqual(home.refusals, 1)
        self.assertEqual(len(self.page['tiles']), 9)

    def test_a_wrong_token_is_only_tried_once(self):
        home = self.home()
        self.start(home, token='wrong', player='media_player.kitchen')
        self.press('*')     # before the first page
        self.refresh()
        self.until('it to say so', lambda: self.page.get('big') == 'Wrong token')
        for key in ('1', 'volumeUp', '*'):
            self.press(key)
        self.refresh()
        self.assertEqual(self.page['big'], 'Wrong token')
        self.assertEqual(home.refusals, 1)
        self.press('soft2')
        self.until('another try', lambda: home.refusals == 2)

    def test_unreachable_and_back(self):
        home = self.home()
        self.start(home)
        self.refresh()
        home.close()
        self.refresh()
        self.assertEqual(self.page['big'], "Can't reach it")
        self.assertIn(home.address, self.page['lines'])
        self.start(self.home(), address='http://127.0.0.1:1')
        self.refresh()
        self.assertEqual(self.page['big'], "Can't reach it")

    def test_not_set_up(self):
        self.start()
        self.refresh()
        self.assertEqual(self.page['big'], 'Not set up yet')
        home = self.home()
        self.start(home, items='')
        self.refresh()
        self.assertEqual((self.page['big'], home.asked), ('Nothing yet', 0))

    def test_many_presses_never_ask_for_too_much_at_once(self):
        home = self.home()
        home.slow = 0.1
        home.states['script.softkey_key'] = {'entity_id': 'script.softkey_key', 'state': 'off', 'attributes': {}}
        self.start(home, player='media_player.kitchen')
        self.refresh()
        for _ in range(4):
            for key in ('1', '2', '*', 'volumeUp'):
                self.press(key)
            self.plugin.send({'type': 'refresh', 'page': 'house', 'hours': '24'})
        wait('all of it', lambda: len(home.events) == 12)
        self.refresh()
        self.assertTrue(self.plugin.is_running)
        self.assertLessEqual(home.most, 4)

    def test_asks_for_nothing_when_not_on_screen(self):
        home = self.home()
        self.start(home)
        self.refresh()
        asked = home.asked
        time.sleep(1.5)
        self.assertEqual(home.asked, asked)


@unittest.skipUnless(shutil.which('node', path=plugins.PATH) or shutil.which('node'), 'needs nodejs')
class OnTheGlassTest(LinuxTest):
    """All of it together, down to the pixels"""

    def test_from_key_to_glass(self):
        home = PretendHomeAssistant()
        self.addCleanup(home.close)
        config = f'''[keys]
soft3 = "home-assistant/house"
[plugins.home-assistant]
on = true
address = "{home.address}"
token = "{TOKEN}"
player = "media_player.kitchen"
items = """
{ITEMS}
"""
'''
        with self.running(config) as (app, sim):
            plugin = next(p for p in app.plugins if p.id == 'home-assistant')
            sim.press('top3')
            wait('the tiles', lambda: plugin.pages.get('house', {}).get('tiles') and self.shows(sim, app))
            sim.press('1')
            wait('the lamp', lambda: home.states['light.lamp']['state'] == 'on')
            sim.press('enter')
            wait('home', lambda: app.route == 'home')
            sim.press('top2')
            wait('the clock', lambda: app.route != 'home' and app.route[1] == 'clock')
            sim.press('volume_up')
            wait('the level over the clock', lambda: plugin.alert == 'Volume 45%' and self.shows(sim, app))
            wait('it to go', lambda: plugin.alert is None)


# Only this file's own, not test_linux again
def load_tests(loader, _, __):
    suite = unittest.TestSuite([loader.loadTestsFromTestCase(HomeAssistantTest)])
    suite.addTest(OnTheGlassTest('test_from_key_to_glass'))
    return suite


if __name__ == '__main__':
    unittest.main()
