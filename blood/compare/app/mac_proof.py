#!/usr/bin/env python3
"""Runs the Mac app for a writer proof, or refuses to.

    mac_proof.py APP    checks APP and the environment, then becomes the app

Nothing is launched unless APP was built only for proofs and the environment keeps it away from
anyone's library, preferences and screen. writer-exits.py checks each of its launches here too.
"""
import os
import pathlib
import plistlib
import re
import sys

PROOF_ID = re.compile(r'com\.tobygodat\.inkling\.[a-z0-9]*proof')
NEEDED = {'INKLING_FAKE_AI': '1', 'INKLING_SNAPSHOTS': 'YES', 'INKLING_WRITER_PROOF': '1'}


def refuse(why):
    raise SystemExit(f'Refusing to launch: {why}')


def checked(app, env):
    """The path of APP's binary, once it is safe to launch with ENV."""
    for key, value in NEEDED.items():
        if env.get(key) != value:
            refuse(f'{key} must be {value}, and is {env.get(key)!r}')
    data = env.get('INKLING_DATA_DIR', '')
    if not os.path.isabs(data) or not os.path.isdir(data):
        refuse(f'INKLING_DATA_DIR must be a folder made for this run, and is {data!r}')
    if pathlib.Path(data).resolve().is_relative_to(pathlib.Path.home().resolve() / 'Library'):
        refuse(f'INKLING_DATA_DIR is in the real Library: {data}')
    contents = pathlib.Path(app).absolute() / 'Contents'
    plist, binary = contents / 'Info.plist', contents / 'MacOS/Inkling'
    try:
        info = plistlib.loads(plist.read_bytes())
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        refuse(f'{plist} cannot be read: {error}')
    name = info.get('CFBundleIdentifier')
    if not isinstance(name, str) or not PROOF_ID.fullmatch(name):
        refuse(f'{app} is {name}, not a proof build')
    if info.get('InklingSnapshots') is not True:
        refuse(f'{app} was not built with INKLING_SNAPSHOTS=YES, so it could open a window')
    if not binary.is_file():
        refuse(f'{binary} is missing')
    # build.sh writes Info.plist first and the binary last.
    if binary.stat().st_mtime_ns < plist.stat().st_mtime_ns:
        refuse(f'{binary} is older than its Info.plist, so its last build failed')
    return str(binary)


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    path = checked(sys.argv[1], os.environ)
    os.execv(path, [path])
