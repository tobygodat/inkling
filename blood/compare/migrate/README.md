# Swapping the Swift app for the Blood one, and back

Three drivers, all on made-up data in temporary folders. None opens a real Inkling folder, Keychain
or account.

- `data/run.sh [SEEDS] [FIRST SEED]` builds a data folder with the original core and stores, opens
  and uses it with each app in turn, and compares every stored field both ways.
- `sync/build.sh`, then `node sync/run.mjs`, runs two devices against the Worker on localhost, in
  every pairing of the two apps: conflicts, deletions, offline edits, expired sign-ins, a cut at
  every request, one folder handed between the apps, and random use (`--only NAME`, `--seed N`,
  `--seeds N`). It copies the Blood sources when it builds, so build again after changing them.
- `names/run.sh` checks settings and shared links each app writes and the other reads. Its README
  lists the names read from the code.

Alike in both apps, so the drivers allow for it:

- Artwork whose upload was cut short reaches the other device a day later.
- Two devices that import the same waiting page keep their own `added` second.
- The same edit made on both devices leaves each file its own date.
