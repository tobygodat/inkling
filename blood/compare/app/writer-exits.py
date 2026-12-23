"""Terminate only the headless app we started. Verify bytes outside TextKit."""
import os
import pathlib
import subprocess
import tempfile
import time

binary = 'blood/out/mac/Inkling.app/Contents/MacOS/Inkling'
output = pathlib.Path(os.environ['OUT'])
assert os.environ['INKLING_FAKE_AI'] == '1' and os.environ['INKLING_SNAPSHOTS'] == 'YES'
with tempfile.TemporaryDirectory() as location:
    root = pathlib.Path(location)
    process = subprocess.Popen([binary], env=dict(os.environ, INKLING_DATA_DIR=location, INKLING_WRITER_BURST='1'))
    try:
        deadline = time.monotonic() + 50
        marker = root / 'burst'
        while not marker.exists() and process.poll() is None and time.monotonic() < deadline:
            time.sleep(0.005)
        if marker.exists():
            started = time.monotonic()
            time.sleep(0.08)
            process.kill()
            process.wait(5)
            elapsed = time.monotonic() - started
            body = (root / 'documents' / (marker.read_text() + '.md')).read_bytes()
            burst_ok = process.returncode == -9 and elapsed < .5 and body == "kept 🌊".encode()
            print('SIGKILL in %.3fs after burst, prior autosave intact' % elapsed, burst_ok)
        else:
            print('Burst failed before marker', process.returncode)
            burst_ok = False
    finally:
        if process.poll() is None:
            process.kill()
            process.wait(5)

with tempfile.TemporaryDirectory() as location:
    root = pathlib.Path(location)
    docs = root / 'documents'
    docs.mkdir()
    samples = {'bom': '\ufeffDesk\n\nRiver', 'nul': 'Desk\n\nRi\0ver', 'crlf': 'Desk\r\n\r\nRiver\r\n'}
    for key, text in samples.items():
        (docs / (key + '.md')).write_bytes(text.encode())
    result = subprocess.run([binary], env=dict(os.environ, INKLING_DATA_DIR=location, INKLING_WRITER_EXITS='1'), timeout=60)
    if (root / 'exits.txt').exists():
        report = (root / 'exits.txt').read_text()
        print(report)
        (output / 'exits.txt').write_text(report)
    print('Mac exit harness', result.returncode)
    for key, text in samples.items():
        assert (docs / (key + '.md')).read_bytes() == (text + 'z').encode(), key
    assert result.returncode == 0 and burst_ok

with tempfile.TemporaryDirectory() as location:
    result = subprocess.run([binary], env=dict(os.environ, INKLING_DATA_DIR=location, INKLING_WRITER_SYNC='1'), timeout=45)
    print('Sync inside autosave delay, followed by local and remote disk comparison', result.returncode)
    assert result.returncode == 0
