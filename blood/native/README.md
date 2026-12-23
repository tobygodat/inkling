# Apple platform layer

From `blood/`, set `export PATH="$HOME/.blood/bin:$PATH"`. Use Blood 0.0.19.
Add `Dep { name: "native", allow_ffi: true }` to the app package. A package
using `host` types also declares `Dep { name: "host" }`. In a package with
callbacks, list their exported names in its own `ffi.symbols`.

## Retained views

The examples below can live in the same file in the phone package. Call UI
functions only on the main thread. Create the pool in the outermost entry
point or callback, register the bundled fonts once and build the tree.

```blood
namespace phone

pub fn page(p: native.Palette) -> native.Obj needs { native.Apple } {
    let root = native.view(.Box, native.frame(0.0, 0.0, 390.0, 180.0))
    native.fill(root, p.ground, 0.0)
    let _ = native.label(root, native.frame(20.0, 60.0, 350.0, 44.0),
        "First light", "SourceSerif4-Semibold", 28.0, p.ink)
    let save = native.pill(root, native.frame(20.0, 116.0, 130.0, 48.0),
        p, "Save", .Primary, true)
    native.identify(save, "save", "Save")
    root
}
```

Frames are in points. UIKit starts at the top, ordinary AppKit views at the
bottom. Use `add` for an ordinary child, `arrange` for a stack and `scroll`
for document content. Parents retain children. `view` also creates editors,
text fields, images, lists and controllers. The caller supplies list delegates
and data sources. See `sample.blood` for target/action, menus, selectable
segments, steppers, accessibility and Light/Dark. Use `highlight` from native
highlight changes and pass Reduce Motion into `animate` or `soak`.

```blood
pub fn save_page(path: str) -> bool needs { native.Apple, native.Graphics } {
    let p = native.pool()
    defer native.Apple.pop(p)
    let owner = native.keep(page(native.DARK))
    defer native.drop_owned(move owner)
    native.render(native.borrow(owner), true, path)
}
```

* `Obj` is a nullable borrowed handle. Constructors, including `make`, `view`,
  `string` and `data`, return +0 objects. A copied handle does not extend
  lifetime. Keep an `Owned` across pool drains and release it exactly once.
  Raw alloc/new/copy/init and Core Foundation Create/Copy follow Apple rules.
* `subclass` reserves a 64-bit Blood state slot. Store a number or a key into
  app-owned state with `set_state`. Install methods with `method`, check every
  return, then register. Keep weak delegates and targets alive separately.
  Examples are in `phone/phone.blood` and `http.blood`.
* `get`, `send`, `set` and `msg_*` guard word-argument Objective-C sends and
  return nil on exception. `guarded` distinguishes an exception from a nil
  result. Typed floating-point, struct and buffer calls in `Apple` are raw
  ABI bindings. Only use their precise signatures. Never put a Blood helper
  frame between a throwing send and the guard callback. The unwind can abort.
* `post` retains an immutable payload before returning to a background task.
  Its main-queue callback consumes that retain. See `compare/native/driver.blood`
  for a tested round trip. `ui_action` copies a one-object block for UIKit.
* `convert_range` takes byte offsets by default. Pass true for UTF-16 input.
  It rejects overflow, partial scalars and split surrogate pairs. String
  conversion uses length-bearing data and preserves embedded NULs.
* Use `group()` for the app group URL. The bundle needs the corresponding
  entitlement on a signed device. No NSFileCoordinator call was found under
  `apple/`.

## Host services

Wire `provide { native.Apple, native.Session, host.Http = native.URLSession }`
at a root. Call it off the UI thread. A redirect is refused unless the request sets
`redirects`. `send` fails past `max_bytes` and the
streaming delegate caps unread bytes at 16 MiB. Close each opened stream
once. Closing cancels its data task and wakes blocked readers.

```blood
pub fn first_chunk(req: host.Request) -> Vec<u8> needs { host.Http } fails { host.HttpError } {
    let stream = host.Http.open(req)?
    defer host.Http.close(stream.id)
    host.Http.read(stream.id)?
}
```

For production credentials wire `native.Apple`, `native.Security`,
`native.Items = native.SystemItems` and `host.Secrets = native.Keychain`.
The account is the provider ID or `server-sign-in`. Use a fake for tests.
The generic password service is `com.tobygodat.inkling`. As in Rust, the OS
chooses default accessibility. `sha256` and `random_bytes` need `native.Security`.

## Build and proof

`./build.sh mac`, `./build.sh sim` and `./build.sh device` build into
`out/<target>/Inkling.app` with no signing credentials. The iPhone linker
needs `native/image_info.c` and `native/phone/main.c`. The manifest covers the
Mac. Override `INKLING_BUNDLE_ID` for isolated installs.

For headless checks use a temporary data directory, fake AI and a different
bundle ID. Snapshot builds never show a window. On a private simulator the
scene writes both PNGs to the app's temporary directory. The interactive
sample is in memory only.

```sh
export INKLING_DATA_DIR="$(mktemp -d)" INKLING_FAKE_AI=1
export INKLING_SNAPSHOTS=YES INKLING_BUNDLE_ID=com.tobygodat.inkling.bloodsample
./build.sh mac && out/mac/Inkling.app/Contents/MacOS/Inkling
./build.sh sim
blood check && blood test && blood lint
python3 compare/native/loopback.py
compare/native/compare.sh
compare/native/ownership.sh
```

The loopback driver sets the port for the network test. The Swift driver
compiles the original InkBlot source and checks masks, geometry, Foundation
ranges, URL lengths, hashes and a background result. The ownership driver
runs 10,000 nested-pool iterations separately with zombies and leaks.
