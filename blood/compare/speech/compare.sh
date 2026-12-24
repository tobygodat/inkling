#!/bin/bash
# Prove blood/speech against loqui-g2p, ffi/src/kokoro*, and NarrationEngine.swift.
# Usage: compare.sh [all|phonemes|passage]
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.blood/bin:$PATH"

MODE="${1:-all}"
QA="${INKLING_QA_DIR:-/Users/tobygodat/.t3/worktrees/inkling/codex-tob-657-audiobook-0f7db723dcbe8fb1/target/qa-657}"
PACK="$QA/data/InklingVoices/kokoro-v1"
OUT="$PWD/out/speech-compare"
mkdir -p "$OUT"

./speech/ort.sh mac
if [[ "$MODE" != "passage" ]]; then
  CARGO_TARGET_DIR="$PWD/out/speech-ref-target" cargo build --manifest-path compare/speech/Cargo.toml --release --offline --quiet
fi
blood build compare/speech -o out/speechproof >/dev/null

REF="$PWD/out/speech-ref-target/release/reference"
BLOOD="$PWD/out/speechproof"

if [[ "$MODE" == "all" || "$MODE" == "phonemes" ]]; then
echo "=== 1. Phonemes (public-domain.txt + 31,620 words/edge cases, 4 workers) ==="
python3 - "$QA/public-domain.txt" "$REF" "$BLOOD" "$OUT" <<'PY'
import concurrent.futures, json, random, subprocess, sys

pd_path, ref_bin, blood_bin, out_dir = sys.argv[1:5]
pd_lines = open(pd_path).read().splitlines()

gold = json.load(open("speech/resources/misaki-us_gold.json"))
silver = json.load(open("speech/resources/misaki-us_silver.json"))
rng = random.Random(42)
gold_keys = sorted(gold.keys())
silver_keys = sorted(silver.keys())
words = []
words.extend(rng.sample(gold_keys, 10000))
words.extend(rng.sample(silver_keys, 10000))
tricky = [
    "zorbulate", "Caoimhe", "Zürich", "naïve", "café", "Straße", "日本", "hello日本world",
    "kg", "mph", "SQL", "sql", "Dr.", "Mr.", "Mrs.", "St.", "Ph.D.", "U.S.A.", "e.g.", "i.e.",
    "B22", "A1", "9:30", "3:00", "007", "0123", "config.toml", "https://example.com/a/b", "foo@bar.com",
    "a", "A", "am", "Am", "AM", "an", "An", "AN", "I", "by", "By", "BY", "to", "To", "TO",
    "in", "In", "IN", "the", "The", "THE", "vs", "vs.", "used", "Used", "USED",
    "I used to read.", "The used book.", "She used it.", "to eat", "to go", "the apple", "the book",
    "I am here.", "I am.", "in the house", "In!", "Go in.", "walk by", "by the door",
    "$0", "$1", "$2", "$1.00", "$1.01", "$1.5", "$1.50", "$0.01", "$0.50", "$1,234.56", "$12.345",
    "£1", "£2.01", "£0.50", "€1.05", "€2", "$5 million", "$100,000",
    "0", "1", "12", "100", "105", "1000", "1005", "1900", "1905", "1984", "1980s", "2000", "2001", "2024",
    "1st", "2nd", "3rd", "4th", "5th", "8th", "9th", "12th", "20th", "21st", "100th", "1,000th",
    "-5", "-12.34", "3.14159", ".5", "0.50", "12.340", "1.2.3", "101", "205", "300", "555-0199", "room 101",
    "50%", "A & B", "1 + 2", "x@y", "don't", "can't", "won't", "it's", "James's", "James'", "bosses'", "cats'",
    "walked", "walks", "walking", "bat", "batted", "batting", "run", "running", "panic", "panicking",
    "try", "tries", "fly", "flies", "box", "boxes", "kiss", "kisses", "judge", "judges", "buzz", "buzzes",
    "2fast", "peer2peer", "B2B", "word2vec", "camelCase", "HTTPServer", "XMLHttpRequest",
    "[Kokoro](/kˈOkəɹO/) speaks.", "[hello](+2) [world](-2)", "[five](+0.5) [six](-0.5)",
    "[105](#&#)", "[105](#n#)", "[100](#a#)", "[two words](/tˈu wˈɜɹdz/) here",
    "١٢٣", "①②③", "ﬁle", "“Hello,” she said—‘wait…’ (yes)!", "a - b", "a – b", "a -- b",
    "I read the book yesterday. I will read it tomorrow.",
    "The wind was strong. Wind the clock.",
    "He shed a tear. Do not tear the paper.",
    "Lead the way. Heavy as lead.",
    "A minute ago. Minute details.",
    "Live music. Where do you live?",
    "Close the door. Close to home.",
    "Present a gift. At the present time.",
    "Record a song. Break a record.",
    "Produce fruit. Produce a play.",
]
words.extend(tricky)
for w in rng.sample(gold_keys, 2000):
    if w.isalpha():
        for v in (w.upper(), w.capitalize(), w + "s", w + "ed", w + "ing", w + "'s"):
            words.append(v)

def run_compare(name, lines):
    n = len(lines)
    chunks = 4
    step = (n + chunks - 1) // chunks
    def run_chunk(ci):
        sub = lines[ci*step:(ci+1)*step]
        if not sub: return 0
        inp = f"{out_dir}/g2p_{name}_{ci}.txt"
        open(inp, "w").write("\n".join(sub) + "\n")
        r = subprocess.run([ref_bin], stdin=open(inp), stdout=subprocess.PIPE, check=True).stdout.decode().splitlines()
        b = subprocess.run([blood_bin, inp], stdout=subprocess.PIPE, check=True).stdout.decode().splitlines()
        assert len(r) == len(b) == len(sub), f"len mismatch {len(r)} {len(b)} {len(sub)}"
        return sum(1 for rv, bv in zip(r, b) if rv != bv)
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
        mm = sum(ex.map(run_chunk, range(chunks)))
    print(f"  {name}: tested={n}, mismatches={mm}")
    assert mm == 0

run_compare("public-domain.txt", pd_lines)
run_compare("wordlist+edge-cases", words)
PY
fi

if [[ "$MODE" == "phonemes" ]]; then exit 0; fi

python3 - "$QA/Single.json" "$OUT/takes.tsv" "$OUT/takes_with_tone.tsv" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
base = [seg["label"] for seg in s["segments"]]
open(sys.argv[2], "w").write("\n".join(base) + "\n")
extra = base + [
    "The iron latch lifted, just a little.\tInkling\t0.92\t-2.5\t400\t75\t-60\t0",
    "Something struck the door, hard enough to shake the glass.\tInkling\t1.08\t2.5\t250\t-75\t80\t0",
    "“Wait,” Keeva said, “I know that sound.”\tInkling\t1.0\t-1.5\t150\t40\t40\t0",
    "Finn let out a long breath.\tInkling\t0.95\t0.5\t90\t-30\t-30\t0",
]
open(sys.argv[3], "w").write("\n".join(extra) + "\n")
PY

if [[ "$MODE" == "passage" ]]; then
  "$BLOOD" speak "$PACK" "$OUT/takes.tsv" "$OUT/blood_passage"
  echo "WAV: $OUT/blood_passage/passage.wav"
  python3 - "$QA/Single.wav" "$OUT/blood_passage/passage.wav" <<'PY'
import struct, sys, wave
def read_pcm(path):
    with wave.open(path, "rb") as w:
        return struct.unpack(f"<{w.getnframes()}h", w.readframes(w.getnframes()))
a = read_pcm(sys.argv[1])
b = read_pcm(sys.argv[2])
assert len(a) == len(b), f"len {len(a)} != {len(b)}"
diffs = [abs(x - y) for x, y in zip(a, b)]
print(f"  Passage.txt vs Single.wav: samples={len(a)}, exact_equal={sum(d==0 for d in diffs)}/{len(a)}, max_sample_diff={max(diffs)}")
assert max(diffs) == 0
PY
  exit 0
fi

echo "=== 2. take_key, pack_id, and style bytes vs Swift NarrationEngine.swift ==="
cat > "$OUT/swift_ref.swift" <<'SWIFT'
import CryptoKit
import Foundation

// Exact types & functions from apple/InklingCore/Sources/InklingCore/NarrationEngine.swift
enum NarrationVoice: String, CaseIterable {
    case system, inkling, heart = "af_heart", michael = "am_michael", bella = "af_bella"
    case sarah = "af_sarah", fenrir = "am_fenrir"
    var companion: Self {
        switch self {
        case .system: .system
        case .inkling, .bella: .sarah
        case .heart: .bella
        case .sarah: .heart
        case .michael: .fenrir
        case .fenrir: .michael
        }
    }
}
struct VoiceDesign { var warmth = 0; var brightness = 0; var character = 0 }
struct NarrationTake {
    let text: String; let voice: NarrationVoice; let design: VoiceDesign
    let pace: Float; let gainDB: Float; let pauseMS: UInt32
    var key: String {
        "\(voice.rawValue)/\(design.warmth)/\(design.brightness)/\(design.character)/\(pace.bitPattern)/\(gainDB.bitPattern)/\(pauseMS)/\(text)"
    }
}

let args = CommandLine.arguments
let packDir = URL(filePath: args[1], directoryHint: .isDirectory)
let outDir = URL(filePath: args[2], directoryHint: .isDirectory)

let assets: [(String, String)] = [
    ("af_bella.bin", "f69d836209b78eb8c66e75e3cda491e26ea838a3674257e9d4e5703cbaf55c8b"),
    ("af_heart.bin", "d583ccff3cdca2f7fae535cb998ac07e9fcb90f09737b9a41fa2734ec44a8f0b"),
    ("af_sarah.bin", "4409fbc125afabacc615d94db5398d847006a737b0247d6892b7a9a0007a2f0a"),
    ("am_fenrir.bin", "c27989f741f7ee34d273a39d8a595cc0837d35f5ced9a29b7cc162614616df43"),
    ("am_michael.bin", "1d1f21dd8da39c30705cd4c75d039d265e9bc4a2a93ed09bc9e1b1225eb95ba1"),
    ("model_quantized.onnx", "fbae9257e1e05ffc727e951ef9b9c98418e6d79f1c9b6b13bd59f5c9028a1478"),
]
let version = assets.map { $0.0 + "/" + $0.1 }.joined(separator: "\n")
let packID = Data(SHA256.hash(data: Data(version.utf8))).base64EncodedString()
try packID.write(to: outDir.appending(path: "swift_packid.txt"), atomically: true, encoding: .utf8)

func baseStyle(_ v: NarrationVoice) throws -> Data {
    if v == .inkling { return try mix(.heart, .bella, amount: 0.35) }
    return try Data(contentsOf: packDir.appending(path: v.rawValue + ".bin"))
}
func mix(_ a: NarrationVoice, _ b: NarrationVoice, amount: Float) throws -> Data {
    let first = try baseStyle(a), second = try baseStyle(b)
    let values: [Float] = first.withUnsafeBytes { x in
        second.withUnsafeBytes { y in
            zip(x.bindMemory(to: Float.self), y.bindMemory(to: Float.self)).map { $0 * (1 - amount) + $1 * amount }
        }
    }
    return values.withUnsafeBytes { Data($0) }
}
func style(_ v: NarrationVoice, character: Int) throws -> Data {
    if character > 0 { return try mix(v, v.companion, amount: Float(min(character, 100)) * 0.0045) }
    return try baseStyle(v)
}

for v in [NarrationVoice.inkling, .heart, .michael, .bella, .sarah, .fenrir] {
    for ch in [0, 35, 100, 150] {
        let data = try style(v, character: ch)
        try data.write(to: outDir.appending(path: "swift_\(v.rawValue)_\(ch).style"))
    }
}

let takesTsv = try String(contentsOf: outDir.appending(path: "takes.tsv"), encoding: .utf8)
var keys: [String] = []
for line in takesTsv.split(separator: "\n") {
    let c = line.split(separator: "\t").map(String.init)
    let v: NarrationVoice = switch c[1] {
        case "System": .system
        case "Heart": .heart
        case "Michael": .michael
        case "Bella": .bella
        case "Sarah": .sarah
        case "Fenrir": .fenrir
        default: .inkling
    }
    let d = VoiceDesign(warmth: c.count > 5 ? Int(c[5])! : 0,
                        brightness: c.count > 6 ? Int(c[6])! : 0,
                        character: c.count > 7 ? Int(c[7])! : 0)
    let t = NarrationTake(text: c[0], voice: v, design: d, pace: Float(c[2])!, gainDB: Float(c[3])!, pauseMS: UInt32(c[4])!)
    keys.append(t.key)
}
try (keys.joined(separator: "\n") + "\n").write(to: outDir.appending(path: "swift_keys.txt"), atomically: true, encoding: .utf8)
SWIFT

swiftc -O "$OUT/swift_ref.swift" -o "$OUT/swift_ref"
"$OUT/swift_ref" "$PACK" "$OUT"

blood_packid=$("$BLOOD" packid)
swift_packid=$(cat "$OUT/swift_packid.txt")
if [[ "$blood_packid" == "$swift_packid" ]]; then
  echo "  pack_id: exact match ($blood_packid)"
else
  echo "  pack_id MISMATCH: swift=$swift_packid blood=$blood_packid" >&2
  exit 1
fi

style_mm=0
style_bytes=0
for v in inkling af_heart am_michael af_bella af_sarah am_fenrir; do
  for ch in 0 35 100 150; do
    "$BLOOD" style "$PACK" "$v" "$ch" "$OUT/blood_${v}_${ch}.style"
    if ! cmp -s "$OUT/swift_${v}_${ch}.style" "$OUT/blood_${v}_${ch}.style"; then
      style_mm=$((style_mm + 1))
    fi
    style_bytes=$((style_bytes + 522240))
  done
done
echo "  style bytes: checked=24 blends ($style_bytes bytes), mismatches=$style_mm"
[[ "$style_mm" == 0 ]]

echo "=== 3. WAV from exact same model output (11 Passage takes + 4 tone-design takes) ==="
"$REF" "$PACK/model_quantized.onnx" "$OUT/swift_inkling_0.style" "$OUT/rust_tone" --raw < "$OUT/takes_with_tone.tsv"
python3 - "$OUT/takes_with_tone.tsv" "$OUT/rust_tone" "$BLOOD" <<'PY'
import struct, subprocess, sys, wave

tsv_path, rust_dir, blood_bin = sys.argv[1:4]
lines = [l for l in open(tsv_path).read().splitlines() if l]
total_samples = 0
max_diff = 0
exact_wavs = 0
for i, line in enumerate(lines):
    c = line.split("\t")
    pace = c[2]
    gain_db = c[3]
    pause_ms = c[4]
    warmth = str((int(c[5]) if len(c) > 5 else 0) / 100.0)
    brightness = str((int(c[6]) if len(c) > 6 else 0) / 100.0)
    raw = f"{rust_dir}/{i}.raw"
    rwav = f"{rust_dir}/{i}.rust.wav"
    bwav = f"{rust_dir}/{i}.blood_from_raw.wav"
    subprocess.run([blood_bin, "wav", raw, pace, gain_db, warmth, brightness, pause_ms, bwav], check=True)
    rb = open(rwav, "rb").read()
    bb = open(bwav, "rb").read()
    if rb == bb:
        exact_wavs += 1
    with wave.open(rwav, "rb") as w1, wave.open(bwav, "rb") as w2:
        p1 = struct.unpack(f"<{w1.getnframes()}h", w1.readframes(w1.getnframes()))
        p2 = struct.unpack(f"<{w2.getnframes()}h", w2.readframes(w2.getnframes()))
        assert len(p1) == len(p2), f"take {i}: {len(p1)} != {len(p2)}"
        total_samples += len(p1)
        d = max(abs(a - b) for a, b in zip(p1, p2))
        if d > max_diff:
            max_diff = d
print(f"  wav from same model output: takes={len(lines)}, byte_identical={exact_wavs}/{len(lines)}, total_samples={total_samples}, max_sample_diff={max_diff}")
assert exact_wavs == len(lines)
PY

echo "=== 4. End-to-end Passage.txt vs Single.wav & take_key, plus speed & peak memory ==="
echo "--- Blood (11 takes of Passage.txt) ---"
/usr/bin/time -l "$BLOOD" speak "$PACK" "$OUT/takes.tsv" "$OUT/blood_passage" 2>&1 | grep -E "real|maximum resident|peak memory"
echo "--- Rust (11 takes of Passage.txt) ---"
/usr/bin/time -l "$REF" "$PACK/model_quantized.onnx" "$OUT/swift_inkling_0.style" "$OUT/rust_passage" < "$OUT/takes.tsv" 2>&1 | grep -E "real|maximum resident|peak memory"

key_mm=0
if ! cmp -s "$OUT/swift_keys.txt" "$OUT/blood_passage/keys.txt"; then
  key_mm=1
fi
echo "  take_key: checked=11, mismatches=$key_mm"
[[ "$key_mm" == 0 ]]

echo "  WAV: $OUT/blood_passage/passage.wav"
python3 - "$QA/Single.wav" "$OUT/blood_passage/passage.wav" <<'PY'
import struct, sys, wave
def read_pcm(path):
    with wave.open(path, "rb") as w:
        return struct.unpack(f"<{w.getnframes()}h", w.readframes(w.getnframes()))
a = read_pcm(sys.argv[1])
b = read_pcm(sys.argv[2])
assert len(a) == len(b), f"len {len(a)} != {len(b)}"
diffs = [abs(x - y) for x, y in zip(a, b)]
print(f"  Passage.txt vs Single.wav: samples={len(a)}, exact_equal={sum(d==0 for d in diffs)}/{len(a)}, max_sample_diff={max(diffs)}")
assert max(diffs) == 0
PY
