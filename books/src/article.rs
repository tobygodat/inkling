//! A web page saved by its address. Readability (`dom_smoothie`) finds the article in the page
//! and what the page says about it, and the EPUB walker writes it as Markdown (ADR 0006), so an
//! article reads, highlights, syncs and answers agents the way a book does.

use dom_smoothie::dom_query::{Document, NodeData, NodeRef};
use dom_smoothie::{Config, Readability, ReadabilityError};

use crate::book::{Book, BookId, Format, PARSER, Source};
use crate::epub;
use crate::import::{ImportError, Parsed, book_id, image_dir};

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
    place_streamed_pieces(&doc);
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
    let title = cited_title.or_else(|| tidy(&article.title)).unwrap_or_else(|| host(url).to_string());
    // The article's title opens its one chapter, as a book's chapter opens with its own.
    let src = format!("<h1>{}</h1>{}", html_escape::encode_text(&title), &*article.content);
    let dir = image_dir(&id);
    let mut page = epub::page(&src, &format!("{dir}/"), fetch);
    if page.chapters.iter().all(|c| c.text.lines().filter(|l| !l.trim().is_empty()).count() < 2) {
        return Err(ImportError::BadArticle("it has no text to read".into()));
    }
    let (mut lead, mut icon) = (None, None);
    if page.images.is_empty() {
        let head = head_images(html, url);
        for candidate in head.leads {
            if let Some(bytes) = fetch(&candidate)
                && let Some(ext) = epub::image_extension(&bytes)
            {
                let name = format!("lead.{ext}");
                lead = Some(format!("{dir}/{name}"));
                page.images.push((name, bytes));
                break;
            }
        }
        if lead.is_none() {
            for candidate in head.icons {
                if let Some(bytes) = fetch(&candidate)
                    && let Some(ext) = icon_extension(&bytes)
                {
                    let name = format!("icon.{ext}");
                    icon = Some(format!("{dir}/{name}"));
                    page.images.push((name, bytes));
                    break;
                }
            }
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
    let (body, marked) = (doc.select("body"), doc.select(".instapaper_body"));
    let ([body], [article]) = (body.nodes(), marked.nodes()) else { return };
    for child in body.children() {
        child.remove_from_parent();
    }
    body.append_child(article);
}

struct HeadImages {
    leads: Vec<String>,
    icons: Vec<String>,
}

fn icon_extension(bytes: &[u8]) -> Option<&'static str> {
    epub::image_extension(bytes).or_else(|| bytes.starts_with(&[0x00, 0x00, 0x01, 0x00]).then_some("ico"))
}

/// Lead image (`og:image`, `twitter:image`) and site icon (`apple-touch-icon`, `icon`, `/favicon.ico`)
/// addresses declared in the page's HTML, resolved against `base`.
fn head_images(html: &str, base: &str) -> HeadImages {
    let mut leads = vec![];
    let mut touch = vec![];
    let mut icons = vec![];
    let head = html.find("</head>").or_else(|| html.find("</HEAD>")).map_or(html, |end| &html[..end]);
    let mut rest = head;
    while let Some(open) = rest.find('<') {
        rest = &rest[open + 1..];
        let Some(close) = rest.find('>') else { break };
        let tag = &rest[..close];
        rest = &rest[close + 1..];
        let name = tag.split(|c: char| c.is_ascii_whitespace() || c == '/').next().unwrap_or("");
        if name.eq_ignore_ascii_case("meta") {
            let key = attr(tag, "property").or_else(|| attr(tag, "name"));
            if let Some(key) = key
                && (key.eq_ignore_ascii_case("og:image")
                    || key.eq_ignore_ascii_case("og:image:secure_url")
                    || key.eq_ignore_ascii_case("twitter:image"))
                && let Some(content) = attr(tag, "content").and_then(|v| resolve_url(base, &v))
                && !leads.contains(&content)
            {
                leads.push(content);
            }
        } else if name.eq_ignore_ascii_case("link")
            && let Some(rel) = attr(tag, "rel")
            && let Some(href) = attr(tag, "href").and_then(|v| resolve_url(base, &v))
        {
            let tokens: Vec<String> = rel.split_ascii_whitespace().map(|t| t.to_ascii_lowercase()).collect();
            if tokens.iter().any(|t| t == "apple-touch-icon" || t == "apple-touch-icon-precomposed") {
                if !touch.contains(&href) {
                    touch.push(href);
                }
            } else if tokens.iter().any(|t| t == "icon") && !icons.contains(&href) {
                icons.push(href);
            }
        }
    }
    touch.extend(icons);
    if let Some(favicon) = resolve_url(base, "/favicon.ico")
        && !touch.contains(&favicon)
    {
        touch.push(favicon);
    }
    HeadImages { leads, icons: touch }
}

/// Reads an HTML attribute's value from the inside of a start tag.
fn attr(tag: &str, wanted: &str) -> Option<String> {
    let bytes = tag.as_bytes();
    let mut i = 0;
    while i < bytes.len() && !bytes[i].is_ascii_whitespace() {
        i += 1;
    }
    while i < bytes.len() {
        while i < bytes.len() && (bytes[i].is_ascii_whitespace() || bytes[i] == b'/') {
            i += 1;
        }
        let start = i;
        while i < bytes.len() && !bytes[i].is_ascii_whitespace() && bytes[i] != b'=' && bytes[i] != b'/' {
            i += 1;
        }
        let name = &tag[start..i];
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        let value = if i < bytes.len() && bytes[i] == b'=' {
            i += 1;
            while i < bytes.len() && bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            if i < bytes.len() && (bytes[i] == b'"' || bytes[i] == b'\'') {
                let quote = bytes[i];
                i += 1;
                let vstart = i;
                while i < bytes.len() && bytes[i] != quote {
                    i += 1;
                }
                let v = &tag[vstart..i];
                if i < bytes.len() {
                    i += 1;
                }
                Some(v)
            } else {
                let vstart = i;
                while i < bytes.len() && !bytes[i].is_ascii_whitespace() {
                    i += 1;
                }
                Some(&tag[vstart..i])
            }
        } else {
            None
        };
        if name.eq_ignore_ascii_case(wanted) {
            return value.map(|v| html_escape::decode_html_entities(v.trim()).into_owned());
        }
    }
    None
}

fn resolve_url(base: &str, raw: &str) -> Option<String> {
    let raw = raw.trim();
    if raw.is_empty() || raw.starts_with("data:") || raw.starts_with("javascript:") {
        return None;
    }
    if raw.starts_with("https://") || raw.starts_with("http://") {
        return Some(raw.to_string());
    }
    let (scheme, rest) = base.split_once("://")?;
    if !scheme.eq_ignore_ascii_case("http") && !scheme.eq_ignore_ascii_case("https") {
        return None;
    }
    if raw.starts_with("//") {
        return Some(format!("{scheme}:{raw}"));
    }
    let (authority, path_part) = match rest.find(['/', '?', '#']) {
        Some(at) => (&rest[..at], &rest[at..]),
        None => (rest, "/"),
    };
    if authority.is_empty() {
        return None;
    }
    if raw.starts_with('/') {
        return Some(format!("{scheme}://{authority}{raw}"));
    }
    let path = path_part.split(['?', '#']).next().unwrap_or("/");
    let dir = match path.rfind('/') {
        Some(at) => &path[..=at],
        None => "/",
    };
    Some(format!("{scheme}://{authority}{dir}{raw}"))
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
        assert_eq!(fetched, ["https://shore.example/img/flats.png"], "each picture is fetched once, by its full address");
        assert_eq!(parsed.images, [("1.png".to_string(), PNG.to_vec())]);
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
    fn an_article_without_body_images_falls_back_to_og_image_then_site_icon() {
        let body = "The tide came in slowly over the flats, and the birds lifted as it reached them. ".repeat(6);
        let with_og = format!(
            r#"<!doctype html><html><head><title>Quiet Tide</title>
            <meta property="og:image" content="/hero.png">
            <link rel="icon" href="/icon.png">
            </head><body><article><h1>Quiet Tide</h1><p>{body}</p></article></body></html>"#
        );
        let mut fetched = vec![];
        let parsed = parse("https://shore.example/2026/quiet", &with_og, &mut |u| {
            fetched.push(u.to_string());
            Some(PNG.to_vec())
        })
        .unwrap();
        assert_eq!(fetched, ["https://shore.example/hero.png"]);
        assert!(parsed.lead.as_deref().is_some_and(|p| p.ends_with("/lead.png")));
        assert!(parsed.icon.is_none());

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
