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
parser.add_argument("files", nargs="*", type=Path, help="Alternating reference and Blood screenshots")
args = parser.parse_args()
def phone(folder, tone):
    manifest = json.loads((folder / "manifest.json").read_text())
    for test in manifest:
        for item in test["attachments"]:
            if item["suggestedHumanReadableName"].startswith(tone + "-shell_"):
                return folder / item["exportedFileName"]
    raise ValueError(f"Missing {tone} shell capture in {folder}")

if args.run:
    for tone in ("light", "dark"):
        args.files.extend(args.run / side / f"{tone}-inbox.png" for side in ("swift", "mac"))
        args.files.extend(phone(args.run / "iphone" / side, tone) for side in ("reference", "shots"))
if not args.files or len(args.files) % 2:
    parser.error("expected a Blood screenshot after every Swift screenshot")

for left, right in zip(args.files[::2], args.files[1::2], strict=True):
    a, b = (srgb(path) for path in (left, right))
    if a.size != b.size:
        raise ValueError(f"{left} {a.size} != {right} {b.size}")
    r, g, blue = ImageChops.difference(a, b).split()
    unchanged = ImageChops.lighter(ImageChops.lighter(r, g), blue).histogram()[0]
    pixels = a.width * a.height
    print(f"{left} {a.width}x{a.height} {pixels-unchanged}/{pixels} RGB pixels differ")
    if args.pairs:
        args.pairs.mkdir(exist_ok=True, parents=True)
        pair = Image.new("RGB", (a.width * 2, a.height))
        pair.paste(a)
        pair.paste(b, (a.width, 0))
        pair.save(args.pairs / (left.stem + ".png"))
