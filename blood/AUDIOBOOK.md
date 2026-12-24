# Audiobook narration in Blood

The source is `codex/tob-657-audiobook-narration`, merged here: `books/src/narration`, `ffi/src/{narration,kokoro}*`,
`apple/InklingCore/Sources/InklingCore/{NarrationEngine,BookRender*}.swift` and `apple/Inkling/Reader/{Narration,Voice,Book,Cast,Listening,Pronunciation}*`.
`apple/README.md` ("Listening on Mac and iPhone") says what the reader gets.

| Package | Ports | Interface others use |
| --- | --- | --- |
| `books` (`narration*.blood`) | `books/src/narration`, `ffi/src/narration.rs` | `books.narration_reading(text, before, after, cast, readings) -> Vec<NarrationPhrase>` with the same records as `ffi/src/narration.rs` |
| `speech` | `ffi/src/kokoro*`, `NarrationEngine.swift`, the parts of `loqui-g2p` it uses | types and `service Speaker` below |
| `rendering` | `BookRender.swift`, `BookRenderStore.swift`, `BookRenderCoordinator.swift` | same operations as the Swift coordinator: in-memory reads/flags (`status`, `state_version`, `conditions`, `set_*`, `total_bytes`, `book_ids`, `has_pending_work`) on the main thread; file-touching commands (`restore`, `start`, `pause`, `resume`, `cancel`, `remove`, `use_background_time`, `audio`) in order on one serial background queue with its own `coord.share()`, separate from the worker running `run_worker()` |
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

`speech` provides the real layer and a fake one that returns a short silent WAV. Never call `speak` or `rest` on the main thread: `rest` waits for a take in progress.

ONNX Runtime is the one library that stays: it is a binary, like Apple's frameworks, reached through its C API.
Everything Inkling or a crate does around it (pronunciation, tokens, style mixing, mastering, WAV) is Blood.
The app keeps working, with the system voice, when the pack isn't installed.

Files on disk match the Swift app's: same folders, names, manifest JSON and hashes, so either app reads the other's recordings.
