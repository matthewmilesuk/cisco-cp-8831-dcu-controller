"""Run by try_updates.sh, which makes the throwaway system first"""
import io
import os
import shutil
import subprocess
import sys
import tempfile
from contextlib import redirect_stdout
from pathlib import Path

if not Path('/run/throwaway').exists():
    sys.exit('This changes the system it runs in. Use tests/try_updates.sh.')

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from test_updates import Key, PretendGitHub     # noqa: E402

APP, CONFIG, PLUGIN = Path('/opt/softkey'), Path('/etc/softkey/config.toml'), Path('/etc/softkey/plugins/mine/plugin.json')
MINE = '# mine\n[screen]\nclock = 12\n'
# It runs if softkey.py can read its settings, and counts another failure each time it's asked about if it can't
SYSTEMCTL = '''#!/bin/sh
state=/run/pretend; mkdir -p $state
for what; do case $what in -*|softkey) ;; *) break ;; esac; done
case $what in
is-enabled) [ -e $state/enabled ] ;;
enable) touch $state/enabled ;;
disable) rm -f $state/enabled ;;
stop) rm -f $state/running $state/failing ;;
start|restart)
    rm -f $state/running $state/failing
    if python3 -B /opt/softkey/linux/softkey.py --config /etc/softkey/config.toml --check >/dev/null 2>&1; then echo $$ > $state/running; else touch $state/failing; fi ;;
show)
    if [ -e $state/running ]; then echo "ActiveState=active"; echo "SubState=running"; echo "MainPID=$(cat $state/running)"; echo "NRestarts=0"
    elif [ -e $state/failing ]; then echo x >> $state/failing; echo "ActiveState=active"; echo "SubState=running"; echo "MainPID=$$"; echo "NRestarts=$(wc -l < $state/failing)"
    else echo "ActiveState=inactive"; echo "SubState=dead"; fi ;;
esac
'''


def sh(*command, **more):
    return subprocess.run([str(part) for part in command], check=True, stdout=subprocess.DEVNULL, **more)


def build(folder, version, change=None):
    """A package of this version, after change(a copy of the project)"""
    with tempfile.TemporaryDirectory() as copy:
        project = Path(copy) / 'project'
        shutil.copytree(HERE.parent, project, ignore=shutil.ignore_patterns('.git', 'mac', 'esp32', 'docs', 'build'))
        if change:
            change(project)
        sh(project / 'linux/build-deb.sh', folder, env={**os.environ, 'VERSION': version})
    return folder / f'softkey_{version}_all.deb'


def edit(name, old, new):
    def change(project):
        text = (project / name).read_text()
        assert old in text, (name, old)
        (project / name).write_text(text.replace(old, new, 1))
    return change


def version():
    return (APP / 'linux/version.txt').read_text().strip()


def package():
    said = subprocess.run(['dpkg-query', '-W', '-f', '${db:Status-Status} ${Version}', 'softkey'], capture_output=True, text=True).stdout
    return said.partition(' ')[2] if said.startswith('installed ') else None


def running():
    return Path('/run/pretend/running').exists()


def main():
    Path('/run/systemd/system').mkdir(parents=True)
    real = shutil.which('systemctl')
    Path('/run/systemctl').write_text(SYSTEMCTL)
    os.unlink(real)
    shutil.copy('/run/systemctl', real)
    os.chmod(real, 0o755)
    folder = Path(tempfile.mkdtemp())
    os.chmod(folder, 0o755)
    key, github = Key(folder), PretendGitHub()

    def publish(file):
        import hashlib
        import json
        data = file.read_bytes()
        listing = json.dumps({'format': 1, 'platforms': {'linux': {'version': file.name.split('_')[1], 'file': file.name, 'sha256': hashlib.sha256(data).hexdigest(), 'size': len(data)}}}).encode()
        github.files = {'softkey-updates.json': listing, 'softkey-updates.json.sig': key.sign(listing), file.name: data}

    def update():
        """Runs the installed softkey-update, in a Python of its own, answering yes"""
        code = f'''
import sys; sys.path.insert(0, "/opt/softkey/linux")
import update, updates
update.STEADY_FOR, update.GIVE_UP_AFTER = 2, 6
update.main(updates.Updates({key.public!r}, {github.address!r}, lambda url: url.startswith({github.address!r})), lambda question: "y")'''
        done = subprocess.run(['python3', '-IB', '-c', code], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        return done.returncode, done.stdout

    def expect(name, result, code, now, words='', kind='package', is_running=True):
        said = result[1]
        seen = (result[0], version(), package(), running(), CONFIG.read_text() == MINE, PLUGIN.exists(), oct(CONFIG.stat().st_mode & 0o777))
        wanted = (code, now, now if kind == 'package' else None, is_running, True, True, '0o640')
        good = seen == wanted and words in said
        print(f'{"ok  " if good else "BAD "} {name}', flush=True)
        if not good:
            print(f'  wanted {wanted} and {words!r}\n  got    {seen}\n{said}')
            sys.exit(1)

    broken = edit('linux/softkey.py', 'def main():\n', 'def main():\n    sys.exit(3)\n')
    old = build(folder, '1.0.0')
    sh('apt-get', 'install', '-y', old, stderr=subprocess.DEVNULL)
    CONFIG.write_text(MINE)
    PLUGIN.parent.mkdir(parents=True)
    PLUGIN.write_text('{"id":"mine","name":"Mine","run":["cat"],"pages":[{"id":"p","name":"P"}]}')
    sh('systemctl', 'restart', 'softkey')
    assert (version(), package(), running()) == ('1.0.0', '1.0.0', True)
    assert os.readlink('/usr/sbin/softkey-update') == '/opt/softkey/linux/update.py' and os.access('/usr/sbin/softkey-update', os.X_OK)

    publish(build(folder, '1.1.0'))
    expect('A package is updated', update(), 0, '1.1.0', 'is installed')
    expect('Nothing more to do', update(), 0, '1.1.0', 'latest version')
    publish(old)
    expect('It never goes down', update(), 0, '1.1.0', 'latest version')

    publish(build(folder, '1.2.0', broken))
    expect('One that keeps stopping is taken out again', update(), 1, '1.1.0', 'The old version is back')
    publish(build(folder, '1.3.0', edit('linux/debian/postinst', 'set -e\n', 'set -e\nexit 1\n')))
    expect('One that will not install is taken out again', update(), 1, '1.1.0', 'The old version is back')
    publish(build(folder, '1.4.0', edit('linux/debian/control', 'Depends: ', 'Depends: no-such-package, ')))
    expect('One that needs something missing changes nothing', update(), 1, '1.1.0', 'The old version is back')
    # Going back must not make dpkg take your settings for the ones it came with, or it would replace them here
    publish(build(folder, '1.5.0', edit('linux/config.example.toml', '# Softkey settings.', '# Softkey settings, newer.')))
    expect('Your settings are kept when the usual ones change', update(), 0, '1.5.0', 'is installed')

    sh('systemctl', 'stop', 'softkey')
    publish(build(folder, '1.6.0'))
    expect('Not running before, so not running after', update(), 0, '1.6.0', "wasn't running", is_running=False)
    sh('apt-get', 'remove', '-y', 'softkey', stderr=subprocess.DEVNULL)
    assert not APP.exists() and CONFIG.read_text() == MINE and not Path('/usr/sbin/softkey-update').exists()

    sh(HERE.parent / 'linux/install.sh', stderr=subprocess.DEVNULL)
    first = version()
    assert package() is None and running()
    publish(build(folder, '2.0.0', broken))
    expect('install.sh: one that keeps stopping is taken out again', update(), 1, first, 'The old version is back', kind='script')
    publish(build(folder, '2.1.0'))
    expect('install.sh: becomes a package', update(), 0, '2.1.0', 'From now on it will be a package')
    sh('apt-get', 'purge', '-y', 'softkey', stderr=subprocess.DEVNULL)
    left = [place for place in ('/opt/softkey', '/etc/softkey', '/var/cache/softkey', '/usr/bin/softkey', '/etc/udev/rules.d/60-softkey.rules') if os.path.lexists(place)]
    print(f'{"BAD " if left else "ok  "} Nothing is left after purging', *left)
    sys.exit(1 if left else 0)


if __name__ == '__main__':
    main()
