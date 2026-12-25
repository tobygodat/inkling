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
@derive(Eq, Show) pub enum SpeechError { Missing, Damaged, Offline, Full, Cancelled, Failed { message: str } }
pub fn take_key(t: Take) -> str              // equal to NarrationTake.key
pub service Speaker {
    fn installed() -> bool;
    fn install() fails { SpeechError };      // the pinned pack, checked by SHA-256, staged then moved; goes on from what a broken try left
    fn remove() fails { SpeechError };
    fn speak(t: Take) -> Vec<u8> fails { SpeechError };  // the same WAV as Swift
    fn stop(on: bool);                       // ends the take being made, from any thread; new ones fail until it's false
    fn rest();                               // frees the model and caches; the caller waits 90 idle seconds, as Swift does
}
```

`speech` provides the real layer and a fake one that returns a short silent WAV. One thread owns it, because `speak` takes seconds and `rest` waits for a take in progress.

A take nobody waits for any more is stopped, so a skip, a new sentence or another voice never queues behind it.
Main only marks it unwanted; the signals thread stops it, within about 20 ms.
Quitting stops it too, and waits for a model being loaded (a third of a second), because `exit` takes ONNX Runtime apart under any thread still in it.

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

A download that breaks keeps what came in `InklingVoices/.installing`, and the next try asks for the rest. Every file is checked whole before it's used.
One that was added to and turns out wrong is fetched once more from the start. Cancelling, or a full disk, clears the folder.
`compare/speech/install.py` proves it against a server on this Mac that drops the line, redirects, ignores ranges and lies.

Files on disk match the Swift app's: same folders, names, manifest JSON and hashes. The profile's hash starts with `performance-2`,
so a book recorded under the older rules, by either app, counts as out of date and is recorded again. Old and new sentences never mix.

## Where it is meant to differ from Swift

A listener found faults in the Rust and Swift rules, so Blood no longer follows them here. `apple/`, `core/` and the Rust crates are unchanged.
`compare/books/rust/src/bin/narration.rs` lists every difference that reaches `books.narration_reading`, and fails on any other.

### Casting

`books.narration.scene.casting` reads the whole book, and `app/voice_casting.blood` gives its people voices. This takes up to 0.35 seconds for a novel, off main, once per opened book.

- A conversation is solved as a whole: the turns that agree best with the tags, who is addressed, who was just named, and speakers taking turns.
- Names for one person are joined: "Mr. Bennet", "her father", "he".
- A turn that stays unclear is read in the narrator's voice. When more than a third of a conversation's turns are unclear, all of it is.
- A person's gender comes from titles, kin words, pronouns in tags and known first names. Without evidence they keep the narrator's voice.
- Men get Michael and Fenrir; women get Bella, Sarah and Heart. People heard within about six lines of each other get different voices where there are enough.
- A voice picked by hand always wins, under any spelling of the name.

Lines counted by hand in books it was not tuned on (*Our Mutual Friend*, *Little Women*, *The Hound of the Baskervilles*): 113 right, 0 wrong, 32 left to the narrator.
Over whole books, a quarter to a half of the lines are left to the narrator.

### Sentences

A take holds 300 (digits count 7 and capitals 3), where Swift's holds 210. That keeps 97.7% of sentences whole instead of 92.3%.
A longer one is split at its best clause, a semicolon, colon or dash first.
The model could take about 440, but the first sound would come half a second later and it would need about 200 MB more:

| Limit | A long take | First sound, model not loaded | Peak memory |
| --- | --- | --- | --- |
| 210 | 1.2 s | 1.5 s | 680 MB |
| **300** | 1.6 s | 2.2 s | 850 MB |
| 440 | 2.3 s | 2.7 s | 1,100 MB |

Of the first sound, loading takes about 0.35 s and the rest is the model reading the first take, which grows with its length.
The Mac uses four threads where Swift uses three. On a quiet Mac the longest take then comes from cold in 1.56 s instead of 1.72 s, and the samples are the same.
No setting of ONNX Runtime's memory arena, nor going without it, lowers the peak: it is what a take that long needs.

The reader prepares 8 seconds or four takes ahead, not 4 seconds or three, so a longer take never leaves a gap.

### Pauses

`books/narration_performance.blood` holds the lengths, in milliseconds. The voice adds a little silence of its own, so what is heard is longer.

| Between | Pause |
| --- | --- |
| parts of a split sentence | 120 to 260 |
| a quote and its tag | 180 |
| sentences | 410; 330 if both are very short |
| quote and telling, in one paragraph | 560 |
| replies | 500, 600 or 660, by how much is said |
| paragraphs | 940; 760 if urgent, 1040 if solemn |
| a heading and its text | 1650 |
| scenes | 1500 |

### Sound

- "Ay" is read "Aye". The model said the letter A.
- Voices are matched to the narrator by loudness (`trim` in `speech/speech.blood`): Fenrir −1.2 dB, Sarah −0.6 dB, Michael +0.5 dB.

## Listening to it

```sh
compare/narration/run.sh <public-domain.txt> <little-women.txt> <kokoro-v1 folder>   # three recordings, silently, in out/narration
python3 compare/narration/pauses.py out/narration <public-domain.txt> <little-women.txt>   # the silences in them, by kind
```

## What needs a real phone

The simulator and the headless runs can't show these. Listen with the English voices, in a book of a few chapters.

- **Lock screen:** lock while it plays. The title, play, pause, next and previous sentence are right, there and in Control Center.
- **Calls and alarms:** take a call mid-sentence, then hang up: it goes on. Pause first, take a call, hang up: it stays paused. Try Siri and an alarm too.
- **Bluetooth:** switch headphones off, or pull them out: it pauses and nothing comes from the speaker. Try their buttons and a car.
- **Background:** listen locked for ten minutes or more, over a chapter's end, with no gaps. Prepare a book on the charger, lock the phone overnight and see how far it got.
- **Download:** start the voices, go into a lift or turn on Airplane Mode, then press Download again. It goes on from where it was.
- **Heat and battery:** an hour at 2×. The first sound after a pause of a few minutes comes in about two seconds.
