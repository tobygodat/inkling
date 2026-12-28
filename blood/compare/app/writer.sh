#!/bin/bash
# A Linux-capable model comparison. Extract the shipping Swift save and edit
# methods verbatim. Only the storage adapter and the input events are synthetic.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$HOME/.blood/bin:$PATH"
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$(mktemp -d)"
tmp=$INKLING_DATA_DIR
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/documents"
ext=so
if [[ $(uname) == Darwin ]]; then ext=dylib; fi
# The Mac app links these, and a fresh checkout doesn't have them.
if [[ $(uname) == Darwin ]]; then ./speech/ort.sh mac; bash app/resvg.sh mac; fi
blood build travelproof --emit cdylib -o "$tmp/libwriter.$ext"
model=../apple/Inkling/Writer/WritingModel.swift
{
cat <<'SWIFT'
import Foundation
struct DocInfo {}
struct TextEdit { var start: UInt64, end: UInt64, text: String }
let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["INKLING_DATA_DIR"]!)
let swift = dir.appendingPathComponent("reference.md")
let blood = dir.appendingPathComponent("documents/draft.md")
func documentTitle(text: String) -> String { String(text.prefix(40)) }
struct Shelf {
    static func words(_ error: Error) -> String { error.localizedDescription }
    func saveDocument(id: String, text: String, triggerSync: Bool, completion: (Result<DocInfo, Error>) -> Void) throws {
        try Data(text.utf8).write(to: swift, options: .atomic)
        completion(.success(DocInfo()))
    }
}
SWIFT
sed -n '/^final class WritingModel {/,/MARK: - Inline Review/p' "$model" |
  sed -e 's/@ObservationIgnored //g' -e '/private var session:/d' -e '/private(set) var snapshot:/d' \
      -e '/    var isAsking:/,/^    \/\/\/ O(1)/d' -e '/    func reloadFromSync/,/^    }/d' \
      -e '/scheduleAutosave()/d' -e '/scheduleWordCount()/d'
sed -n '/    private static func countWords/,/^}/p; /nonisolated enum TextOffsets/,$p' "$model" | sed 's/nonisolated enum/enum/'
sed -n '/    nonisolated private static func extractExcerpt/,/^    }/p' ../apple/Inkling/Model/Shelf.swift | sed 's/nonisolated private static func/func/'
cat compare/app/writer.swift
cat compare/app/writer-native.swift
} >"$tmp/main.swift"
swiftc "$tmp/main.swift" "$tmp/libwriter.$ext" -Xlinker -rpath -Xlinker "$tmp" -o "$tmp/check"
timeout 90 "$tmp/check"
