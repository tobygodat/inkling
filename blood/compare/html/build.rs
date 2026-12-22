use std::{env, fs};
fn main() {
    let path = "../../../books/src/article.rs";
    println!("cargo:rerun-if-changed={path}");
    let src = fs::read_to_string(path).unwrap();
    let part = |a: &str, b: &str| src.split_once(a).unwrap().1.split_once(b).unwrap().0;
    println!("cargo:rerun-if-changed=../../../books/src/epub.rs");
    println!("cargo:rerun-if-changed=../../../books/src/article/notes.rs");
    let epub = fs::read_to_string("../../../books/src/epub.rs").unwrap();
    let collapse = epub
        .split_once("pub(crate) fn collapse")
        .unwrap()
        .1
        .split_once("fn dir_of")
        .unwrap()
        .0;
    let code = format!(
        r#"
 use dom_smoothie::{{Config,Readability,dom_query::{{Document,NodeRef,NodeData}}}};
 #[path="{}"] mod notes;
 fn place_streamed_pieces{}
 #[derive(Default)] struct HeadImages {{ leads:Vec<String>,icons:Vec<String> }}
 impl HeadImages {{
 fn in_page{}
 mod epub {{ pub fn collapse{collapse} }}
 fn tidy{}
 fn byline{}
 fn extract(html:&str,url:&str)->Option<serde_json::Value>{{
 let classes = {}
 let mut readability=Readability::with_document(doc,Some(url),Some(config)).ok()?;
 let article=readability.parse().ok()?;
 let title = {}
 let author = {}
 let mut body=article.content.to_string();
 notes::append(&mut body, notes);
 Some(serde_json::json!([title,author.unwrap_or_default(),article.site_name.as_deref().and_then(tidy).unwrap_or_default(),article.published_time.as_deref().and_then(tidy).unwrap_or_default(),article.excerpt.as_deref().and_then(tidy).unwrap_or_default(),body,head.leads,head.icons]))
 }}
 "#,
        fs::canonicalize("../../../books/src/article/notes.rs")
            .unwrap()
            .display(),
        part("fn place_streamed_pieces", "/// Separate from numbered"),
        part("fn in_page", "fn tidy"),
        part("fn tidy", "/// \"By Jane Doe"),
        part("fn byline", "#[cfg(test)]"),
        part("let classes = ", "let mut readability"),
        part("let title = ", "// The article's title"),
        part("let author = ", "let book = ")
    );
    fs::write(format!("{}/spec.rs", env::var("OUT_DIR").unwrap()), code).unwrap();
}
