#!/usr/bin/env python3
"""The Mac proof scripts refuse what they should. Every app here is a dummy that only leaves a mark."""
import os
import pathlib
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
SCRIPTS = ['mac-build.sh', 'mac_proof.py', 'writer-exits.py', 'writer-run.sh']


def script(path, body):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text('#!/bin/bash\n' + body)
    path.chmod(0o755)


class Refusals(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = pathlib.Path(temp.name)
        self.mark, self.data, self.out = (self.root / name for name in ('launched', 'data', 'out'))
        self.data.mkdir()
        self.out.mkdir()
        self.scripts = self.root / 'blood/compare/app'
        self.scripts.mkdir(parents=True)
        for name in SCRIPTS:
            shutil.copy(HERE / name, self.scripts)
        # A PATH with nothing of his on it, and no compiler.
        self.tools = self.root / 'home/.blood/bin'
        script(self.tools / 'blood', 'exit 0\n')
        # GNU timeout isn't on every Mac.
        script(self.tools / 'timeout', 'shift; exec "$@"\n')
        self.env = {'PATH': f'{self.tools}:{pathlib.Path(sys.executable).parent}:/usr/bin:/bin', 'HOME': str(self.root / 'home'),
                    'TMPDIR': str(self.root), 'OUT': str(self.out), 'RUNNER_TEMP': str(self.root), 'INKLING_DATA_DIR': str(self.data),
                    'INKLING_FAKE_AI': '1', 'INKLING_SNAPSHOTS': 'YES', 'INKLING_WRITER_PROOF': '1'}

    def app(self, at='dummy/Inkling.app', name='com.tobygodat.inkling.dummyproof', **info):
        app = self.root / at
        contents = app / 'Contents'
        contents.mkdir(parents=True)
        (contents / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': name, 'InklingSnapshots': True} | info))
        script(contents / 'MacOS/Inkling', f'echo "$INKLING_DATA_DIR" >> "{self.mark}"\nexit 7\n')
        return app

    def run_script(self, *command, **env):
        merged = {k: v for k, v in (self.env | env).items() if v is not None}
        return subprocess.run([str(c) for c in command], cwd=self.root, env=merged, capture_output=True, text=True, timeout=30)

    def direct(self, app, **env):
        """Both ways to launch an app directly."""
        yield self.run_script(sys.executable, '-B', self.scripts / 'mac_proof.py', app, **env)
        yield self.run_script(sys.executable, '-B', self.scripts / 'writer-exits.py', INKLING_MAC_APP=str(app), **env)

    def refused(self, app, why, **env):
        for result in self.direct(app, **env):
            self.assertEqual(result.returncode, 1, result)
            self.assertIn('Refusing to launch', result.stderr)
            self.assertIn(why, result.stderr)
        self.assertFalse(self.mark.exists())

    def test_a_proof_build_is_launched(self):
        app = self.app()
        launched, exits = self.direct(app)
        self.assertEqual(launched.returncode, 7)
        # The dummy exits before it types, so the exit tests fail, but in folders of their own.
        self.assertNotEqual(exits.returncode, 0)
        folders = self.mark.read_text().split()
        self.assertEqual((folders[0], folders.count(str(self.data)), len(set(folders))), (str(self.data), 1, 4))

    def test_the_wrong_environment(self):
        app = self.app()
        for key in ('INKLING_FAKE_AI', 'INKLING_SNAPSHOTS', 'INKLING_WRITER_PROOF'):
            for value in (None, 'no'):
                self.refused(app, key, **{key: value})

    def test_the_wrong_folder(self):
        library = self.root / 'home/Library/Application Support/Inkling'
        library.mkdir(parents=True)
        for folder in (None, '', 'data', str(self.root / 'missing'), str(library)):
            result = self.run_script(sys.executable, '-B', self.scripts / 'mac_proof.py', self.app(f'{folder is None}{len(folder or "")}.app'), INKLING_DATA_DIR=folder)
            self.assertIn('INKLING_DATA_DIR', result.stderr)
        self.assertFalse(self.mark.exists())

    def test_any_other_build(self):
        for i, name in enumerate(['com.tobygodat.inkling', 'com.tobygodat.inkling.native', 'com.tobygodat.inkling.dev', 'com.tobygodat.inkling.blood',
                                  'com.tobygodat.inkling.dummyproof.share', 'com.tobygodat.inkling.native\ncom.tobygodat.inkling.dummyproof']):
            self.refused(self.app(f'{i}.app', name), 'not a proof build')
        self.refused(self.app('window.app', InklingSnapshots=False), 'INKLING_SNAPSHOTS=YES')
        self.refused(self.root / 'none.app', 'cannot be read')

    def test_a_build_that_failed_part_way(self):
        app = self.app()
        os.utime(app / 'Contents/MacOS/Inkling', (1, 1))
        self.refused(app, 'its last build failed')
        (app / 'Contents/MacOS/Inkling').unlink()
        self.refused(app, 'is missing')

    def build(self, body):
        """A made-up checkout whose build.sh is BODY."""
        script(self.root / 'blood/build.sh', body)
        script(self.scripts / 'writer.sh', 'exit 0\n')
        return self.run_script('/bin/bash', self.scripts / 'writer-run.sh', 'quick', INKLING_BUNDLE_ID=None, INKLING_WRITER_PROOF=None)

    def test_a_failed_build_launches_nothing(self):
        for at in ('blood/out/mac/Inkling.app', 'blood/out/mac-proof/Inkling.app'):
            self.app(at)
        result = self.build('exit 3\n')
        self.assertEqual(result.returncode, 1, result)
        self.assertIn('The Mac proof build failed', result.stderr)
        self.assertFalse(self.mark.exists())
        self.assertFalse((self.root / 'blood/out/mac-proof/Inkling.app').exists())
        # The ordinary build is left alone.
        self.assertTrue((self.root / 'blood/out/mac/Inkling.app').exists())

    def test_one_proof_build_serves_every_launch(self):
        self.app('made/Inkling.app', 'com.tobygodat.inkling.writerproof')
        result = self.build(f'echo "$1 $INKLING_BUNDLE_ID $INKLING_SNAPSHOTS" >> "{self.root}/builds"\nmkdir -p "$INKLING_MAC_OUT"\ncp -R "{self.root}/made/Inkling.app" "$INKLING_MAC_OUT/"\n'
                            'touch "$INKLING_MAC_OUT/Inkling.app/Contents/MacOS/Inkling"\n')
        self.assertIn('Mac writer failed 7', result.stdout, result)
        self.assertEqual((self.root / 'builds').read_text(), 'mac com.tobygodat.inkling.writerproof YES\n')
        self.assertEqual(len(self.mark.read_text().split()), 4)

    def test_a_build_under_another_id_never_starts(self):
        script(self.root / 'blood/build.sh', f'touch "{self.mark}"\n')
        result = self.run_script('/bin/bash', self.scripts / 'mac-build.sh', INKLING_BUNDLE_ID='com.tobygodat.inkling.native')
        self.assertEqual(result.returncode, 2, result)
        self.assertFalse(self.mark.exists())


if __name__ == '__main__':
    unittest.main()
