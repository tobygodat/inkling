//! Readability can drop an aside or a list of notes as page chrome. Keep only
//! notes referenced by the surviving article and feed them to the same
//! footnote walker as books. The stored Markdown works offline.
use dom_smoothie::dom_query::{Document, NodeRef};
use std::collections::{HashMap, HashSet};
use url::Url;

const MARGINS: &str = ".sidenote, .marginnote, .margin-note, .side-note, aside[role=note]";

pub(super) fn collect(doc: &Document, url: &str) -> Vec<String> {
    let mut notes = Vec::new();
    let Ok(base) = Url::parse(url) else { return notes };
    let targets: HashMap<_, _> = doc.select("[id]").nodes().iter().filter_map(|n| Some((n.id_attr()?.to_string(), *n))).collect();
    let mut named = HashMap::new();
    for link in doc.select("a[href]").nodes() {
        let Some(href) = link.attr("href") else { continue };
        let Some((page, fragment)) = href.rsplit_once('#') else { continue };
        let Some(target) = targets.get(fragment) else { continue };
        // A collected note has left the page. Its link back can name a marker classed as a footnote too.
        if !link.ancestors_it(None).any(|n| n.is("body")) {
            continue;
        }
        let marked = link.is("[role=doc-noteref], [rel~=footnote], .footnote-ref, .noteref")
            || link.parent().is_some_and(|p| p.is("[role=doc-noteref], [data-footnote-reference], .footnote-reference"));
        if !marked && (!page.is_empty() && page != url || !is_note(target)) {
            continue;
        }
        let number = *named.entry(target.id).or_insert_with(|| {
            notes.push(content(target, &base, Some(link)));
            target.remove_from_parent();
            notes.len()
        });
        link.set_attr("href", &format!("#inkling-note-{number}"));
        link.add_class("footnote-ref");
        if link.text().trim().is_empty() {
            link.set_text(number.to_string());
        }
    }
    for margin in doc.select(MARGINS).nodes() {
        if margin.text().trim().is_empty() || margin.ancestors_it(None).any(|n| n.is("nav, header, footer, a, .comments")) {
            continue;
        }
        notes.push(content(margin, &base, None));
        let number = notes.len();
        margin.replace_with_html(format!(r##"<a class="footnote-ref" href="#inkling-note-{number}">{number}</a>"##));
    }
    notes
}

fn is_note(node: &NodeRef) -> bool {
    node.is("[role=doc-endnote], [role=doc-footnote], .footnote, .endnote, [data-footnote-item]")
        || node.is(MARGINS)
        || node.ancestors_it(Some(3)).any(|n| n.is(".footnotes, [role=doc-endnotes]"))
}

fn content(note: &NodeRef, base: &Url, marker: Option<&NodeRef>) -> String {
    let label: Option<u32> = marker.and_then(|m| m.text().trim().parse().ok());
    // The id a link back names is on the marker or just around it.
    let ids: Vec<_> = marker.iter().flat_map(|m| m.id_attr().into_iter().chain(m.ancestors_it(Some(2)).filter_map(|n| n.id_attr()))).collect();
    // Some publishers repeat the zero-padded reference before the note itself.
    if let Some(label) = label
        && let Some(prefix) = note.children().into_iter().find(|child| child.is_element() || !child.text().trim().is_empty())
        && prefix.is("span, sup")
        && prefix.text().trim().parse::<u32>().ok() == Some(label)
    {
        prefix.remove_from_parent();
    }
    for child in note.descendants() {
        if !child.is_element() {
            continue;
        }
        if child.is("[data-footnote-back-link], [role=doc-backlink], .footnote-backref, script, style, form, iframe") {
            child.remove_from_parent();
        } else if let Some(href) = child.attr("href") {
            let back = href.strip_prefix('#').is_some_and(|to| ids.iter().any(|id| **id == *to));
            if back || href.starts_with("#fnref") || href.starts_with("#footnote-ref") {
                child.remove_from_parent();
            } else if let Ok(url) = base.join(&href)
                && matches!(url.scheme(), "https" | "http")
                && url.username().is_empty()
                && url.password().is_none()
            {
                child.set_attr("href", url.as_str());
            } else {
                child.remove_attr("href");
            }
        }
    }
    note.inner_html().to_string()
}

pub(super) fn append(src: &mut String, notes: Vec<String>) {
    if notes.is_empty() {
        return;
    }
    let visible: HashSet<usize> = src.split("#inkling-note-").skip(1).filter_map(|s| s.split_once('"')?.0.parse().ok()).collect();
    for (index, html) in notes.into_iter().enumerate() {
        if visible.contains(&(index + 1)) {
            let id = format!("inkling-note-{}", index + 1);
            src.push_str(&format!(r#"<div class="footnote" id="{id}">{html}</div>"#));
        }
    }
}
