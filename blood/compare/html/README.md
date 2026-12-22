# Blood HTML comparisons

The parser and extractor are a partial port. The executable comparison stops
before image fetch, Markdown conversion and the final check for readable text.

## Running from blood/compare/html

```sh
git clone https://github.com/html5lib/html5lib-tests tests
git -C tests checkout 9329e64694e7835d0dcff9811e22856ef6ad16f9
sh build.sh
python3 compare.py suites >counts.txt
python3 compare.py rust ~/Projects/inkling/target/fixtures
python3 stress.py
python3 differences.py >differences.tsv
```

The last argument to the Rust comparison is the directory populated by
books/fetch-fixtures.sh. The reported run used the shared checkout's existing
Pride and Prejudice and Walden archives. The build copies the Blood package
and driver to a disposable workspace under target. Cargo compiles the Rust
article functions from the checkout via build.rs and dom_smoothie 0.20.0.
The oracle substitutes split_whitespace for epub::collapse, which differs
around nonbreaking spaces. The test URL is https://shore.example/page.
The article comparison includes Inkling's stream moves and notes and compares
the Readability wrapper plus appended notes, with title compared separately.
Null on both sides counts as a match. The Rust oracle does not invoke the
Markdown walker. EPUB input here tests parsing HTML as a web page. The Rust
EPUB importer itself reads quick-xml events.

| Input | Total | Exact tree | Exact article including metadata and images | Exact five metadata fields | Exact body |
|---|---:|---:|---:|---:|---:|
| Tag soup, seed 12345 | 500 | 493 | 408 | 494 | 408 |
| apple/Demo | 4 | 4 | 4 | 4 | 4 |
| books/src literals | 21 | 21 | 21 | 21 | 21 |
| Pride and Prejudice | 10 | 10 | 10 | 10 | 10 |
| Walden | 4 | 4 | 4 | 4 | 4 |

The literal scanner selects raw strings with HTML tags and quoted html documents,
including snippets used to construct notes. It expands the repeated words,
body and comment strings in article tests. It does not execute all Rust tests.
The stress run separately processed 10,000 malformed inputs with seed 117
without a failed process. It does not check output correctness.

## Conformance and remaining differences

counts.txt gives file, passed, total and skipped. Skips are included in total.
The suite pin precedes the move of tree-construction into WPT. The tokenizer
score is 7,029/7,036 initial-state cases. The tree score is 1,549/1,796 cases.
Only output tokens and trees are compared. Parse-error codes and source
locations are not checked. The runner coalesces character runs, sorts tree
attributes and displays template children under content. It does not run JS.

differences.tsv indexes every nonmatch by comparison stage and first differing
character, with excerpts from both outputs. Suite numbers index lines of
target/suites.jsonl starting at one. Random numbers are zero-based seed case
numbers. Full local inputs and outputs are in target/{suites,rust}.jsonl.
Suite labels group input features heuristically. They are not individual
root-cause proofs.

- Four unpaired surrogate inputs are outside Blood's UTF-8 str domain. Three
  XML compatibility cases expect replacement of U+FFFF, form feed or a
  double hyphen in a comment. The HTML reader retains them.
- Four scripted tree cases are skipped. Scripting mode is fixed for noscript
  and the parser never performs document.write. The remaining tree gaps
  include foreign namespace transitions and adjusted names, synthetic fragment
  contexts, template insertion modes, framesets, form pointers, table scope
  and foster insertion, comments and whitespace around implied document tags.
  Quirks recognition uses the name and force-quirks flag without the legacy
  public-ID list. Formatting reconstruction uses pending elements and markers
  and omits parts of the active-formatting list and inner adoption loop.
- Random tree differences are cases 69, 219, 226, 257, 363, 467 and 483.
  They involve nested formatting spanning blocks, where a formatting element
  is reopened or moved under a different ancestor. Of 92 body differences,
  seven occur with a different input tree. Of the remaining 85, six have a
  different first paragraph and hence excerpt, 64 have a table in the input
  and 15 have other differences in wrapper selection or empty-node cleanup.
  The scorer uses a single pass. It lacks the full retries with disabled
  flags, common-ancestor and sibling selection, conditional cleaning and link
  density rules. Empty tables in particular can survive when Rust drops them.
  No title, byline, site, published, lead or icon mismatch was observed.
- Metadata supports meta tags and visible headings/bylines. JSON-LD, full title
  heuristics, lazy images, srcset, base tags and complete URL-standard parsing
  remain incomplete. The article output is untrusted and is for a Markdown
  walker only. Callers must validate destinations before fetching anything.

## Interface

Use html.parse(input) for a Dom. Node zero is the document and the sentinel
for missing links. Traverse first/next or html.descendants. html.select and
html.matches cover the tag, class, ID, attribute, token, descendant and comma
selectors used by the article and note code. They are not general CSS parsers.
Use html.article(input,url) with std.sys.Random available to seed SecureMap.
Emit Article.title as a heading followed by children of Article.root in
Article.dom. html.inner(dom,root) serializes those children. Article.images
holds candidate URLs, not fetched bytes. The port supplies no network client.

The parser caps input at 8 MiB, arena size at 100,000 nodes including the
document, depth at 256 and retained attributes at 128 per element. Formatting
copies and rewritten URLs have separate byte budgets. The stream pass limits
moves to 1,024. Limit also covers rejected URLs, empty extraction and cycles.
These bounds can reject documents accepted by Rust. No host API changed.
