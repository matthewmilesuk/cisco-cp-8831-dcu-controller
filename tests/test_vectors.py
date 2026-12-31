"""The packets both drivers must send. See protocol/vectors/README.md."""
import sys
import unittest
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from cisco_8831_dcu import LCDDisplay


class VectorsTest(unittest.TestCase):
    def test_packets(self):
        sent = []

        class Output:
            def write(self, packet):
                sent.append(bytes(packet).hex())

        lcd = LCDDisplay(Output())
        lcd.backlight(True)
        lcd.backlight(False)
        for level in (1, 15, 30):
            lcd.contrast(level)
        with Image.open(ROOT / 'protocol/vectors/pattern.pbm') as pattern:
            lcd.screen(pattern.convert('1'))
        self.assertEqual(sent, (ROOT / 'protocol/vectors/packets.txt').read_text().split())


if __name__ == '__main__':
    unittest.main()
