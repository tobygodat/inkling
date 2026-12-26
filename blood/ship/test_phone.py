import datetime
import plistlib
import tempfile
import unittest
import zipfile
from pathlib import Path

import phone


class PhoneTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.app = self.root / "Inkling.app"
        self.extension = self.app / "PlugIns/InklingShare.appex"
        self.extension.mkdir(parents=True)
        self.profiles = []
        for path, suffix, exe in [(self.app, "", "Inkling"), (self.extension, ".share", "InklingShare")]:
            bundle = phone.APP + suffix
            info = dict(CFBundleIdentifier=bundle, CFBundleExecutable=exe, CFBundleVersion="7",
                        CFBundleShortVersionString="0.1", CFBundleDisplayName="Inkling Blood",
                        InklingAppGroup=phone.GROUP)
            if suffix:
                info.update(NSExtension=dict(NSExtensionPointIdentifier="com.apple.share-services",
                                             NSExtensionPrincipalClass="InkShareController"))
            else:
                info.update(InklingDataFolder="Inkling Blood",
                            BGTaskSchedulerPermittedIdentifiers=[phone.APP + ".book-audio"])
            (path / "Info.plist").write_bytes(plistlib.dumps(info))
            (path / exe).write_bytes(b"fixture")
            self.profiles.append(dict(
                ExpirationDate=phone.now() + datetime.timedelta(days=1),
                DeveloperCertificates=[b"fixture"], ProvisionedDevices=["fake"],
                Entitlements={"application-identifier": phone.TEAM + "." + bundle,
                              "com.apple.developer.team-identifier": phone.TEAM,
                              "get-task-allow": True, phone.GROUPS: [phone.GROUP],
                              "keychain-access-groups": [phone.TEAM + ".*"]}))

    def archive(self):
        path = self.root / "phone.zip"
        with zipfile.ZipFile(path, "w") as archive:
            for entry in self.app.rglob("*"):
                archive.write(entry, entry.relative_to(self.root))
        return path

    def test_finished_archive(self):
        phone.check(self.archive(), True)
        for target, key in [(self.app, "InklingDataFolder"), (self.app, "BGTaskSchedulerPermittedIdentifiers"),
                            (self.extension, "InklingAppGroup"), (self.extension, "CFBundleIdentifier"),
                            (self.extension, "CFBundleVersion")]:
            with self.subTest(key=key):
                plist = target / "Info.plist"
                original = plist.read_bytes()
                plist.write_bytes(plistlib.dumps({**plistlib.loads(original), key: "wrong"}))
                with self.assertRaises(ValueError):
                    phone.check(self.archive(), True)
                plist.write_bytes(original)
        self.extension.rename(self.root / "removed")
        phone.check(self.archive(), False)
        with self.assertRaises(ValueError):
            phone.check(self.archive(), True)

    def test_share_requires_two_matching_explicit_profiles(self):
        host, extension = self.profiles
        grants = phone.grants(self.profiles, True)
        for grant in grants:
            self.assertEqual(grant[phone.GROUPS], [phone.GROUP])
            self.assertNotIn("keychain-access-groups", grant)
        for invalid in [dict(ProvisionedDevices=["other"]), dict(DeveloperCertificates=[b"other"]),
                        dict(ExpirationDate=datetime.datetime(2001, 1, 1)), dict(Entitlements=host["Entitlements"]),
                        dict(Entitlements={**extension["Entitlements"], phone.GROUPS: ["group.other"]})]:
            with self.assertRaises(ValueError):
                phone.grants([host, {**extension, **invalid}], True)
        host["Entitlements"]["application-identifier"] = phone.TEAM + ".*"
        with self.assertRaises(ValueError):
            phone.grants(self.profiles, True)
        plain, = phone.grants([host], False)
        self.assertEqual(plain["application-identifier"], phone.TEAM + "." + phone.APP)
        self.assertNotIn(phone.GROUPS, plain)
        self.assertNotIn("keychain-access-groups", plain)
