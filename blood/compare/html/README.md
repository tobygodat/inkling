# Blood HTML comparisons

The comparison tests serialized trees and article extraction. It stops
before image fetch, Markdown conversion and the final check for readable text.

## Running from blood/compare/html

```sh
git clone https://github.com/html5lib/html5lib-tests tests
git -C tests checkout 9329e64694e7835d0dcff9811e22856ef6ad16f9
sh build.sh
python3 compare.py suites >counts.txt
python3 compare.py rust ~/Projects/inkling/target/fixtures
python3 mozilla.py
python3 mozilla.py postlight
python3 stress.py
python3 differences.py >differences.tsv
```

Set SEED to run compare.py rust and stress.py on other random pages.

The last argument to the Rust comparison is the directory populated by
books/fetch-fixtures.sh. The reported run used the shared checkout's existing
Pride and Prejudice and Walden archives. The build copies the Blood package
and driver to a disposable workspace under target. Cargo compiles the Rust
article functions from the checkout via build.rs and dom_smoothie 0.20.0 with dom_query 0.30.0 and html5ever 0.40.1.
The oracle also compiles the checkout's epub::collapse. The test URL is https://shore.example/page.
The article comparison includes Inkling's stream moves and notes and compares
the Readability wrapper plus appended notes, with title compared separately.
Null on both sides counts as a match. The Rust oracle does not invoke the
Markdown walker. EPUB input here tests parsing HTML as a web page. The Rust
EPUB importer itself reads quick-xml events.

| Input | Total | Exact tree | Exact article including metadata and images | Exact five metadata fields | Exact body |
|---|---:|---:|---:|---:|---:|
| Tag soup, seed 12345 | 500 | 500 | 500 | 500 | 500 |
| Mozilla Readability | 130 | 130 | 130 | 130 | 130 |
| Postlight Parser | 170 | 170 | 170 | 170 | 170 |
| apple/Demo | 4 | 4 | 4 | 4 | 4 |
| books/src literals | 32 | 32 | 32 | 32 | 32 |
| Pride and Prejudice | 10 | 10 | 10 | 10 | 10 |
| Walden | 4 | 4 | 4 | 4 | 4 |

mozilla.py fetches Mozilla Readability commit
ab4027a8b37669745016869a37a504727992b2ba into target/mozilla and checks
the revision and tracked test pages before running. It expects 130 articles
and exits nonzero if any tree, title, byline, site, published date, excerpt,
body, lead list or icon list differs. All 130 had identical visible words.
See target/mozilla.json for the summary and target/results for paired outputs.
The Rust random and fixture comparison also fails on differences.

The postlight argument fetches postlight/parser at
e8ba7ece291efa4d915d50dd4deeec17d54359f2 and runs the same checks on all
170 fixtures/**/*.html files. All 170 articles and trees matched without
exceptions. See target/postlight.json and target/postlight-results.

### Postlight regressions

- Both Reddit image pages had the same top five scores as Rust. A common
  ancestor without a score needs its tag and class weight before walking up
  the parent scores. Starting at zero stopped the walk at a lower container.
- phpspot.org, www.nationalgeographic.com and www.washingtonpost.com lost a
  wrapper. Removing empty siblings during simplification turned parents into
  single-child containers too soon. Rust removes empty nodes in a second pass.
- www.youtube.com needs the template elements left in the cleaned markup.
- www.lifehacker.jp kept a duplicate heading. Counting Han and hiragana
  individually in the word overlap brings the heading above the 75% threshold.
  The word splitter covers these boundaries but lacks full Unicode segmentation.
- genius.com needs nonbreaking spaces normalized in the truncated title.
- sandiegouniontribune.com, www.slate.com and www.thepennyhoarder.com use
  the first h1 because their title elements are outside head. dom_smoothie
  selects head title, and their metadata uses value instead of content.
- scan.netsecurity.ne.jp, www.rbbtoday.com and www.rollingstone.com also have
  body titles. Their first h1 has at most four whitespace-separated words.
  Readability restores the original empty title for short headings, so Inkling
  uses the host name. Blood preserves this fallback.

The literal scanner selects raw strings with HTML tags and quoted html documents,
including snippets used to construct notes. It expands the repeated words,
body and comment strings in article tests. It does not execute all Rust tests.
The stress run separately processed 10,000 malformed inputs with seed 117
without a failed process. It does not check output correctness.

## Conformance and remaining differences

counts.txt gives file, passed, total and skipped. Skips are included in total.
The suite pin precedes the move of tree-construction into WPT. The tokenizer
score is 7,029/7,036 initial-state cases. The tree score is 1,780/1,796 cases.
Only output tokens and trees are compared. Parse-error codes and source
locations are not checked. The runner coalesces character runs, sorts tree
attributes and displays template children under content. It does not run JS.

differences.tsv indexes every nonmatch by comparison stage and first differing
character, with excerpts from both outputs. Suite numbers index lines of
target/suites.jsonl starting at one. Random numbers are zero-based seed case
numbers. Full local inputs and outputs are in target/{suites,rust}.jsonl.

- Cases 1–4 are unpaired surrogate inputs outside Blood's UTF-8 str domain.
  Cases 5–7 expect XML compatibility substitutions for U+FFFF, form feed
  or a double hyphen in a comment. The HTML reader retains these characters.
- Cases 8–11 require script execution to change the DOM or call document.write.
  Both parsers run without JavaScript. The comparison skips those four.
- Cases 12–19 expect scripting enabled for noscript. Inkling's dom_query
  parses with scripting disabled, so child tags and comments remain nodes.
- Cases 20–23 expect selectedcontent to clone the selected option's children.
  The Rust DOM leaves selectedcontent empty. Blood follows the Rust tree.
  The suite runner checks the 12 differing document serializations against
  the live Rust oracle. All 12 match. All fragment cases match html5lib.

These counts establish equality on the listed inputs. They do not establish
general HTML or URL conformance. Raw article markup is untrusted. Use it only
as input to the Markdown walker and validate destinations before fetching.

## Interface

Use html.parse(input) for a Dom. Node zero is the document and the sentinel
for missing links. Traverse first/next or html.descendants. html.select and
html.matches cover the tag, class, ID, attribute, token, descendant and comma
selectors used by the article and note code. They are not general CSS parsers.
Use html.article(input,url) with std.sys.Random available to seed SecureMap.
Emit Article.title as a heading followed by children of Article.root in
Article.dom. html.inner(dom,root) serializes those children. Article.images
holds candidate URLs, not fetched bytes. The port supplies no network client.

The parser caps input at 32 MiB and the arena at 2,000,000 nodes including the
document. Depth and attributes have no cap of their own: nothing recurses, and
the depths of all nodes may add up to 2,000,000,000. Formatting copies and
rewritten URLs have separate byte budgets. The stream pass limits
moves to 1,024. Limit also covers rejected URLs, empty extraction and cycles.
These bounds can reject documents accepted by Rust. No host API changed.
../importing/limits.py compares the two on pages and books near them.
