# The icon and the wordmark

- `Inkling.icon` is the app icon, an Icon Composer document. `Assets/book.svg` is the drawing and `icon.json` holds the colors. `build.sh` compiles it with `actool` for every build, so there are no exported PNGs to keep in step. The one file gives the light, dark, tinted and clear icons on iOS 26 and 27, and the Mac's.
- `wordmark.svg` is the name, drawn by hand as outlines, with no font. No screen uses it yet.

The ground is Apple's `system-light` and `system-dark`, not flat colors: they shade a little towards the foot, which keeps the white icon's edge on a white screen.

To change the drawing, edit `book.svg` and keep it an exact mirror about x = 512. The space in the middle is 140 of 1024 wide so that it still reads at 29 px. To look at it without building the app:

```sh
"$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" Inkling.icon --export-image \
  --output-file /tmp/icon.png --platform iOS --rendition Default --width 512 --height 512 --scale 1 --design-generation 27
```

`--rendition` also takes `Dark`, `TintedLight`, `TintedDark`, `ClearLight` and `ClearDark`, `--platform` takes `macOS`, and `--design-generation 26` draws it as iOS 26 does.

The Swift app keeps its own icon in `/icon` and `/apple`.
