"""JavaScript plugins on Linux: what they can do, and what they are stopped from doing"""
import http.server
import json
import os
import queue
import shutil
import socket
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent), str(HERE.parent / 'linux')]

import plugins      # noqa: E402
import softkey      # noqa: E402


class Web(http.server.BaseHTTPRequestHandler):
    """/to?ADDRESS sends you there, /big is too big, /slow is slow. Anything else says what it was sent."""

    def do_GET(self):
        body = self.rfile.read(int(self.headers.get('Content-Length', 0))).decode()
        path, _, rest = self.path.partition('?')
        if path == '/to':
            self.send_response(302)
            self.send_header('Location', rest)
            self.send_header('Content-Length', '0')
            return self.end_headers()
        if path == '/slow':
            time.sleep(3)
        said = json.dumps({'method': self.command, 'body': body, 'key': self.headers.get('Authorization')})
        said = 'x' * 300_000 if path == '/big' else said
        try:
            self.send_response(404 if path == '/missing' else 200)
            self.send_header('X-Thing', 'yes')
            self.send_header('Content-Length', str(len(said)))
            self.end_headers()
            self.wfile.write(said.encode())
        except OSError:
            pass

    do_POST = do_GET

    def log_message(self, *_):
        pass


@unittest.skipUnless(shutil.which('node', path=plugins.PATH) or shutil.which('node'), 'needs nodejs')
class JavaScriptTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        os.environ['STATE_DIRECTORY'] = str(self.folder / 'state')
        self.addCleanup(os.environ.pop, 'STATE_DIRECTORY')

    def web(self, address='127.0.0.1'):
        server = http.server.ThreadingHTTPServer((address, 0), Web)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        return server.server_port

    def start(self, script, settings=None, **extra):
        """A running plugin, and a function that waits for its next message"""
        inside = self.folder / 'test'
        inside.mkdir(exist_ok=True)
        keys = [{'key': key, 'label': key, 'kind': 'text'} for key in settings or {}]
        (inside / 'plugin.json').write_text(json.dumps(
            {'id': 'test', 'name': 'Test', 'script': 'plugin.js', 'pages': [{'id': 'p', 'name': 'P'}], 'settings': keys, **extra}))
        (inside / 'plugin.js').write_text(script)
        events = queue.Queue()
        plugin = plugins.Plugin(inside, False, events)
        plugin.start(settings or {})
        self.addCleanup(lambda: (ending := plugin.stop()) and ending.join())

        def hear():
            line = events.get(timeout=15)[2]
            return None if line is None else json.loads(line)
        return plugin, hear

    def says(self, script, *expected, **extra):
        """What it logs, in order"""
        _, hear = self.start(script, **extra)
        for text in expected:
            self.assertEqual(hear(), {'type': 'log', 'text': text})

    def stops(self, script, why, **extra):
        _, hear = self.start(script, **extra)
        self.assertIn(why, hear()['text'])
        self.assertIsNone(hear())

    def test_everything_it_can_do(self):
        plugin, hear = self.start('''
            log(`hello ${settings.who}`)
            on("refresh", (page, { hours }) => show(page, { title: "Hours", big: hours }))
            on("key", (key, page) => { alert(`${key} ${page}`, { sound: true }); home() })
            on("stop", () => log("bye"))''', {'who': 'you'})
        self.assertEqual(hear(), {'type': 'log', 'text': 'hello you'})
        plugin.send({'type': 'refresh', 'page': 'p', 'hours': '24'})
        self.assertEqual(hear(), {'type': 'page', 'page': 'p', 'content': {'title': 'Hours', 'big': '24'}})
        plugin.send({'type': 'key', 'page': None, 'key': 'mute'})
        self.assertEqual(hear(), {'type': 'alert', 'text': 'mute null', 'sound': True})
        self.assertEqual(hear(), {'type': 'home'})
        plugin.stop().join()
        self.assertEqual(hear(), {'type': 'log', 'text': 'bye'})

    def test_knows_whether_a_key_was_confirmed(self):
        plugin, hear = self.start('on("key", (key, page, { confirmed }) => log(`${key} ${confirmed}`))')
        for extra, expected in (({}, 'false'), ({'confirmed': True}, 'true'), ({'confirmed': 'yes'}, 'false')):
            plugin.send({'type': 'key', 'page': 'p', 'key': 'soft2', **extra})
            self.assertEqual(hear()['text'], f'soft2 {expected}')

    def test_timers_and_time(self):
        self.says('''
            let n = 0
            const never = after(0.1, () => log("never"))
            cancel(never)
            const id = every(0.05, () => { log(`${++n}`); if (n === 2) { cancel(id); after(0.1, () => log("after")) } })
            const now = time("Asia/Tokyo")
            log(`${now.hour >= 0 && now.year > 2025} ${typeof now.weekday} ${time("Not/Real")}`)
            log(`${time().date}`)''',
                  'true string null', time.strftime('%Y-%m-%d'), '1', '2', 'after')

    def test_store_is_kept(self):
        self.says('log(String(store.get("a"))); store.set("a", "1"); log(store.get("a"))', 'null', '1')
        self.says('log(store.get("a")); try { store.set("b", "x".repeat(5000)) } catch (e) { log(e.message) }',
                  '1', 'store is only for small values')

    def test_http(self):
        port = self.web()
        with socket.socket() as free:
            free.bind(('127.0.0.1', 0))
            closed = free.getsockname()[1]
        self.says(f'''(async () => {{
            const reply = await http("http://127.0.0.1:{port}/a", {{ method: "POST", headers: {{ Authorization: "k" }}, body: "hi" }})
            log(`${{reply.status}} ${{reply.headers["x-thing"]}} ${{Object.values(reply.json())}}`)
            log(`${{(await http("http://127.0.0.1:{port}/missing")).status}}`)
            log(`${{await connect("127.0.0.1", {port}, 2)}} ${{await connect("127.0.0.1", {closed}, 2)}}`)
            await http("http://127.0.0.1:{closed}/").catch(e => log(e.message))
            await http("http://127.0.0.1:{port}/slow", {{ timeout: 1 }}).catch(e => log(e.message))
        }})()''', '200 yes POST,hi,k', '404', 'true false', 'Refused the connection', 'No answer in time', hosts=['127.0.0.1'])

    def test_only_goes_where_it_said(self):
        port, other = self.web(), self.web('127.0.0.2')
        self.says(f'''(async () => {{
            const go = (...all) => http(...all).then(r => log(`key ${{r.json().key}}`), e => log(e.message))
            await go("http://localhost:{port}/")
            await go("http://127.0.0.1:{port}/to?http://localhost:{port}/")
            await go("http://127.0.0.1:{port}/to?/", {{ headers: {{ Authorization: "k" }} }})
            await go("http://127.0.0.1:{port}/to?http://127.0.0.2:{other}/", {{ headers: {{ Authorization: "k" }} }})
            await go("file:///etc/passwd")
            await connect("localhost", {port}, 1).catch(e => log(e.message))
            await ping("localhost", 1).catch(e => log(e.message))
        }})()''', "localhost is not one of this plugin's hosts", "localhost is not one of this plugin's hosts", 'key k', 'key null',
                  'Only http and https addresses work', "localhost is not one of this plugin's hosts", "localhost is not one of this plugin's hosts",
                  settings={'address': f'http://127.0.0.1:{port}/x'}, hosts=['setting:address', '127.0.0.2'])

    def test_no_hosts_means_nowhere(self):
        self.says('http("http://127.0.0.1/").catch(e => log(e.message))', "127.0.0.1 is not one of this plugin's hosts")

    def test_nothing_else_is_in_reach(self):
        self.says('''
            log(["process", "require", "console", "fetch", "setTimeout", "WebAssembly", "Intl", "host"].map(name => typeof globalThis[name]).join())
            for (const fn of [log, http, show, on, settings.constructor, http("x").catch(() => {}).constructor]) {
                try { log(String(fn.constructor("return process")())) } catch (e) { log(e.name) }
            }''', ','.join(['undefined'] * 8), *['EvalError'] * 6)
        self.stops('import("node:fs")', 'import')

    def test_going_over_a_limit_stops_it(self):
        port = self.web()
        self.stops('while (true) {}', '2 seconds')
        self.stops('after(0.05, async () => { await null; while (true) {} })', '2 seconds')
        self.stops('const kept = []; every(0.05, () => kept.push(Array.from({ length: 20000 }, (_, i) => i + 0.5)))', '1 MB')
        self.stops('/*' + 'x' * 70_000 + '*/', '64 KB')
        self.stops(f'for (let i = 0; i < 5; i++) http("http://127.0.0.1:{port}/slow")', 'more than 4', hosts=['127.0.0.1'])

    def test_a_huge_reply_is_only_refused(self):
        self.says(f'http("http://127.0.0.1:{self.web()}/big").catch(e => log(e.message))', 'The reply was over 256 KB', hosts=['127.0.0.1'])

    def test_mistakes_do_not_stop_it(self):
        plugin, hear = self.start('''
            on("refresh", () => { throw new Error("one") })
            on("key", async () => { await null; nope() })''')
        plugin.send({'type': 'refresh', 'page': 'p', 'hours': '24'})
        self.assertIn('Error: one', hear()['text'])
        plugin.send({'type': 'key', 'page': 'p', 'key': '1'})
        self.assertIn('nope is not defined', hear()['text'])
        self.assertTrue(plugin.is_running)

    def test_making_rubbish_is_not_a_fault(self):
        self.says('let n = 0; const id = every(0.05, () => { Array.from({ length: 50000 }, (_, i) => i + 0.5); if (++n === 20) { cancel(id); log("fine") } })', 'fine')

    def test_a_mistake_in_the_script_says_where(self):
        self.stops('\n\nlet = 5 5', 'plugin.js:3')

    def test_says_so_without_node(self):
        real, plugins.javascript = plugins.javascript, lambda folder: ['/nonexistent/node']
        self.addCleanup(setattr, plugins, 'javascript', real)
        with self.assertLogs('softkey', 'WARNING'):
            plugin, _ = self.start('')
        self.assertIn('Needs nodejs', plugin.problem)


class EverywhereTest(unittest.TestCase):
    """Keys that a plugin asks for from any page"""

    def app(self, config='', everywhere=('volumeUp', 'ok', 'nonsense')):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        inside = Path(folder.name) / 'plugins/loud'
        inside.mkdir(parents=True)
        (inside / 'plugin.json').write_text(json.dumps(
            {'id': 'loud', 'name': 'Loud', 'run': ['cat'], 'pages': [{'id': 'p'}], 'settings': [{'key': 'player', 'label': 'Player', 'kind': 'text'}],
             'everywhere': everywhere}))
        path = Path(folder.name) / 'config.toml'
        path.write_text('[plugins.loud]\non = true\n' + config)
        app = softkey.Softkey(softkey.Config(path))
        self.assertEqual(app.remarks, [])
        app.loud = next(p for p in app.plugins if p.id == 'loud')
        app.loud._process = True        # as if it were running
        app.sent = []
        app.loud.send = app.sent.append
        return app

    def test_only_once_its_setting_is_filled_in(self):
        wanted = {'keys': ['volumeUp'], 'needs': 'player'}
        self.assertFalse(self.app(everywhere=wanted).config.has_everywhere(self.app(everywhere=wanted).loud, 'volumeUp'))
        app = self.app('player = "one"', wanted)
        app.press('volumeUp')
        self.assertEqual(len(app.sent), 1)

    def test_not_while_a_question_is_up(self):
        app = self.app()
        app.question = softkey.Question(app.loud, 'p', 'soft2', 'Sure?')
        app.press('volumeUp')
        self.assertEqual(app.sent, [])

    def test_from_any_page_even_in_the_dark(self):
        app = self.app()
        clock = next(p for p in app.plugins if p.id == 'clock')
        clock.pages['clock'] = {'title': 'Clock'}
        for app.route in ('home', 'more', (clock, 'clock')):
            app.is_dim = True
            app.press('volumeUp')
            self.assertEqual(app.sent.pop(), {'type': 'key', 'page': None, 'key': 'volumeUp'})
            self.assertFalse(app.is_dim)
            before = app.picture().tobytes()
            app.loud.alert = 'Kitchen 40%'
            self.assertNotEqual(app.picture().tobytes(), before, 'the answer shows')
            app.loud.alert = None

    def test_answers_do_not_linger_over_other_pages(self):
        app = self.app()
        app.route = 'more'
        before = app.picture().tobytes()
        app.press('volumeUp')
        app.loud.alert = 'Something lasting'
        app._answering = app.loud, 0
        self.assertEqual(app.picture().tobytes(), before)

    def test_only_what_it_may_have_and_you_can_refuse(self):
        app = self.app()
        app.route = 'more'
        app.press('ok')
        self.assertEqual((app.route, app.sent), ('home', []))
        app = self.app('everywhere = false')
        app.press('volumeUp')
        self.assertEqual(app.sent, [])


if __name__ == '__main__':
    unittest.main()
