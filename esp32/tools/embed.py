#!/usr/bin/env python3
"""Writes the website (squeezed) and the plugins that come with the firmware into one C++ file, as part of building."""
import gzip
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
WEB = [('/', 'text/html; charset=utf-8', 'index.html'), ('/design.css', 'text/css', 'design.css'), ('/softkey.css', 'text/css', 'softkey.css'), ('/inter.woff2', 'font/woff2', 'inter.woff2'),
       ('/app.js', 'text/javascript', 'app.js'), ('/inter-licence.txt', 'text/plain; charset=utf-8', 'OFL-Inter.txt')]
# folder, and whether it is on to begin with
PLUGINS = [(HERE / 'plugins/clock', True), (HERE / 'plugins/servers', False), (HERE.parent / 'plugins/optional/home-assistant', False)]


def array(data):
    return ','.join(map(str, data))


def main(target):
    out = ['// Made by tools/embed.py. Change the files it came from instead.', '#include "built_in.h"', 'namespace softkey {']
    rows = []
    for i, (path, kind, name) in enumerate(WEB):
        data = gzip.compress((HERE / 'web' / name).read_bytes(), 9, mtime=0)
        out.append(f'static const unsigned char web{i}[] = {{{array(data)}}};')
        rows.append(f'{{"{path}", "{kind}", {{reinterpret_cast<const char *>(web{i}), sizeof web{i}}}}}')
    out.append(f'std::vector<WebFile> web_files() {{ return {{{", ".join(rows)}}}; }}')
    rows = []
    for i, (folder, is_basic) in enumerate(PLUGINS):
        for name in ('plugin.json', 'plugin.js'):
            out.append(f'static const unsigned char {name.replace(".", "_")}{i}[] = {{{array((folder / name).read_bytes())},0}};')
        rows.append(f'{{reinterpret_cast<const char *>(plugin_json{i}), reinterpret_cast<const char *>(plugin_js{i}), {str(is_basic).lower()}}}')
    out.append(f'std::vector<BuiltIn> built_ins() {{ return {{{", ".join(rows)}}}; }}')
    Path(target).write_text('\n'.join(out) + '\n}\n')


if __name__ == '__main__':
    main(sys.argv[1])
