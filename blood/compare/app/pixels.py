"""Count changed RGB pixels at native resolution. No resizing or alignment."""
import argparse
import json
from pathlib import Path
from io import BytesIO
from PIL import Image, ImageChops, ImageCms

def srgb(path):
    image = Image.open(path)
    profile = image.info.get("icc_profile")
    if profile:
        return ImageCms.profileToProfile(image, ImageCms.ImageCmsProfile(BytesIO(profile)), ImageCms.createProfile("sRGB"), outputMode="RGB")
    return image.convert("RGB")

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--pairs", type=Path, help="Also write side-by-side PNGs with Swift on the left")
parser.add_argument("--run", type=Path, help="Compare both Inbox tones in a paired runner output directory")
parser.add_argument("--mac-lists", type=Path, help="Compare list columns and full frames from INKLING_MAC_LISTS=1")
parser.add_argument("--phone-settings", type=Path, help="Compare ShellPictures and SettingsPictures from a paired phone run")
parser.add_argument("--xxxl", action="store_true", help="Select the XXXL pairs from a run using INKLING_LARGE_SETTINGS=both")
parser.add_argument("--extra-settings", action="store_true", help="Include routing and Readwise setup in a paired phone run")
parser.add_argument("files", nargs="*", type=Path, help="Alternating reference and Blood screenshots")
args = parser.parse_args()
def phone(folder, name):
    manifest = json.loads((folder / "manifest.json").read_text())
    for test in manifest:
        for item in test["attachments"]:
            if item["suggestedHumanReadableName"].startswith(name + "_"):
                return folder / item["exportedFileName"]
    raise ValueError(f"Missing {name} capture in {folder}")

if args.run:
    for tone in ("light", "dark"):
        args.files.extend(args.run / side / f"{tone}-inbox.png" for side in ("swift", "mac"))
        args.files.extend(phone(args.run / "iphone" / side, tone + "-shell") for side in ("reference", "shots"))
names = {}
list_frames = set()
if args.mac_lists:
    for tone in ("light", "dark"):
        views = ["inbox", "inbox-feeds", "library", "save-link", "settings", "settings-profile",
                 "settings-account", "settings-archive", "settings-feeds", "settings-highlights", "sign-in"]
        if tone == "light":
            views.append("inbox-comfortable")
        for screen in views:
            pair = screen
            if screen == "sign-in":
                pair = "settings-account"
            elif screen in ("settings-account", "settings-archive", "settings-feeds", "settings-highlights"):
                pair = screen.replace("settings-", "signed-")
            name = f"{tone}-{screen}"
            ref = args.mac_lists / "swift" / f"{name}.png"
            args.files.extend((ref, args.mac_lists / "mac" / f"{tone}-{pair}.png"))
            names[ref] = name
            if screen.startswith("inbox") or screen == "library":
                list_frames.add(ref)
if args.phone_settings:
    for tone in ("light", "dark"):
        screens = ("shell", "library", "profile", "customize-tab-bar", "sources", "provider",
                       "archive", "highlights", "reading-settings", "inbox-comfortable")
        if args.extra_settings:
            screens += ("routing", "readwise-setup")
        for screen in screens:
            name = f"{tone}-{screen}"
            caption = "xxxl-" + name if args.xxxl else name
            args.files.extend(phone(args.phone_settings / "iphone" / side, caption) for side in ("reference", "shots"))
            names[args.files[-2]] = name
if not args.files or len(args.files) % 2:
    parser.error("expected a Blood screenshot after every Swift screenshot")

for left, right in zip(args.files[::2], args.files[1::2], strict=True):
    a, b = (srgb(path) for path in (left, right))
    if a.size != b.size:
        raise ValueError(f"{left} {a.size} != {right} {b.size}")
    delta = ImageChops.difference(a, b)
    if left in list_frames:
        # The Swift app's 218 pt sidebar and 360 pt list. Blood's are 276 together.
        columns = delta.crop((0, 0, 578, a.height))
        red, green, blue = columns.split()
        same = ImageChops.lighter(ImageChops.lighter(red, green), blue).histogram()[0]
        area = columns.width * columns.height
        print(f"{names[left]} columns {area-same}/{area} RGB pixels differ")
    r, g, blue = delta.split()
    unchanged = ImageChops.lighter(ImageChops.lighter(r, g), blue).histogram()[0]
    pixels = a.width * a.height
    label = names.get(left, left.stem)
    print(f"{names.get(left, left)} {a.width}x{a.height} {pixels-unchanged}/{pixels} RGB pixels differ")
    if args.pairs:
        args.pairs.mkdir(exist_ok=True, parents=True)
        pair = Image.new("RGB", (a.width * 2, a.height))
        pair.paste(a)
        pair.paste(b, (a.width, 0))
        pair.save(args.pairs / (label + ".png"))
