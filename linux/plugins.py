"""Runs plugins: ordinary programs that swap lines of JSON. See plugins/README.md."""
import json
import logging
import os
import re
import shutil
import signal
import subprocess
import threading
from pathlib import Path

PATH = '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
LONGEST_LINE = 1_000_000
EVERYWHERE = ('volumeUp', 'volumeDown', 'mute')     # the only keys a plugin can have from any page


class BadPlugin(Exception):
    """Its plugin.json is missing something"""


def javascript(folder):
    """
    The command for a plugin with a "script". The options trust the certificates this
    machine trusts, stop text being run as code, and keep Node small.
    """
    node = shutil.which('node', path=PATH) or shutil.which('node') or 'node'
    return [node, '--no-warnings', '--use-openssl-ca', '--disallow-code-generation-from-strings',
            '--max-old-space-size=32', '--max-semi-space-size=1', str(Path(__file__).resolve().parent / 'javascript.js'), str(folder.resolve())]


class Plugin:
    """
    One plugin. `events` is a queue that gets (plugin, run number, line) for
    every line it writes, and None for the line when it has ended.
    """

    def __init__(self, folder, is_basic, events):
        self.folder = Path(folder)
        self.is_basic = is_basic
        self.pages = {}
        self.alert = None
        self.problem = None         # why it is not running, if it should be
        self.run_number = 0         # so late lines from an earlier run are ignored
        self._events = events
        self._process = None
        try:
            manifest = json.loads((self.folder / 'plugin.json').read_text())
            self.id, self.name = manifest['id'], str(manifest['name'])
            self.page_info = {page['id']: page for page in manifest['pages']}
            self.settings = {setting['key']: setting for setting in manifest.get('settings', [])}
            self.is_script = 'script' in manifest
            self._command = javascript(self.folder) if self.is_script else [str(part) for part in manifest['run']]
            wanted = manifest.get('everywhere', [])
            # Either a list of keys, or those keys and the setting that has to be filled in first
            self.everywhere_needs = wanted.get('needs') if isinstance(wanted, dict) else None
            self.everywhere = [key for key in (wanted['keys'] if isinstance(wanted, dict) else wanted) if key in EVERYWHERE]
        except (OSError, ValueError, KeyError, TypeError) as e:
            raise BadPlugin(f'{self.folder}: plugin.json is missing or not right ({e!r})') from e
        if not isinstance(self.id, str) or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', self.id):
            raise BadPlugin(f'{self.folder}: the id can only have letters, numbers, dots and dashes')
        if not self._command or not self.page_info:
            raise BadPlugin(f'{self.folder}: it needs a command to run and at least one page')

    @property
    def is_running(self):
        return self._process is not None

    def start(self, settings):
        self.stop()
        self.run_number += 1
        self.problem = None
        own = self.folder / self._command[0]
        command = [str(own), *self._command[1:]] if os.access(own, os.X_OK) and own.is_file() else self._command
        environment = {'PATH': PATH, 'HOME': os.environ.get('HOME', '/'), 'LANG': os.environ.get('LANG', 'C.UTF-8')}
        environment |= {name: os.environ[name] for name in ('STATE_DIRECTORY', 'XDG_STATE_HOME') if name in os.environ}
        try:
            self._process = subprocess.Popen(
                command, cwd=self.folder, env=environment, start_new_session=True,
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        except OSError as e:
            self.problem = 'Needs nodejs, which is not installed' if self.is_script else f'Could not start: {e.strerror}'
            return logging.getLogger('softkey').warning('%s: %s', self.name, self.problem)
        os.set_blocking(self._process.stdin.fileno(), False)    # a stuck plugin must not stop the others
        threading.Thread(target=self._read, args=(self._process, self.run_number), daemon=True).start()
        chosen = {key: settings.get(key, setting.get('initial') or '') for key, setting in self.settings.items()}
        self.send({'type': 'start', 'settings': chosen})

    def stop(self):
        """Ask it to finish. It has a second before it is made to."""
        process, self._process = self._process, None
        self.pages, self.alert = {}, None
        if process is None:
            return None
        self._write(process, {'type': 'stop'})
        try:
            process.stdin.close()
        except OSError:
            pass
        ending = threading.Thread(target=self._end, args=(process,))
        ending.start()
        return ending

    @staticmethod
    def _end(process):
        try:
            process.wait(1)
        except subprocess.TimeoutExpired:
            pass
        try:
            os.killpg(process.pid, signal.SIGKILL)      # and anything it left behind
        except (ProcessLookupError, PermissionError):
            pass
        process.wait()

    def ended(self):
        """Called when the program has finished without being asked"""
        process = self._process
        self.stop()
        code = process.wait() if process else 0
        self.problem = f'Stopped with error {code}' if code else 'Finished by itself'

    def send(self, message):
        if self._process:
            self._write(self._process, message)

    @staticmethod
    def _write(process, message):
        line = json.dumps(message, separators=(',', ':'), ensure_ascii=False) + '\n'
        try:
            os.write(process.stdin.fileno(), line.encode())
        except (OSError, ValueError):
            pass        # it has gone, or is not reading

    def _read(self, process, run_number):
        with process.stdout as output:
            while line := output.readline(LONGEST_LINE):
                self._events.put((self, run_number, line.decode(errors='replace').strip()))
        self._events.put((self, run_number, None))


def find(folder, is_basic, events):
    """Every plugin in a folder, and a list of what was wrong with the others"""
    plugins, problems = [], []
    folder = Path(folder)
    for inside in sorted(folder.iterdir()) if folder.is_dir() else []:
        if inside.is_dir() and not inside.name.startswith('.'):
            try:
                plugins.append(Plugin(inside, is_basic, events))
            except BadPlugin as e:
                problems.append(str(e))
    return plugins, problems
