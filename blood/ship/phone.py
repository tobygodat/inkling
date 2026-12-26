import argparse
import datetime
import hashlib
import plistlib
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path


TEAM = "Q6NAWA42Y2"
APP = "com.tobygodat.inkling.blood"
GROUP = "group." + APP
GROUPS = "com.apple.security.application-groups"
EXTENSION = "PlugIns/InklingShare.appex"


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def embedded_plist(raw):
    start = raw.index(b"<?xml")
    return plistlib.loads(raw[start:raw.index(b"</plist>", start) + 8])


def now():
    return datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)


def grants(profiles, share):
    bundles = [APP, APP + ".share"] if share else [APP]
    require(len(profiles) == len(bundles), "Missing provisioning profile")
    result = []
    for profile, bundle in zip(profiles, bundles):
        allowed = profile["Entitlements"]
        grant = {"application-identifier": TEAM + "." + bundle,
                 "com.apple.developer.team-identifier": TEAM, "get-task-allow": True}
        require(profile["ExpirationDate"] > now(), f"Expired profile: {bundle}")
        require(profile.get("ProvisionedDevices"), f"No registered devices: {bundle}")
        for key, value in grant.items():
            if not share and key == "application-identifier" and allowed[key] == TEAM + ".*":
                continue
            require(allowed.get(key) == value, f"Wrong {key} for {bundle}")
        if share:
            require(GROUP in allowed.get(GROUPS, []), f"{bundle} needs {GROUP}")
            grant[GROUPS] = [GROUP]
        result.append(grant)
    if share:
        require(set(profiles[0]["ProvisionedDevices"]) <= set(profiles[1]["ProvisionedDevices"]),
                "Share must include the app's registered devices")
    require(certificates(profiles), "No common development certificate")
    return result


def certificates(profiles):
    return set.intersection(*(set(p["DeveloperCertificates"]) for p in profiles))


def wildcard():
    folder = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
    matches = []
    for path in folder.glob("*.mobileprovision"):
        raw = path.read_bytes()
        profile = embedded_plist(raw)
        if (profile.get("Name") == "iOS Team Provisioning Profile: *"
                and profile["Entitlements"].get("application-identifier") == TEAM + ".*"):
            matches.append((profile["ExpirationDate"], raw))
    require(matches, "No wildcard development profile on this Mac")
    return max(matches)[1]


def prepare(work, share, folder):
    app = work / "Payload/Inkling.app"
    require(folder or not share, "Share requires explicit profiles")
    bundles = [(app, APP), (app / EXTENSION, APP + ".share")] if share else [(app, APP)]
    raws = [(folder / (bundle + ".mobileprovision")).read_bytes() if folder else wildcard()
            for _, bundle in bundles]
    profiles = [embedded_plist(raw) for raw in raws]
    for (path, bundle), raw, grant in zip(bundles, raws, grants(profiles, share)):
        (path / "embedded.mobileprovision").write_bytes(raw)
        (work / (bundle + ".plist")).write_bytes(plistlib.dumps(grant))
    common = certificates(profiles)
    if sys.platform == "darwin":
        identities = subprocess.check_output(["security", "find-identity", "-v", "-p", "codesigning"], text=True)
        for cert in common:
            fingerprint = hashlib.sha1(cert).hexdigest().upper()
            if fingerprint in identities:
                print(fingerprint)
                return
        raise ValueError("No local signing identity matches the development profiles")
    require((folder / "cert.der").read_bytes() in common, "cert.der does not match the development profiles")


def signed_grant(archive, executable):
    with tempfile.TemporaryDirectory() as temp:
        binary = archive.extract(executable, temp)
        if sys.platform == "darwin":
            return plistlib.loads(subprocess.check_output(["codesign", "-d", "--entitlements", ":-", binary]))
        return embedded_plist(subprocess.check_output(["rcodesign", "extract", "signature-raw", binary]))


def check(path, share, signed=False):
    root = ("Payload/" if signed else "") + "Inkling.app/"
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        require(len(names) == len(set(names)), "Duplicate archive entries")
        plugins = {n.partition(".appex/")[0] + ".appex" for n in names if ".appex/" in n}
        require(plugins == ({root + EXTENSION} if share else set()), "Unexpected or missing Share extension")
        app = plistlib.loads(archive.read(root + "Info.plist"))
        require(app["InklingDataFolder"] == "Inkling Blood", "Wrong data folder")
        require(app["BGTaskSchedulerPermittedIdentifiers"] == [APP + ".book-audio"], "Wrong background task")
        profiles, actual = [], []
        for prefix, bundle, exe in [(root, APP, "Inkling"), (root + EXTENSION + "/", APP + ".share", "InklingShare")]:
            if prefix != root and not share:
                break
            info = plistlib.loads(archive.read(prefix + "Info.plist"))
            require(info["CFBundleIdentifier"] == bundle, f"Wrong identifier for {exe}")
            require(info["CFBundleDisplayName"] == "Inkling Blood", f"Wrong display name for {exe}")
            require(info["InklingAppGroup"] == GROUP, f"Wrong App Group for {exe}")
            require(info["CFBundleExecutable"] == exe and archive.getinfo(prefix + exe).file_size, f"Missing {exe}")
            if prefix != root:
                for key in ("CFBundleVersion", "CFBundleShortVersionString"):
                    require(info[key] == app[key], f"Share {key} does not match app")
                extension = info["NSExtension"]
                require(extension["NSExtensionPointIdentifier"] == "com.apple.share-services"
                        and extension["NSExtensionPrincipalClass"] == "InkShareController", "Wrong Share entry point")
            if signed:
                profiles.append(embedded_plist(archive.read(prefix + "embedded.mobileprovision")))
                actual.append(signed_grant(archive, prefix + exe))
        if signed:
            require(actual == grants(profiles, share), "Signed entitlements do not match provisioning")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["prepare", "zip", "ipa"])
    parser.add_argument("mode", choices=["plain", "share"])
    parser.add_argument("path", type=Path)
    parser.add_argument("--profiles", type=Path)
    args = parser.parse_args()
    if args.action == "prepare":
        prepare(args.path, args.mode == "share", args.profiles)
    else:
        check(args.path, args.mode == "share", args.action == "ipa")
        print(f"Checked {args.mode} archive: {args.path.name}")
