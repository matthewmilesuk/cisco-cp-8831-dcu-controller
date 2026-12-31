"""
Looks for a newer version in this project's releases on GitHub.

The rules are the same on every kind of computer: nothing is believed until its
signature is checked, and it only ever goes up a version. This part needs no
special rights. Installing is a separate command, in update.py.
"""
import base64
import binascii
import hashlib
import http.client
import json
import re
import subprocess
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from pathlib import Path

HERE = Path(__file__).resolve().parent
VERSION = (HERE / 'version.txt').read_text().strip()
# The public half of the key that signs releases
KEY = '3rK5kyo8k8Ly9hy/9rR3XqQnc8uijf6Pj5qSwKJnsxI='
ADDRESS = 'https://github.com/matthewmilesuk/cisco-cp-8831-dcu-controller/releases/latest/download/'
BIGGEST = 50 << 20
OPENSSL = '/usr/bin/openssl'
IS_INSTALLED = HERE == Path('/opt/softkey/linux')
# What comes before the 32 bytes of any Ed25519 public key, in the form openssl reads (RFC 8410)
KEY_START = bytes.fromhex('302a300506032b6570032100')

UNSIGNED = "This update isn't signed properly, so it wasn't installed."
UNREACHABLE = "Couldn't reach GitHub."
CHANGED = "The download isn't what it should be, so it wasn't installed."
WRONG = "The list of updates isn't right. Try again later."


class Problem(Exception):
    """Something to tell the person, in plain words"""


class NothingYet(Problem):
    """There isn't one to find, which isn't a fault"""


class TooBig(Exception):
    pass


@dataclass(frozen=True)
class Update:
    """A newer version, which has been checked to be ours"""
    version: str
    file: str
    sha256: str
    size: int
    notes: str = ''


def numbers(version):
    """'0.10.2' as numbers, or None if it's anything else"""
    if not isinstance(version, str) or not re.fullmatch(r'[0-9]{1,6}(\.[0-9]{1,6}){1,3}', version, re.ASCII):
        return None
    parts = [int(part) for part in version.split('.')]
    return tuple(parts + [0] * (4 - len(parts)))


def is_github(url):
    parts = urllib.parse.urlsplit(url)
    host = (parts.hostname or '').lower()
    return parts.scheme == 'https' and (host == 'github.com' or host.endswith('.githubusercontent.com'))


class Updates:
    """The usual one is Updates(). Only the tests give it anything else, and nothing outside the program can."""

    def __init__(self, key=KEY, address=ADDRESS, is_allowed=is_github, installed=VERSION):
        self.key, self.address, self.is_allowed, self.installed = key, address, is_allowed, installed

    def look(self):
        """An Update if there is a newer version, or None if there isn't one. Raises Problem."""
        listing = self._fetch('softkey-updates.json', 64 << 10)
        if listing is None:
            raise NothingYet('No updates yet.')
        signature = self._fetch('softkey-updates.json.sig', 1 << 10)
        if signature is None or not self.is_ours(listing, signature):
            raise Problem(UNSIGNED)
        # From here on it's ours, but a mistake could still have been made
        try:
            listing = json.loads(listing)
            if listing['format'] != 1:
                raise Problem("This version is too old to update itself. Download the new one from the project's page.")
            entry = listing['platforms'].get('linux')
            if entry is None:
                raise NothingYet('No updates yet.')
            new = Update(entry['version'], entry['file'], entry['sha256'], entry['size'], plain(entry.get('notes')))
            if not (numbers(new.version) and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]{0,99}\.deb', new.file) and
                    re.fullmatch(r'[0-9a-f]{64}', new.sha256) and type(new.size) is int and 0 < new.size <= BIGGEST):
                raise Problem(WRONG)
        except (ValueError, KeyError, TypeError, AttributeError, RecursionError):
            raise Problem(WRONG) from None
        return new if numbers(new.version) > numbers(self.installed) else None

    def is_ours(self, data, signature):
        """Python has nothing for this by itself, but openssl is on every system this runs on"""
        try:
            key, signature = (base64.b64decode(text, validate=True) for text in (self.key, signature.strip()))
        except (binascii.Error, ValueError):
            return False
        if len(key) != 32 or len(signature) != 64:
            return False
        with tempfile.TemporaryDirectory(prefix='softkey-') as folder:
            place = Path(folder)
            (place / 'key').write_bytes(KEY_START + key)
            (place / 'data').write_bytes(data)
            (place / 'signature').write_bytes(signature)
            try:
                done = subprocess.run([OPENSSL, 'pkeyutl', '-verify', '-pubin', '-keyform', 'DER', '-inkey', place / 'key', '-rawin',
                                       '-in', place / 'data', '-sigfile', place / 'signature'],
                                      env={}, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)
            except (OSError, subprocess.TimeoutExpired):
                raise Problem("Couldn't check the signature, as openssl isn't working. Nothing was installed.") from None
        return done.returncode == 0

    def download(self, update):
        """The package, once it's sure it's the right one"""
        try:
            data = self._fetch(update.file, update.size, 600)
        except Problem as e:
            raise Problem(CHANGED if str(e) == UNSIGNED else str(e)) from None
        if data is None:
            raise Problem(UNREACHABLE)
        if len(data) != update.size or hashlib.sha256(data).hexdigest() != update.sha256:
            raise Problem(CHANGED)
        return data

    def _fetch(self, name, limit, seconds=30):
        """None if it isn't there"""
        try:
            return get(self.address + name, limit, seconds, self.is_allowed)
        except TooBig:
            raise Problem(UNSIGNED) from None
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None
            raise Problem(UNREACHABLE) from None
        except (OSError, http.client.HTTPException, ValueError):
            raise Problem(UNREACHABLE) from None


class Redirects(urllib.request.HTTPRedirectHandler):
    def __init__(self, is_allowed):
        self.is_allowed = is_allowed

    def redirect_request(self, request, reply, code, message, headers, url):
        if not self.is_allowed(url):
            raise urllib.error.URLError('It was sent somewhere else')
        return super().redirect_request(request, reply, code, message, headers, url)


def get(url, limit, seconds, is_allowed):
    if not is_allowed(url):
        raise ValueError(url)
    ends = time.monotonic() + seconds
    data = b''
    request = urllib.request.Request(url, headers={'User-Agent': 'Softkey'})
    with urllib.request.build_opener(Redirects(is_allowed)).open(request, timeout=20) as reply:
        while part := reply.read(min(64 << 10, limit + 1 - len(data))):
            data += part
            if len(data) > limit:
                raise TooBig
            if time.monotonic() > ends:
                raise TimeoutError
    return data


def plain(text):
    """One line that can't do anything clever to a terminal"""
    text = ' '.join(text.split()) if isinstance(text, str) else ''
    return ''.join(letter for letter in text if letter.isprintable())[:500]


def how_installed():
    """'package', 'script' for install.sh, or None if it's only running from a folder"""
    if not IS_INSTALLED:
        return None
    try:
        said = subprocess.run(['dpkg-query', '-W', '-f', '${db:Status-Status}', 'softkey'], capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        return 'script'
    return 'package' if said.returncode == 0 and said.stdout != 'config-files' and said.stdout != 'not-installed' else 'script'
