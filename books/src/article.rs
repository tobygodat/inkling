//! A web page saved by its address. Readability (`dom_smoothie`) finds the article in the page
//! and what the page says about it, and the EPUB walker writes it as Markdown (ADR 0006), so an
//! article reads, highlights, syncs and answers agents the way a book does.

use dom_smoothie::dom_query::{Document, NodeData, NodeRef};
use dom_smoothie::{Config, Readability, ReadabilityError};

use crate::book::{Book, BookId, Format, PARSER, Source};
use crate::epub;
use crate::import::{ImportError, Parsed, book_id, image_dir};

mod notes;

/// An article's identity: the hash of its address without the fragment, so saving the same page
/// twice finds the article already there.
pub fn article_id(url: &str) -> BookId {
    book_id(canonical(url).as_bytes())
}

fn canonical(url: &str) -> &str {
    let url = url.trim();
    url.split_once('#').map_or(url, |(page, _)| page)
}

/// The article in `html`, the page saved from `url`. Each picture it shows is fetched once
/// through `fetch`, by its absolute address; one that can't be fetched, or isn't a JPEG, PNG,
/// GIF or WebP, is left out, so reading never sends a request.
pub fn parse(url: &str, html: &str, fetch: &mut dyn FnMut(&str) -> Option<Vec<u8>>) -> Result<Parsed, ImportError> {
    let url = canonical(url);
    // Readability drops every class but these, which mark footnotes and their markers.
    let classes = ["footnote", "footnotes", "endnote", "noteref", "fnanchor", "footnote-ref", "footnoteref", "footnote-link"];
    let config = Config { classes_to_preserve: classes.map(String::from).to_vec(), ..Config::default() };
    let doc = Document::from(html);
    let head = HeadImages::in_page(&doc, url);
    place_streamed_pieces(&doc);
    let term = doc.select("h1.LWTagPage-title").nodes().first().and_then(|heading| tidy(&heading.text()));
    // A marked article may link to notes in a separate list outside its body.
    let notes = notes::collect(&doc, url);
    keep_marked_body(&doc);
    let cited = |name: &str| {
        let tags = doc.select(&format!(r#"meta[name="citation_{name}"]"#));
        tags.iter().filter_map(|m| m.attr("content")).filter_map(|c| tidy(&c)).collect::<Vec<_>>()
    };
    let (cited_title, cited_authors) = (cited("title").into_iter().next(), cited("author"));
    let mut readability = Readability::with_document(doc, Some(url), Some(config)).map_err(|e| match e {
        ReadabilityError::BadDocumentURL => ImportError::BadArticle(format!("“{url}” isn’t a full web address")),
        _ => ImportError::BadArticle("Inkling found no article in it".into()),
    })?;
    let article = readability.parse().map_err(|_| ImportError::BadArticle("Inkling found no article in it".into()))?;
    let id = article_id(url);
    // Scholarly citation tags name the title and authors on their own, without the site or the date.
    let title = cited_title.or(term).or_else(|| tidy(&article.title)).unwrap_or_else(|| host(url).to_string());
    // The article's title opens its one chapter, as a book's chapter opens with its own.
    let mut src = format!("<h1>{}</h1>{}", html_escape::encode_text(&title), &*article.content);
    notes::append(&mut src, notes);
    let dir = image_dir(&id);
    let mut page = epub::page(&src, &format!("{dir}/"), fetch);
    if page.chapters.iter().all(|c| c.text.lines().filter(|l| !l.trim().is_empty()).count() < 2) {
        return Err(ImportError::BadArticle("it has no text to read".into()));
    }
    let mut lead = None;
    let mut icon = None;
    for kind in [Artwork::Lead, Artwork::Icon] {
        if kind == Artwork::Lead && !page.images.is_empty() {
            continue;
        }
        if let Some((name, bytes)) = head.fetch(kind, fetch) {
            let path = Some(format!("{dir}/{name}"));
            match kind {
                Artwork::Lead => lead = path,
                Artwork::Icon => icon = path,
            }
            page.images.push((name, bytes));
        }
    }
    let source = Source {
        url: url.to_string(),
        site: article.site_name.as_deref().and_then(tidy),
        published: article.published_time.as_deref().and_then(tidy),
        excerpt: article.excerpt.as_deref().and_then(tidy),
    };
    let author = if cited_authors.is_empty() { article.byline.as_deref().and_then(byline) } else { Some(cited_authors.join(", ")) };
    let book = Book { id, title, author, format: Format::Article, parser: PARSER, chapters: page.chapters, source: Some(Box::new(source)) };
    Ok(Parsed { book, images: page.images, lead, icon })
}

/// A page rendered by React's streaming server (LessWrong) arrives in pieces: each later piece is a hidden
/// `<div id="S:…">` near the end, and an inline script moves it into place once the page loads. Inkling
/// never runs a page's scripts, so it makes those moves itself, in the scripts' order; otherwise
/// Readability skips the hidden article and keeps the loading fallback.
fn place_streamed_pieces(doc: &Document) {
    let scripts: String = doc.select("script").iter().map(|s| s.text().to_string()).collect();
    for (call, first, second) in streamed_moves(&scripts) {
        match call {
            // `$RC(boundary, piece)`, or `$RR` when the piece brings stylesheets: the piece replaces the
            // boundary's fallback, which runs from its `<template>` to the matching `<!--/$-->`.
            "$RC" | "$RR" => {
                let Some(piece) = by_id(doc, second) else { continue };
                piece.remove_from_parent();
                let Some(template) = by_id(doc, first) else { continue };
                let Some(parent) = template.parent() else { continue };
                let (mut depth, mut next, mut end) = (0, Some(template), None);
                while let Some(node) = next {
                    match comment(&node).as_deref() {
                        Some("/$") if depth == 0 => {
                            end = Some(node);
                            break;
                        }
                        Some("/$") => depth -= 1,
                        Some("$" | "$?" | "$!") => depth += 1,
                        _ => {}
                    }
                    next = node.next_sibling();
                    node.remove_from_parent();
                }
                move_children(&piece, &parent, end.as_ref());
            }
            // `$RS(piece, placeholder)`: the piece takes its `<template>` placeholder's place.
            "$RS" => {
                let (Some(piece), Some(placeholder)) = (by_id(doc, first), by_id(doc, second)) else { continue };
                let Some(parent) = placeholder.parent() else { continue };
                move_children(&piece, &parent, Some(&placeholder));
                piece.remove_from_parent();
                placeholder.remove_from_parent();
            }
            _ => {}
        }
    }
}

/// Each `$RC("B:0","S:0")`-shaped call in `scripts`: its name and its first two arguments.
fn streamed_moves(scripts: &str) -> Vec<(&str, &str, &str)> {
    let mut moves = vec![];
    for (at, _) in scripts.match_indices("(\"") {
        let Some(call) = at.checked_sub(3).and_then(|from| scripts.get(from..at)) else { continue };
        if !["$RC", "$RR", "$RS"].contains(&call) {
            continue;
        }
        let mut args = scripts[at + 2..].splitn(3, '"');
        if let (Some(first), Some(","), Some(rest)) = (args.next(), args.next(), args.next())
            && let Some((second, _)) = rest.split_once('"')
        {
            moves.push((call, first, second));
        }
    }
    moves
}

fn by_id<'a>(doc: &'a Document, id: &str) -> Option<NodeRef<'a>> {
    if id.is_empty() || !id.chars().all(|c| c.is_ascii_alphanumeric() || c == ':') {
        return None;
    }
    doc.select_single(&format!(r#"[id="{id}"]"#)).nodes().first().cloned()
}

fn comment(node: &NodeRef) -> Option<String> {
    node.query(|n| match &n.data {
        NodeData::Comment { contents } => Some(contents.to_string()),
        _ => None,
    })
    .flatten()
}

/// Moves `from`'s children into `parent`, before `before` or at the end.
fn move_children(from: &NodeRef, parent: &NodeRef, before: Option<&NodeRef>) {
    for child in from.children() {
        match before {
            Some(before) => before.insert_before(&child),
            None => parent.append_child(&child),
        }
    }
}

/// A page that marks its article for read-later apps with `instapaper_body` (LessWrong) is read from that
/// alone, so Readability can't take the comments, votes and byline around it for the article.
fn keep_marked_body(doc: &Document) {
    let (body, marked) = (doc.select("body"), doc.select(".instapaper_body, .LWTagPage-wikiSection .ContentStyles-tagBody"));
    let ([body], [article]) = (body.nodes(), marked.nodes()) else { return };
    for child in body.children() {
        child.remove_from_parent();
    }
    body.append_child(article);
}

/// Separate from numbered, inline images. A site can supply both.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Artwork {
    Lead,
    Icon,
}

impl Artwork {
    pub fn stem(self) -> &'static str {
        match self {
            Self::Lead => "lead",
            Self::Icon => "icon",
        }
    }

    /// Derive a safe local path from the bytes, never from a URL or another device's path.
    pub fn filename(self, bytes: &[u8]) -> Option<String> {
        let ext = match self {
            Self::Lead if bytes.len() <= 8 * 1024 * 1024 => epub::image_extension(bytes)?,
            Self::Icon if bytes.len() <= 2 * 1024 * 1024 => icon_extension(bytes)?,
            _ => return None,
        };
        Some(format!("{}.{ext}", self.stem()))
    }
}

#[derive(Default)]
pub(crate) struct HeadImages {
    leads: Vec<String>,
    icons: Vec<String>,
}

impl HeadImages {
    pub(crate) fn fetch(&self, kind: Artwork, fetch: &mut dyn FnMut(&str) -> Option<Vec<u8>>) -> Option<(String, Vec<u8>)> {
        let candidates = match kind {
            Artwork::Lead => &self.leads,
            Artwork::Icon => &self.icons,
        };
        candidates.iter().take(5).find_map(|url| {
            let bytes = fetch(url)?;
            Some((kind.filename(&bytes)?, bytes))
        })
    }
}

fn icon_extension(bytes: &[u8]) -> Option<&'static str> {
    epub::image_extension(bytes).or_else(|| bytes.starts_with(&[0x00, 0x00, 0x01, 0x00]).then_some("ico"))
}

pub(crate) fn head_images(html: &str, base: &str) -> HeadImages {
    HeadImages::in_page(&Document::from(html), base)
}

impl HeadImages {
    fn in_page(doc: &Document, base: &str) -> Self {
        let Ok(base) = url::Url::parse(base) else { return Self::default() };
        let mut head = Self::default();
        let mut icons = vec![];
        let add = |list: &mut Vec<String>, value: &str| {
            if list.len() < 5
                && !value.trim().is_empty()
                && let Ok(url) = base.join(value.trim())
                && matches!(url.scheme(), "https" | "http")
                && url.username().is_empty()
                && url.password().is_none()
                && !list.iter().any(|other| other == url.as_str())
            {
                list.push(url.into());
            }
        };
        for tag in doc.select("head meta[content]").nodes() {
            let Some(key) = tag.attr("property").or_else(|| tag.attr("name")) else { continue };
            if matches!(key.to_ascii_lowercase().as_str(), "og:image" | "og:image:url" | "og:image:secure_url" | "twitter:image" | "twitter:image:src")
                && let Some(value) = tag.attr("content")
            {
                add(&mut head.leads, &value);
            }
        }
        for link in doc.select("head link[rel][href]").nodes() {
            let (Some(rel), Some(href)) = (link.attr("rel"), link.attr("href")) else { continue };
            for name in rel.split_ascii_whitespace() {
                match name.to_ascii_lowercase().as_str() {
                    "apple-touch-icon" | "apple-touch-icon-precomposed" => add(&mut head.icons, &href),
                    "icon" => add(&mut icons, &href),
                    _ => (),
                }
            }
        }
        for icon in icons {
            add(&mut head.icons, &icon);
        }
        add(&mut head.icons, "/favicon.ico");
        head
    }
}

fn tidy(s: &str) -> Option<String> {
    let s = epub::collapse(s);
    (!s.is_empty()).then_some(s)
}

/// "By Jane Doe" as "Jane Doe".
fn byline(raw: &str) -> Option<String> {
    let s = tidy(raw)?;
    let s = ["By ", "by ", "BY "].iter().find_map(|p| s.strip_prefix(p)).map_or(s.as_str(), str::trim);
    tidy(s)
}

fn host(url: &str) -> &str {
    let rest = url.split_once("://").map_or(url, |(_, r)| r);
    rest.split(['/', '?']).next().unwrap_or(rest)
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    pub(crate) const PNG: &[u8] = b"\x89PNG\r\n\x1a\nnot really";

    /// A page the way a site serves one: navigation, a sign-up box, the article and its comments.
    pub(crate) fn page() -> String {
        let words = "The tide came in slowly over the flats, and the birds lifted as it reached them. ".repeat(6);
        format!(
            r##"<!doctype html><html lang="en"><head>
            <title>Notes on the tide | The Shore</title>
            <meta property="og:title" content="Notes on the tide">
            <meta property="og:site_name" content="The Shore">
            <meta name="author" content="By Ana Lima">
            <meta property="article:published_time" content="2026-11-20T08:00:00Z">
            <meta name="description" content="What the flats do at dawn.">
            <script>track()</script><style>p {{ color: red }}</style>
            </head><body>
            <nav><a href="/">Home</a> <a href="/about">About</a></nav>
            <div class="newsletter-signup"><p>Subscribe to The Shore for more!</p></div>
            <article>
              <h1>Notes on the tide</h1>
              <p>{words}It is <em>never</em> the same twice, as <a href="/essays/salt">an earlier essay</a> said.<sup><a href="#fn1" class="footnote-ref">1</a></sup></p>
              <p>{words}</p>
              <h2>At dawn</h2>
              <figure><img src="/img/flats.png" alt="The flats at dawn"><figcaption>The flats, 6 a.m.</figcaption></figure>
              <ul><li>Curlews</li><li>Dunlin &amp; knot</li></ul>
              <blockquote><p>The sea is the same as it was.</p></blockquote>
              <p>{words}</p>
              <div class="footnotes"><ol><li id="fn1" class="footnote">Counted on the 19th.</li></ol></div>
            </article>
            <section id="comments"><h3>Comments</h3><p>First!</p></section>
            <footer>© The Shore</footer>
            </body></html>"##
        )
    }

    #[test]
    fn a_page_becomes_one_chapter_of_markdown_with_where_it_came_from() {
        let mut fetched = vec![];
        let mut fetch = |url: &str| {
            fetched.push(url.to_string());
            Some(PNG.to_vec())
        };
        let parsed = parse("https://shore.example/2026/tide#comments", &page(), &mut fetch).unwrap();
        let book = &parsed.book;
        assert_eq!(book.format, Format::Article);
        assert_eq!(book.id, article_id("https://shore.example/2026/tide"), "the fragment is not part of the article");
        assert_eq!(book.title, "Notes on the tide");
        assert_eq!(book.author.as_deref(), Some("Ana Lima"));
        let source = book.source.as_ref().unwrap();
        assert_eq!(source.url, "https://shore.example/2026/tide");
        assert_eq!(source.site.as_deref(), Some("The Shore"));
        assert_eq!(source.published.as_deref(), Some("2026-11-20T08:00:00Z"));
        assert_eq!(source.excerpt.as_deref(), Some("What the flats do at dawn."));

        assert_eq!(book.chapters.len(), 1);
        let text = &book.chapters[0].text;
        assert!(text.starts_with("# Notes on the tide\n\n"), "{text}");
        assert_eq!(text.matches("Notes on the tide").count(), 1, "the title is written once: {text}");
        assert!(text.contains("It is *never* the same twice"), "{text}");
        assert!(text.contains("[an earlier essay](https://shore.example/essays/salt)"), "a link out is absolute: {text}");
        assert!(text.contains("[^1]") && text.contains("[^1]: Counted on the 19th."), "the footnote is a note: {text}");
        assert!(text.contains("## At dawn"), "{text}");
        let image = format!("![The flats at dawn]({}/1.png \"The flats, 6 a.m.\")", image_dir(&book.id));
        assert!(text.contains(&image), "the picture is local, with its caption: {text}");
        assert!(text.contains("- Curlews\n- Dunlin & knot"), "{text}");
        assert!(text.contains("> The sea is the same as it was."), "{text}");
        for furniture in ["Home", "Subscribe", "First!", "©", "track()", "color: red"] {
            assert!(!text.contains(furniture), "{furniture:?} is page furniture: {text}");
        }
        assert_eq!(fetched, ["https://shore.example/img/flats.png", "https://shore.example/favicon.ico"]);
        assert_eq!(parsed.images, [("1.png".to_string(), PNG.to_vec()), ("icon.png".to_string(), PNG.to_vec())]);
    }

    #[test]
    fn a_page_streamed_in_hidden_pieces_is_read_once_its_pieces_are_in_place() {
        // LessWrong's shape: React's streaming render shows a fallback, the post arrives hidden at the end and
        // inline scripts move each piece into place (a piece may hold another's placeholder); the post is
        // marked for read-later apps, wrapped in a class Readability takes for comments, beside real comments.
        let words = "The tide came in slowly over the flats, and the birds lifted as it reached them. ".repeat(6);
        let comment = "I think the flats were quieter last spring, though the birds were the same. ".repeat(6);
        let html = format!(
            r#"<!doctype html><html><head><title>Notes on the tide — The Shore</title>
            <meta property="og:title" content="Notes on the tide — The Shore">
            <meta name="citation_title" content="Notes on the tide">
            <meta name="citation_author" content="Ana Lima">
            </head><body>
            <nav><a href="/">Home</a></nav>
            <main><!--$?--><template id="B:0"></template><p>Loading the post…</p><!--/$--></main>
            <script>$RC=function(b,c){{}};$RS=function(a,b){{}};</script>
            <div hidden id="S:0"><div class="post">
              <div class="byline"><a href="/u/ana">Ana Lima</a>20th Nov 20264 min read</div><h1>78</h1>
              <div class="instapaper_body content"><div class="commentOnSelection"><template id="P:1"></template></div></div>
              <section class="comments"><p>{comment}</p><p>{comment}</p><p>{comment}</p></section>
            </div></div>
            <script>$RC("B:0","S:0")</script>
            <div hidden id="S:1"><p>{words}</p><p>{words}It is never the same twice.</p></div>
            <script>$RS("S:1","P:1")</script>
            </body></html>"#
        );
        let book = parse("https://shore.example/2026/tide", &html, &mut |_| None).unwrap().book;
        assert_eq!(book.title, "Notes on the tide");
        assert_eq!(book.author.as_deref(), Some("Ana Lima"));
        let text = &book.chapters[0].text;
        assert!(text.contains("It is never the same twice."), "{text}");
        for furniture in ["Loading", "78", "quieter last spring"] {
            assert!(!text.contains(furniture), "{furniture:?} is not the post: {text}");
        }

        let into_itself = r#"<html><body><div hidden id="S:9"><p>x<template id="P:9"></template></p></div><script>$RS("S:9","P:9")</script></body></html>"#;
        let _ = parse("https://shore.example/2026/loop", into_itself, &mut |_| None);
    }

    #[test]
    fn a_glossary_link_previews_the_term_and_definition_without_the_discussion() {
        let html = r#"<html><head><title>Akrasia — LessWrong</title><meta property="og:title" content="Akrasia — LessWrong"></head><body>
            <h1 class="LWTagPage-title">Akrasia</h1>
            <div class="LWTagPage-wikiSection"><div class="ContentStyles-tagBody">
                <p><strong>Akrasia</strong> means acting against one's better judgment. Procrastination is one example.</p>
                <p>For related ideas, see the article on <a href="/w/willpower">willpower</a>.</p>
            </div></div>
            <section class="comments"><p>Unrelated discussion</p></section></body></html>"#;
        let parsed = parse("https://www.lesswrong.com/w/akrasia", html, &mut |_| None).unwrap();
        assert_eq!(parsed.book.title, "Akrasia");
        let text = &parsed.book.chapters[0].text;
        assert!(text.contains("against one's better judgment") && text.contains("[willpower](https://www.lesswrong.com/w/willpower)"));
        assert!(!text.contains("Unrelated discussion"));
    }

    #[test]
    fn margin_notes_and_streamed_footnotes_keep_their_links_without_backlinks() {
        let words = "A quiet stretch of coast, just beyond the place where the shore bends. ".repeat(6);
        let html = format!(
            r##"<html><head><title>Coast</title></head><body><article class="instapaper_body">
            <p>{words}An idea<span role="doc-noteref" class="footnote-reference"><a href="#fnpost">1</a></span> here.
            More<sup><a rel="footnote" href="https://original.example/post#fn2">2</a></sup>.
            The tide<span class="sidenote">At dusk see <a href="/w/tides">tides</a>.</span> turns.
            See <a href="/posts/another">this essay</a> or <a href="#details">the details</a>.</p>
            <p id="details">{words}</p></article>
            <ol role="doc-endnotes" class="footnotes">
            <li role="doc-endnote" id="fnpost"><span data-footnote-back-link><sup><a href="#fnrefpost">^</a></sup></span>
            <div class="footnote-content"><p>First note, <a href="/posts/earlier">earlier work</a>.</p><p>More context.</p></div></li>
            <li id="fn2"><span class="type_Sup"> <!-- -->02</span><p>Another note. <a href="#fnref2">↩</a></p></li></ol>
            <section class="comments">Unrelated discussion</section></body></html>"##
        );
        let parsed = parse("https://shore.example/page", &html, &mut |_| None).unwrap();
        let text = &parsed.book.chapters[0].text;
        for expected in [
            "idea[^1]",
            "More[^2]",
            "tide[^3]",
            "[^1]: First note, [earlier work](https://shore.example/posts/earlier). More context.",
            "[^2]: Another note.",
            "[^3]: At dusk see [tides](https://shore.example/w/tides).",
            "[this essay](https://shore.example/posts/another)",
            "[the details](#0:",
        ] {
            assert!(text.contains(expected), "{expected} missing: {text}");
        }
        assert_eq!(text.matches("First note").count(), 1);
        assert!(!text.contains("fnref") && !text.contains('↩') && !text.contains("Unrelated discussion"), "{text}");
    }

    #[test]
    fn a_marker_its_note_links_back_to_isnt_taken_for_a_note() {
        let words = "A quiet stretch of coast, just beyond the place where the shore bends. ".repeat(6);
        let html = format!(
            r##"<html><head><title>Coast</title></head><body><article>
            <p>{words}Spring tides<sup class="footnote" id="fnr1"><a href="#fn1">1</a></sup> run high.</p>
            <p>{words}Neap tides<sup class="footnote" id="fnr2"><a href="#fn2">2</a></sup> run low.</p>
            <p class="footnote" id="fn1"><a href="#fnr1"><sup>1</sup></a> At the full moon.</p>
            <p class="footnote" id="fn2"><a href="#fnr2"><sup>2</sup></a> At the half moon.</p></article></body></html>"##
        );
        let parsed = parse("https://shore.example/page", &html, &mut |_| None).unwrap();
        let text = &parsed.book.chapters[0].text;
        for expected in ["Spring tides[^1] run high.", "Neap tides[^2] run low.", "[^1]: At the full moon.", "[^2]: At the half moon."] {
            assert!(text.contains(expected), "{expected} missing: {text}");
        }
    }

    #[test]
    fn a_picture_that_cant_be_fetched_is_left_out() {
        let parsed = parse("https://shore.example/2026/tide", &page(), &mut |_| None).unwrap();
        assert!(!parsed.book.chapters[0].text.contains("!["));
        assert!(parsed.images.is_empty());
    }

    #[test]
    fn a_page_with_nothing_to_read_or_no_address_is_refused_in_plain_words() {
        let empty = parse("https://shore.example/", "<html><body><nav>Home</nav></body></html>", &mut |_| None).unwrap_err();
        assert!(matches!(empty, ImportError::BadArticle(_)), "{empty:?}");
        let relative = parse("/2026/tide", &page(), &mut |_| None).unwrap_err();
        assert_eq!(relative.to_string(), "This page couldn’t be saved as an article: “/2026/tide” isn’t a full web address.");
    }

    #[test]
    fn site_icons_survive_alongside_the_article_picture() {
        let body = "The tide came in slowly over the flats, and the birds lifted as it reached them. ".repeat(6);
        let with_og = format!(
            r#"<!doctype html><html><head><title>Quiet Tide</title>
            <script>"<link rel='icon' href='/never'>"</script>
            <meta property="og:image" content="../hero.png">
            <link rel="icon" href="https://user:pass@example.net/logo">
            <link rel="icon" href="../icon.png">
            </head><body><article><h1>Quiet Tide</h1><p>{body}</p></article></body></html>"#
        );
        let mut fetched = vec![];
        let parsed = parse("https://shore.example/2026/quiet", &with_og, &mut |u| {
            fetched.push(u.to_string());
            Some(PNG.to_vec())
        })
        .unwrap();
        assert_eq!(fetched, ["https://shore.example/hero.png", "https://shore.example/icon.png"]);
        assert!(parsed.lead.as_deref().is_some_and(|p| p.ends_with("/lead.png")));
        assert!(parsed.icon.as_deref().is_some_and(|p| p.ends_with("/icon.png")));

        let with_icon = format!(
            r#"<!doctype html><html><head><title>Quiet Note</title>
            <link rel="icon" href="/small.png">
            <link rel="apple-touch-icon" href="/touch.png">
            </head><body><article><h1>Quiet Note</h1><p>{body}</p></article></body></html>"#
        );
        let mut fetched_icons = vec![];
        let parsed_icon = parse("https://shore.example/2026/note", &with_icon, &mut |u| {
            fetched_icons.push(u.to_string());
            Some(PNG.to_vec())
        })
        .unwrap();
        assert_eq!(fetched_icons, ["https://shore.example/touch.png"], "apple-touch-icon wins over smaller favicon");
        assert!(parsed_icon.lead.is_none());
        assert!(parsed_icon.icon.as_deref().is_some_and(|p| p.ends_with("/icon.png")));
    }
}
