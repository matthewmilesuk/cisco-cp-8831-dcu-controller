#!/usr/bin/python3 -IB
"""
Installs a newer version of Softkey, if there is one:

    sudo softkey-update

It says what it will do and asks first. The new version is a package, which apt
installs. If the service doesn't stay up afterwards, the old one is put back.
"""
import fcntl
import os
import shutil
import signal
import stat
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import updates      # noqa: E402

APP = Path('/opt/softkey')
KEPT = Path('/var/cache/softkey')           # the new package, and the way back
RULE = Path('/etc/udev/rules.d/60-softkey.rules')
CONFIG = Path('/etc/softkey/config.toml')
# Everything that install.sh puts in place, apart from the settings
SCRIPT_FILES = [APP, RULE, Path('/etc/systemd/system/softkey.service'), Path('/etc/sysctl.d/60-softkey.conf'),
                Path('/usr/sbin/softkey-update'), Path('/usr/bin/softkey')]
KEEP_SETTINGS = ['--force-confdef', '--force-confold']
STEADY_FOR, GIVE_UP_AFTER = 12, 60         # seconds. It restarts every 5 if it keeps failing.
ENVIRONMENT = {'PATH': '/usr/sbin:/usr/bin:/sbin:/bin', 'LC_ALL': 'C.UTF-8', 'DEBIAN_FRONTEND': 'noninteractive', 'NEEDRESTART_SUSPEND': '1',
               **{name: value for name, value in os.environ.items() if name.lower() in ('http_proxy', 'https_proxy', 'no_proxy')}}


def say(text=''):
    try:
        print(text, flush=True)
    except OSError:
        pass            # the terminal has gone, which is no reason to stop half way


def run(*command, **more):
    """True if it worked"""
    return subprocess.run([str(part) for part in command], env=ENVIRONMENT, stdin=subprocess.DEVNULL, **more).returncode == 0


def ask_for(*command):
    return subprocess.run([str(part) for part in command], env=ENVIRONMENT, stdin=subprocess.DEVNULL, capture_output=True, text=True).stdout


# The service

def service():
    """Whether it's running, and which run it is"""
    said = dict(line.partition('=')[::2] for line in ask_for('systemctl', 'show', 'softkey', '-p', 'ActiveState,SubState,MainPID,NRestarts').splitlines())
    return said.get('ActiveState') == 'active' and said.get('SubState') == 'running', (said.get('MainPID'), said.get('NRestarts'))


def stays_up():
    """Running, and the same run for long enough to be sure it isn't failing over and over"""
    ends = time.monotonic() + GIVE_UP_AFTER
    since, before = time.monotonic(), None
    while time.monotonic() < ends:
        is_running, which = service()
        if not is_running or which != before:
            since, before = time.monotonic(), which if is_running else None
        elif time.monotonic() - since >= STEADY_FOR:
            return True
        time.sleep(1)
    return False


# The way back

def pack_present(to):
    """Makes the installed package again from its own files, so the way back is always there, even with no network"""
    root = to.with_suffix('.root')
    shutil.rmtree(root, ignore_errors=True)
    (root / 'DEBIAN').mkdir(parents=True, mode=0o755)
    # dpkg's own words, less what is about this machine
    fields, skipping = [], False
    for line in ask_for('dpkg-query', '-s', 'softkey').splitlines():
        if not line.startswith(' '):
            skipping = line.split(':')[0] in ('Status', 'Conffiles', 'Config-Version')
        if not skipping:
            fields.append(line)
    (root / 'DEBIAN/control').write_text('\n'.join(fields) + '\n')
    # Without this list, going back would write over the settings
    settings = [line.split()[0] for line in ask_for('dpkg-query', '-W', '-f', '${Conffiles}', 'softkey').splitlines() if line.strip()]
    if str(CONFIG) not in settings:
        return False
    (root / 'DEBIAN/conffiles').write_text('\n'.join(settings) + '\n')
    for name in ('preinst', 'postinst', 'prerm', 'postrm'):
        if where := ask_for('dpkg-query', '--control-path', 'softkey', name).strip():
            shutil.copy(where, root / 'DEBIAN' / name)
    # As they came, not as they have been changed, or dpkg would think yours were the ones it came with
    as_they_came = {CONFIG: APP / 'linux/config.example.toml', RULE: APP / 'linux/60-softkey.rules'}
    for line in ask_for('dpkg-query', '-L', 'softkey').splitlines():
        place = Path(line)
        copy = root / line.lstrip('/')
        if place in as_they_came:
            shutil.copyfile(as_they_came[place], copy)
            copy.chmod(0o640 if place == CONFIG else 0o644)
        elif place.is_symlink() and not place.is_dir():
            copy.symlink_to(os.readlink(place))
        elif place.is_dir():
            copy.mkdir(exist_ok=True)
            copy.chmod(stat.S_IMODE(place.stat().st_mode))
        elif place.is_file():
            shutil.copy2(place, copy)
    done = run('dpkg-deb', '--root-owner-group', '-Zxz', '--build', root, to, stdout=subprocess.DEVNULL)
    shutil.rmtree(root)
    return done


def keep_present(kind):
    """Returns what puts things back as they are now, or None if that can't be promised"""
    if kind == 'package':
        old = KEPT / 'before.deb'
        if not pack_present(old):
            return None
        return lambda: run('dpkg', *KEEP_SETTINGS, '-i', old)

    folder = KEPT / 'before'
    shutil.rmtree(folder, ignore_errors=True)
    for place in SCRIPT_FILES:
        if place.is_symlink() or place.exists():
            to = folder / str(place).lstrip('/')
            to.parent.mkdir(parents=True, exist_ok=True)
            if not run('cp', '-a', place, to):
                return None

    def back():
        run('dpkg', '--remove', '--force-remove-reinstreq', 'softkey')
        shutil.rmtree(APP, ignore_errors=True)
        done = run('cp', '-a', f'{folder}/.', '/')
        run('systemctl', 'daemon-reload')
        return run('systemctl', 'enable', '--quiet', 'softkey') and run('systemctl', 'restart', 'softkey') and done
    return back


# The steps

def is_the_one(package, update):
    """The signature says it's ours. This says it's what the list promised, and not another of our files."""
    fields = [ask_for('dpkg-deb', '-f', package, name).strip() for name in ('Package', 'Version', 'Architecture')]
    return fields == ['softkey', update.version, 'all']


def install(package, back, was_running):
    """True if it's in and working. If not, it has been put back."""
    # Closing the terminal or pressing Ctrl+C now would leave it half done
    for number in (signal.SIGINT, signal.SIGHUP, signal.SIGQUIT):
        signal.signal(number, signal.SIG_IGN)
    say('Installing')
    options = [part for option in KEEP_SETTINGS for part in ('-o', f'Dpkg::Options::={option}')]
    try:
        works = run('apt-get', '-q', '-o', 'Dpkg::Use-Pty=0', 'install', '-y', '--no-install-recommends', '--no-remove', *options, package)
        if works and was_running:
            say('Making sure it stays up')
            works = stays_up()
    except OSError as e:
        say(str(e))
        works = False
    if works:
        return True
    say()
    say("The new version isn't working here, so the old one is being put back.")
    done = back()
    if done and (not was_running or stays_up()):
        say('The old version is back. Your settings are as they were.')
    else:
        say(f"That didn't go well either. Look at: journalctl -u softkey\nWhat you had is in {KEPT}.")
    return False


def main(source=None, ask=input):
    if len(sys.argv) > 1:
        sys.exit(__doc__.strip())
    if os.geteuid():
        sys.exit('Please run this with sudo: sudo softkey-update')
    kind = updates.how_installed()
    if not kind:
        sys.exit("This copy isn't installed. If you downloaded it with git, use: git pull")
    source = source or updates.Updates()
    try:
        os.umask(0o022)
        KEPT.mkdir(mode=0o755, exist_ok=True)
        with open(KEPT / 'lock', 'w') as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise updates.Problem('Another update is already running.') from None

            update = source.look()
            if not update:
                return say(f'You have the latest version, {source.installed}.')
            say(f'Softkey {update.version} is ready. You have {source.installed}.')
            if update.notes:
                say(f'\n    {update.notes}\n')
            say(f'This will download {update.size / 1000:,.0f} KB from GitHub, check it, install it with apt and restart Softkey.')
            say('Your settings and plugins are kept.')
            if kind == 'script':
                say('You used install.sh. From now on it will be a package instead, in the same places.')
            try:
                answer = ask('Install it? [y/N] ')
            except EOFError:
                answer = ''
            if answer.strip().lower() not in ('y', 'yes'):
                return say('Nothing was changed.')

            package = KEPT / 'new.deb'
            say('Downloading')
            package.write_bytes(source.download(update))
            if not is_the_one(package, update):
                raise updates.Problem(updates.CHANGED)
            back = keep_present(kind)
            if not back:
                raise updates.Problem("Couldn't keep a copy of the version you have, so nothing was changed. Is the disk full?")
            was_running, _ = service()
            works = install(package, back, was_running)
            if not was_running:
                run('systemctl', 'stop', 'softkey', stderr=subprocess.DEVNULL)      # as you had it
            package.unlink(missing_ok=True)
            if not works:
                sys.exit(1)
            say(f'Softkey {update.version} is installed.' + ('' if was_running else " It wasn't running before, so that wasn't checked."))
    except updates.NothingYet as e:
        say(str(e))
    except updates.Problem as e:
        sys.exit(str(e))
    except OSError as e:
        sys.exit(f'Nothing was changed: {e}')
    except KeyboardInterrupt:
        sys.exit('\nNothing was changed.')


if __name__ == '__main__':
    main()
