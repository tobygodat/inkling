# Audiobook narration in Blood

The source is `codex/tob-657-audiobook-narration`, merged here: `books/src/narration`, `ffi/src/{narration,kokoro}*`,
`apple/InklingCore/Sources/InklingCore/{NarrationEngine,BookRender*}.swift` and `apple/Inkling/Reader/{Narration,Voice,Book,Cast,Listening,Pronunciation}*`.
`apple/README.md` ("Listening on Mac and iPhone") says what the reader gets.

| Package | Ports | Interface others use |
| --- | --- | --- |
| `books` (`narration*.blood`) | `books/src/narration`, `ffi/src/narration.rs` | `books.narration_reading(text, before, after, cast, readings) -> Vec<NarrationPhrase>` with the same records as `ffi/src/narration.rs` |
| `speech` | `ffi/src/kokoro*`, `NarrationEngine.swift`, the parts of `loqui-g2p` it uses | types and `service Speaker` below |
| `rendering` | `BookRender.swift`, `BookRenderStore.swift`, `BookRenderCoordinator.swift` | the Swift coordinator's operations, on the threads described under "Threads" |
| `app` (`voice_*.blood`, `reader_voice.blood`) | everything under `apple/Inkling/Reader` above, power and background | |

```blood
// package speech
@derive(Copy, Eq, Show) pub enum Voice { System, Heart, Michael, Bella, Sarah, Fenrir, Inkling }
@derive(Copy, Eq, Show) pub struct Design { warmth: i32 = 0, brightness: i32 = 0, character: i32 = 0 }
@derive(Eq, Show) pub struct Take { text: str, voice: Voice, design: Design, pace: f32, gain_db: f32, pause_ms: u32 }
@derive(Eq, Show) pub enum SpeechError { Missing, Damaged, Offline, Failed { message: str } }
pub fn take_key(t: Take) -> str              // equal to NarrationTake.key
pub service Speaker {
    fn installed() -> bool;
    fn install() fails { SpeechError };      // the pinned pack, checked by SHA-256, staged then moved
    fn remove() fails { SpeechError };
    fn speak(t: Take) -> Vec<u8> fails { SpeechError };  // the same WAV as Swift
    fn rest();                               // frees the model and caches; the caller waits 90 idle seconds, as Swift does
}
```

`speech` provides the real layer and a fake one that returns a short silent WAV. One thread owns it, because `speak` takes seconds and `rest` waits for a take in progress.

## Threads

`app/voice_book.blood` runs one host per process. Main only puts requests in its inboxes and reads the last status it posted back, so it never waits for a file, the model or the coordinator.

| Thread | Does |
| --- | --- |
| commands | everything that reads or writes files, in order: `restore`, `start`, `pause`, `resume`, `cancel`, `remove`, `audio`, and the settings file |
| worker | `run_worker()`; asks the speech thread for each take |
| speech | `speak`, for playback, previews and the worker in turn; `rest` once 90 seconds pass without a take |
| background | `use_background_time`, which returns only when the work or the time runs out, so Pause can't wait behind it |
| install | downloads the voices |
| signals | the coordinator's in-memory calls: power, heat, `set_active`, `set_listening`, `end_background_time`, and the status main shows |

```blood
// main: shows Pause at once, and drops off the request
voice_book_cmd_pause(db, book_id)

// commands thread
c.pause(book_id)

// signals thread: once the command is done, the real status replaces what main showed
let status = c.status(book_id, .Some(fingerprint))
```

Playback asks the commands thread for a recorded take first, and only then has it made. Both cut the book with `VoicePlan` over the same typeset text and `voice_profile_for`, which is what makes their keys agree. `compare/narration/run.sh` proves it: it records a book, moves the voices away and plays the whole of it.

ONNX Runtime is the one library that stays: it is a binary, like Apple's frameworks, reached through its C API.
Everything Inkling or a crate does around it (pronunciation, tokens, style mixing, mastering, WAV) is Blood.
The app keeps working, with the system voice, when the pack isn't installed.

Files on disk match the Swift app's: same folders, names, manifest JSON and hashes, so either app reads the other's recordings.
