"""
Sets up Wi-Fi the way Espressif's phone apps do, with the client that comes with ESP-IDF. Over http, as QEMU has no Bluetooth:
only that last step differs. Needs IDF_PATH, and the Python packages protobuf and cryptography.
"""
import http.client
import os
import sys

sys.path.insert(0, os.path.join(os.environ['IDF_PATH'], 'tools/esp_prov'))
import prov                                     # noqa: E402
from security.security2 import Security2        # noqa: E402


class Phone:
    def __init__(self, port):
        self.port = port
        self.cookie = None
        self.sent = b''             # everything, as someone listening in would hear it

    def ask(self, place, data):
        data = data.encode('latin-1') if isinstance(data, str) else data
        self.sent += data
        connection = http.client.HTTPConnection('127.0.0.1', self.port, timeout=60)
        try:
            connection.request('POST', f'/{place}', data, {'Content-Type': 'application/x-www-form-urlencoded', **({'Cookie': self.cookie} if self.cookie else {})})
            reply = connection.getresponse()
            heard = reply.read()
        except http.client.RemoteDisconnected:      # how it refuses
            raise PermissionError
        finally:
            connection.close()
        self.cookie = reply.getheader('Set-Cookie') or self.cookie
        self.sent += heard
        if reply.status != 200:
            raise PermissionError(reply.status)
        return heard.decode('latin-1')

    def start(self, code):
        """Raises PermissionError if the code is wrong"""
        self.lock = Security2(1, 'wifiprov', code, False)
        heard = None
        while (say := self.lock.security_session(heard)) is not None:
            heard = self.ask('prov-session', say)

    def networks(self):
        prov.scan_start_response(self.lock, self.ask('prov-scan', prov.scan_start_request(self.lock)))
        count = prov.scan_status_response(self.lock, self.ask('prov-scan', prov.scan_status_request(self.lock)))['count']
        found = []
        for at in range(0, count, 4):
            found += prov.scan_result_response(self.lock, self.ask('prov-scan', prov.scan_result_request(self.lock, at, min(4, count - at))))
        return [(one['ssid'], one['auth']) for one in found]

    def join(self, name, password):
        """True if both steps were accepted"""
        if prov.config_set_config_response(self.lock, self.ask('prov-config', prov.config_set_config_request(self.lock, name, password))) != 0:
            return False
        return prov.config_apply_config_response(self.lock, self.ask('prov-config', prov.config_apply_config_request(self.lock))) == 0

    def how(self):
        return prov.config_get_status_response(self.lock, self.ask('prov-config', prov.config_get_status_request(self.lock)))
