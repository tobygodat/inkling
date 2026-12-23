# Inkling shell

Run commands from `blood/` with Blood 0.0.19 on PATH. `./build.sh mac` and
`./build.sh sim` build unsigned bundles. The app uses demo data. Set
`INKLING_DATA_DIR` to a **temporary** directory to exercise `settings.json`.
The app currently reads text size and light/dark paper from that file.
The app-wide appearance uses the Swift key `appearance`.

## Add a screen

Add an `app/*.blood` file and one call such as `example(root, mount, l, p)`
in `registry.blood` after the dock. Use a unique prefix for your view keys.
Mount once. On updates, change the retained views and hide inactive ones.

```blood
namespace app

pub fn example(root: native.Obj, mount: bool, l: Layout, p: native.Palette) needs { Library, native.Apple } {
    let db = store(root)
    if mount { let _ = label(db, root, "example.title", "") }
    let v = node(db, "example.title")
    text(v, native.string(Library.name(0, 0)))
    style(v, "SourceSerif4-Semibold", l.size, p.ink)
    place(v, 20.0, l.top, l.width - 40.0, l.size * 1.6)
}
```

`place` uses top-left points on both platforms. Use `baseline` with a shared
y for label/value pairs. Sizes in `Layout` already include Dynamic Type.
Use `l.foot` as the last usable y above the keyboard and dock.

`button` routes its tag through `dispatch` on the main thread. Tags 10–12
open rows and 20 goes back. For worker completion, create an immutable
NSArray of the root and an NSNumber tag and call `post`. Never inspect the
view or its store on a worker. Swap implementations in the `Services`
bundle in `services.blood`. The demo has three rows per section.

Use `go(root, 1.0)` to open and `go(root, 0.0)` to return. `travel` updates
only transition properties. Keep writing stationary and respect Reduce Motion.

## Proof

- `blood check && blood test && blood lint`
- `app/snap.sh mac stress` renders Inbox, Settings and a compact resize,
  then runs 1,000 cycles each with zombies and leaks.
- `app/snap.sh iphone` runs the foundation XCUITest on a disposable iPhone
  17 Pro. Override `INKLING_RUNTIME` for another installed iOS runtime.
- `app/snap.sh iphone PhoneSnapshots/testSwipeAPageBackAndTurnItRound`
  runs the unchanged branch journey. This requires generated InklingCore
  bindings and its XCFramework under `INKLING_CORE` (default
  `../apple/InklingCore`). Override `INKLING_REFERENCE` with an Apple source
  directory to use another journey suite. Full screen journeys need later lanes.
- `compare/app/compare.sh` compares drag and release against Swift.
  `python3 compare/app/pixels.py reference.png result.png` counts RGB differences
  with Pillow. Snapshot scripts print their temporary output folder first.
