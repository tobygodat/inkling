#!/bin/bash
# Run on the isolated hosted Mac. Compile ArticlePage.load straight from Swift.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$HOME/.blood/bin:$PATH"
export INKLING_FAKE_AI=1 INKLING_SNAPSHOTS=YES INKLING_COMPARE_PAGES=1
tmp=$(mktemp -d)
export INKLING_DATA_DIR="$tmp"
trap 'rm -rf "$tmp"' EXIT
core=../apple/InklingCore/Sources/InklingCore
{
  echo 'import Foundation'
  sed -n '/^public nonisolated struct SharedArticle:/,/^}/p' "$core/SharedArticle.swift"
  echo 'enum PictureFetcher {'
  grep 'public static let userAgent =' "$core/PictureFetcher.swift"
  echo '}'
  sed -n '/^struct SaveError:/,/^}/p' ../apple/Inkling/Model/Shelf.swift
  sed -n '/^nonisolated struct ArticlePage:/,/^}/p' ../apple/Inkling/Model/ArticlePage.swift
  cat <<'SWIFT'
@main struct ComparePages {
    static func main() async throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["INKLING_DATA_DIR"]!)
        let urls = try String(contentsOf: folder.appendingPathComponent("urls"), encoding: .utf8)
        let session = ArticlePage.ephemeralSession()
        defer { session.finishTasksAndInvalidate() }
        for (i, raw) in urls.split(separator: "\n").enumerated() {
            let output: String
            do {
                let page = try await ArticlePage.load(URL(string: String(raw))!, session: session, preview: raw.contains("/preview"))
                output = page.url.absoluteString + "\n" + page.html
            } catch let error as SaveError { output = error.message }
            try Data(output.utf8).write(to: folder.appendingPathComponent("swift-\(i)"))
        }
    }
}
SWIFT
} > "$tmp/Compare.swift"
timeout 100 swiftc -O -parse-as-library "$tmp/Compare.swift" -o "$tmp/reference"
blood pkg fetch
timeout 300 ./build.sh mac
timeout 320 python3 compare/app/pages.py
