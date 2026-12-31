#!/usr/bin/env python3
"""Makes core/zones.inc: every time zone's name and its present rule, from this computer's copy of the IANA list."""
import sys
import zoneinfo
from pathlib import Path

rules = {}
for name in sorted(zoneinfo.available_timezones()):
    if not name.startswith(('posix', 'right', 'Factory', 'localtime')):
        data = (Path('/usr/share/zoneinfo') / name).read_bytes()
        rules.setdefault(data.rsplit(b'\n', 2)[1].decode(), []).append(name)
text = ''.join(f'{rule} {",".join(names)}\n' for rule, names in sorted(rules.items()))
version = Path('/usr/share/zoneinfo/tzdata.zi').read_text().split()[2]
Path(sys.argv[1]).write_text(f'// Made by tools/zones.py from the IANA time zone list, {version}\nR"zones({text})zones"\n')
