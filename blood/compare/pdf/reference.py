"""Build an isolated copy of pdf.rs with a plain-text Doc sink; run its original tests too."""
from pathlib import Path
import subprocess
p=Path('tmp')
(p/'src').mkdir(exist_ok=True,parents=True)
(p/'Cargo.toml').write_text('''[workspace]
[package]
name="pdf-reference"
version="0.1.0"
edition="2024"
[dependencies]
pdf-extract="=0.12.1"
serde_json="1"
''')
books=Path('../../../books/src')
src=(books/'pdf.rs').read_text().replace('#[cfg(test)]','').replace('doc.save_to(&mut out).unwrap();','''doc.save_to(&mut out).unwrap();
std::fs::write(format!("test-{}.pdf",pages.len()),&out).unwrap();''')
collapse=(books/'epub.rs').read_text().split('pub(crate) fn collapse')[1].split('\n}')[0]
(p/'src/main.rs').write_text(src+'''
mod epub { pub fn collapse'''+collapse+'''
} }
mod book {
 #[derive(Debug)] pub struct Chapter { pub title: Option<String>, pub text:String }
 pub fn display_title(t:&str)->&str {t}
}
mod markdown {
 #[derive(Default)] pub struct Doc(Vec<String>);
 pub struct Inline(String);
 impl Inline { pub fn text(s:impl Into<String>)->Self{Self(s.into())} }
 impl Doc {
 pub fn heading(&mut self,_:usize,_:&[Inline]){}
 pub fn paragraph(&mut self,p:&[Inline]){self.0.push(p[0].0.clone())}
 pub fn finish(self)->String{self.0.join("\\n\\n")}
 }
}
fn main(){
 tests::build(&[vec!["Just one page of plain text, long enough to count as text for the check."]]);
 for f in std::env::args().skip(1) {
 let result=match parse(&std::fs::read(&f).unwrap()){
 Ok(p)=>serde_json::json!({"title":p.title,"author":p.author,"sections":p.chapters.iter().map(|c|serde_json::json!({"title":c.title,"paragraphs":c.text.split("\\n\\n").collect::<Vec<_>>() })).collect::<Vec<_>>()}),
 Err(PdfError::NoText)=>serde_json::json!("NoText"),Err(_)=>serde_json::json!("Unreadable")};
 std::fs::write(format!("{f}.json"),result.to_string()).unwrap();
 }
}
''')
for cmd in [['cargo','test'],['cargo','build'],['target/debug/pdf-reference']]:
 subprocess.run(cmd,cwd=p,check=True)
subprocess.run(['target/debug/pdf-reference',*sorted(x.name for x in p.glob('*.pdf'))],cwd=p,check=True)
