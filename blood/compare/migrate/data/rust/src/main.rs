//! The original app's hands on a data folder: `run DIR OPS` does what the file OPS lists through
//! core, books and sync, as the Swift app's FFI does, and `dump DIR` prints every stored field.

use inkling_books::{self as books, Book, BookId, Format, Highlight, Library, highlights};
use inkling_core::{Paths, appearance, conversation::{Conversation, Turn}, documents::Documents, store::Settings};
use serde_json::{Value, from_value, json, to_value};
use std::{fs, path::Path, time::{Duration, UNIX_EPOCH}};

type Any<T> = Result<T, Box<dyn std::error::Error>>;

fn view(op: &Value, key: &str) -> appearance::View {
    if op[key] == "writing" { appearance::View::Writing } else { appearance::View::Reading }
}

fn step(dir: &Path, op: &Value) -> Any<()> {
    let paths = Paths { dir: dir.into() };
    let docs = Documents::new(&paths);
    let shelf = dir.join("library");
    let text = |key: &str| op[key].as_str().unwrap_or_default().to_string();
    let int = |key: &str| op[key].as_u64().unwrap_or(0);
    let id = BookId(text("id"));
    let library = || Library::open(&shelf);
    let place = || from_value::<books::Position>(op["position"].clone());
    let marks = |key: &str| from_value::<Vec<Highlight>>(op[key].clone());
    let mut fetch = |url: &str| fs::read(Path::new(&text("pictures")).join(url.rsplit('/').next()?)).ok();
    let settings = |change: &dyn Fn(&mut Settings)| {
        let mut s = Settings::load(&paths);
        change(&mut s);
        s.save(&paths)
    };
    match op["op"].as_str().unwrap_or_default() {
        "write" => docs.write(&text("id"), &text("text"))?,
        "restore" => docs.restore(&text("id"), &text("text"), UNIX_EPOCH + Duration::from_millis(int("ms")))?,
        "delete" => docs.remove(&text("id"))?,
        "migrate" => docs.migrate(&paths)?,
        "document" => settings(&|s| s.document = Some(text("id")))?,
        "provider" => { let p = from_value(op["value"].clone())?; settings(&|s| s.provider = p)? }
        "model" => { let p = from_value(op["provider"].clone())?; settings(&|s| s.set_model(p, &text("value")))? }
        "density" => { let d = from_value(op["value"].clone())?; settings(&|s| s.reading.density = d)? }
        "settings" => from_value::<Settings>(op["value"].clone())?.save(&paths)?,
        "look" => {
            let (field, value) = (text("field"), op["value"].clone());
            settings(&|s| s.change_look(view(op, "view"), |a| {
                let mut v = to_value(&*a).unwrap();
                v[&field] = value.clone();
                *a = from_value(v).unwrap();
            }))?;
        }
        "file" => { let p = books::prepare(&shelf, Path::new(&text("path")))?; library()?.add(&p)?; }
        "page" => { let p = books::prepare_article(&shelf, &text("url"), &fs::read_to_string(text("path"))?, &mut fetch)?; library()?.add(&p)?; }
        "finish" => {
            let p = books::library::finish_article(&shelf, &id, &fs::read_to_string(text("path"))?, &mut fetch)?;
            let mut l = library()?;
            l.add(&p)?;
            l.share_icons()?;
        }
        "insert" => { library()?.insert(&from_value::<Book>(op["book"].clone())?)?; }
        "record" => {
            fs::write(books::library::book_path(&shelf, &from_value::<Book>(op["book"].clone())?.id), serde_json::to_vec(&op["book"])?)?;
            library()?.record(from_value(op["entry"].clone())?)?;
        }
        "position" => library()?.set_position(&id, place()?)?,
        "synced" => { library()?.take_position(&id, place()?, int("chapters") as usize, int("at"))?; }
        "archive" => library()?.set_archived(&id, op["on"] == true)?,
        "inbox" => library()?.set_inbox(&id, op["on"] == true)?,
        "opened" => library()?.opened(&id)?,
        "mark" => library()?.edit_highlights(&id, marks("new")?, &marks("gone")?)?,
        "join" => { library()?.join_highlights(&id, from_value(op["marks"].clone())?)?; }
        "read" => {
            let (_, upgrade) = books::library::open(&shelf, &id)?;
            if let Some(p) = upgrade { library()?.add(&p)?; }
        }
        "remove" => { library()?.remove(&id)?; }
        "undo" => { let mut l = library()?; let gone = l.remove(&id)?; l.restore(gone)?; }
        "turn" => { let mut c = Conversation::load(&paths); c.push(from_value::<Turn>(op["turn"].clone())?); c.save(&paths)?; }
        other => return Err(format!("unknown step {other}").into()),
    }
    Ok(())
}

fn dump(dir: &Path) -> Any<Value> {
    let paths = Paths { dir: dir.into() };
    let docs = Documents::new(&paths);
    let shelf = dir.join("library");
    let settings = Settings::load(&paths);
    let listed: Vec<Value> = docs.list().into_iter().map(|d| {
        let ns = d.changed.duration_since(UNIX_EPOCH).map_or(0, |t| t.as_nanos() as u64);
        json!({ "id": d.id, "title": d.title, "changed": ns, "text": docs.read(&d.id).ok() })
    }).collect();
    let library = if shelf.is_dir() { Some(Library::open(&shelf)?) } else { None };
    let books: Vec<Value> = library.iter().flat_map(|l| l.entries().iter().map(|e| {
        let html = fs::read_to_string(books::library::original_path(&shelf, &e.id, Format::Article)).ok();
        json!({
            "entry": e, "progress": e.progress(), "book": l.load(&e.id).ok(), "marks": highlights::load(&shelf, &e.id), "html": html.map(|h| h.len()),
            "cover": l.cover_path(e).is_some_and(|p| p.is_file()), "picture": l.picture_path(e).is_some_and(|p| p.is_file()), "icon": l.icon_path(e).is_some_and(|p| p.is_file()),
        })
    })).collect();
    let state = fs::read(dir.join("sync.json")).ok().and_then(|b| serde_json::from_slice::<inkling_sync::State>(&b).ok()).unwrap_or_default();
    Ok(json!({
        "settings": settings, "documents": listed, "open": docs.last_open(settings.document.as_deref()), "books": books,
        "unfinished": library.map(|l| l.unfinished().into_iter().map(|(id, url)| json!([id, url])).collect::<Vec<_>>()).unwrap_or_default(),
        "conversation": Conversation::load(&paths), "sync": state,
    }))
}

fn main() -> Any<()> {
    let args: Vec<String> = std::env::args().collect();
    let dir = Path::new(&args[2]);
    if args[1] == "dump" {
        println!("{}", dump(dir)?);
        return Ok(());
    }
    for line in fs::read_to_string(&args[3])?.split('\n').filter(|l| !l.is_empty()) {
        // As in the app, one that fails is reported and the rest go on.
        if let Err(e) = step(dir, &serde_json::from_str(line)?) { println!("failed {}: {e}", &line[..line.floor_char_boundary(90)]); }
    }
    Ok(())
}
