"""Terminate only the headless app we started. Verify bytes outside TextKit.

INKLING_MAC_APP is a proof build, by default the one mac-build.sh makes. mac_proof.py checks every launch.
"""
import os
import pathlib
import subprocess
import tempfile
import time

import mac_proof

app = os.environ.get('INKLING_MAC_APP') or pathlib.Path(__file__).resolve().parents[2] / 'out/mac-proof/Inkling.app'
output = pathlib.Path(os.environ['OUT'])


def launch(start, location, flag, value, **options):
    """Start the app with subprocess.run or Popen, once its build and environment are known to be safe."""
    env = dict(os.environ, INKLING_DATA_DIR=location)
    for other in ('INKLING_WRITER_BURST', 'INKLING_WRITER_EXITS', 'INKLING_WRITER_SYNC'):
        env.pop(other, None)
    env[flag] = value
    return start([mac_proof.checked(app, env)], env=env, **options)


def killed(burst):
    """Kill the app just after it types, and return whether the saved draft holds up."""
    with tempfile.TemporaryDirectory() as location:
        root = pathlib.Path(location)
        process = launch(subprocess.Popen, location, 'INKLING_WRITER_BURST', burst)
        return check_kill(root, process, burst)


def check_kill(root, process, burst):
    try:
        deadline = time.monotonic() + 50
        marker = root / 'burst'
        while not marker.exists() and process.poll() is None and time.monotonic() < deadline:
            time.sleep(0.005)
        if not marker.exists():
            print('Burst failed before marker', process.returncode)
            return False
        started = time.monotonic()
        time.sleep(0.08)
        process.kill()
        process.wait(5)
        elapsed = time.monotonic() - started
        body = (root / 'documents' / (marker.read_text() + '.md')).read_bytes().decode()
        if burst == 'steady':
            words = body.removeprefix('kept 🌊')
            kept = words.count(' on')
            intact = words == ' on' * kept and kept >= 16
            print('SIGKILL after 32 words typed without a pause, %d saved' % kept, intact)
        else:
            intact = body == 'kept 🌊'
            print('SIGKILL in %.3fs after burst, prior autosave intact' % elapsed, intact)
        return process.returncode == -9 and elapsed < .5 and intact
    finally:
        if process.poll() is None:
            process.kill()
            process.wait(5)


burst_ok = killed('1')
steady_ok = killed('steady')

with tempfile.TemporaryDirectory() as location:
    root = pathlib.Path(location)
    docs = root / 'documents'
    docs.mkdir()
    samples = {'bom': '\ufeffDesk\n\nRiver', 'nul': 'Desk\n\nRi\0ver', 'crlf': 'Desk\r\n\r\nRiver\r\n'}
    for key, text in samples.items():
        (docs / (key + '.md')).write_bytes(text.encode())
    result = launch(subprocess.run, location, 'INKLING_WRITER_EXITS', '1', timeout=60)
    if (root / 'exits.txt').exists():
        report = (root / 'exits.txt').read_text()
        print(report)
        (output / 'exits.txt').write_text(report)
    print('Mac exit harness', result.returncode)
    for key, text in samples.items():
        assert (docs / (key + '.md')).read_bytes() == (text + 'z').encode(), key
    assert result.returncode == 0 and burst_ok and steady_ok

with tempfile.TemporaryDirectory() as location:
    result = launch(subprocess.run, location, 'INKLING_WRITER_SYNC', '1', timeout=45)
    print('Sync inside autosave delay, followed by local and remote disk comparison', result.returncode)
    assert result.returncode == 0
