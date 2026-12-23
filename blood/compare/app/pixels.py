"""Count changed RGB pixels at native resolution. No resizing or alignment."""
import sys
from io import BytesIO
from PIL import Image, ImageChops, ImageCms

def srgb(path):
    image = Image.open(path)
    profile = image.info.get("icc_profile")
    if profile:
        return ImageCms.profileToProfile(image, ImageCms.ImageCmsProfile(BytesIO(profile)), ImageCms.createProfile("sRGB"), outputMode="RGB")
    return image.convert("RGB")

for left, right in zip(sys.argv[1::2], sys.argv[2::2], strict=True):
    a, b = (srgb(path) for path in (left, right))
    if a.size != b.size:
        raise ValueError(f"{left} {a.size} != {right} {b.size}")
    r, g, blue = ImageChops.difference(a, b).split()
    unchanged = ImageChops.lighter(ImageChops.lighter(r, g), blue).histogram()[0]
    pixels = a.width * a.height
    print(f"{left} {a.width}x{a.height} {pixels-unchanged}/{pixels} RGB pixels differ")
