//! The original client, as the Swift app runs it: `ffi/src` copied by `build.sh`, with a constructor
//! added for a test server. One process is one running app. It reads a JSON command a line, sends
//! every request to `run.mjs` over stdout, and answers with one JSON line.

use inkling_core::{KeyStore, Secret};
use inkling_ffi::{DocumentStore, Fetcher, InklingError, Library, PendingSync, SignInSession, SyncClient};
use inkling_sync::{Error, Method, NewsletterSender, Response, SenderState, Transport};
use base64::{Engine, engine::general_purpose::STANDARD};
use serde_json::{Map, Value, json};
use std::io::{BufRead, Write};
use std::sync::Arc;

fn line() -> Option<Value> {
    let mut text = String::new();
    match std::io::stdin().lock().read_line(&mut text) {
        Ok(n) if n > 0 => serde_json::from_str(&text).ok(),
        _ => None,
    }
}

fn say(value: Value) {
    let mut out = std::io::stdout().lock();
    writeln!(out, "{value}").unwrap();
    out.flush().unwrap();
}

struct Bridge;

impl Transport for Bridge {
    fn send(&self, method: Method, url: &str, headers: &[(&str, &str)], body: Option<(&str, &[u8])>) -> Result<Response, Error> {
        let method = match method {
            Method::Get => "GET",
            Method::Put => "PUT",
            Method::Post => "POST",
            Method::Delete => "DELETE",
        };
        say(json!({ "rpc": "http", "method": method, "url": url, "headers": headers,
            "body_type": body.map(|b| b.0), "body_b64": body.map(|b| STANDARD.encode(b.1)).unwrap_or_default() }));
        let answer = line().ok_or(Error::Offline)?;
        if answer["offline"] == true {
            return Err(Error::Offline);
        }
        let body = STANDARD.decode(answer["body_b64"].as_str().unwrap_or("")).unwrap();
        Ok(Response { status: answer["status"].as_u64().unwrap() as u16, body })
    }
}

impl Fetcher for Bridge {
    fn fetch(&self, url: String) -> Option<Vec<u8>> {
        let answer = self.send(Method::Get, &url, &[], None).ok()?;
        (200..300).contains(&answer.status).then_some(answer.body)
    }
}

/// The Keychain's place, in a file outside the data folder, so the other app finds it too.
struct FileKeys(String);

impl FileKeys {
    fn all(&self) -> Map<String, Value> {
        std::fs::read(&self.0).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
    }
}

impl KeyStore for FileKeys {
    fn get(&self, secret: Secret) -> Option<String> {
        self.all().get(secret.account())?.as_str().map(str::to_owned)
    }
    fn set(&self, secret: Secret, value: &str) -> Result<(), String> {
        let mut all = self.all();
        all.insert(secret.account().into(), value.trim().into());
        std::fs::write(&self.0, Value::Object(all).to_string()).map_err(|e| e.to_string())
    }
    fn remove(&self, secret: Secret) -> Result<(), String> {
        let mut all = self.all();
        all.remove(secret.account());
        std::fs::write(&self.0, Value::Object(all).to_string()).map_err(|e| e.to_string())
    }
}

fn name(e: InklingError) -> String {
    match e {
        InklingError::SignedOut => "SignedOut".into(),
        InklingError::Cancelled => "Cancelled".into(),
        InklingError::Sync { message } => message,
        other => other.to_string(),
    }
}

struct App {
    client: Arc<SyncClient>,
    documents: Arc<DocumentStore>,
    library: Arc<Library>,
    session: Option<Arc<SignInSession>>,
    pending: Option<Arc<PendingSync>>,
}

fn passages(text: &str) -> Vec<inkling_ffi::Passage> {
    let rows: Vec<Value> = serde_json::from_str::<Value>(text).unwrap()["highlights"].as_array().unwrap().clone();
    rows.iter().map(|h| inkling_ffi::Passage {
        chapter: h["chapter"].as_u64().unwrap() as u32,
        start: h["start"].as_u64().unwrap(),
        end: h["end"].as_u64().unwrap(),
        words: h["words"].as_str().unwrap().into(),
        made: h["made"].as_u64().unwrap(),
    }).collect()
}

impl App {
    fn run(&mut self, c: &Value) -> Result<Value, InklingError> {
        let s = |key: &str| c[key].as_str().unwrap_or("").to_string();
        let client = &self.client;
        let senders = |list: inkling_sync::NewsletterSenders| json!(list.senders);
        Ok(match c["op"].as_str().unwrap() {
            "begin" => {
                let session = client.begin_sign_in("inkling://callback".into(), "Inkling".into())?;
                let url = session.url();
                self.session = Some(session);
                json!(url)
            }
            "finish" => {
                client.finish_sign_in(self.session.take().unwrap(), s("callback"))?;
                Value::Null
            }
            "signed" => json!(client.is_signed_in()),
            "out" => {
                client.sign_out()?;
                Value::Null
            }
            "fetch" => {
                self.pending = Some(client.fetch()?);
                Value::Null
            }
            // Account.swift applies on the main actor, then asks who sent newsletters.
            "apply" => {
                let held = c["held"].as_array().unwrap().iter().map(|h| h.as_str().unwrap().to_string()).collect();
                let open = c["open"].as_str().map(str::to_string);
                let r = client.apply(self.pending.take().unwrap(), self.library.clone(), self.documents.clone(), open, held)?;
                let list = client.newsletter_senders().ok().map(senders);
                json!({ "touched": r.touched_docs, "imported": r.imported_count, "artwork": r.artwork_updated, "books": r.books_added,
                    "positions": r.positions_updated, "highlights": r.highlights_updated, "readwise": r.readwise_connected,
                    "problems": r.problems, "senders": list })
            }
            "connect" => json!(client.connect_readwise(s("token"))?),
            "disconnect" => json!(client.disconnect_readwise()?),
            "feeds" => json!(client.feeds()?.into_iter().map(|f| json!([f.id, f.url, f.title])).collect::<Vec<_>>()),
            "follow" => json!(client.follow_feed(s("url"))?.id),
            "unfollow" => {
                client.unfollow_feed(s("id"))?;
                Value::Null
            }
            "senders" => senders(client.newsletter_senders()?),
            "decide" => {
                let who = NewsletterSender { address: s("address"), verified: c["verified"] == true, name: "".into(), state: SenderState::Waiting, letters: 0, subject: None };
                senders(client.decide_sender(who, c["approve"] == true)?)
            }
            "write" => {
                self.documents.write(s("id"), s("text"))?;
                Value::Null
            }
            "remove" => {
                self.documents.remove(s("id"))?;
                Value::Null
            }
            "read" => json!(self.documents.read(s("id"))?),
            "add" => json!(self.library.add_file(s("path"))?.id),
            "page" => json!(self.library.save_article(s("url"), s("html"), Arc::new(Bridge))?.id),
            "position" => {
                self.library.set_position(s("id"), c["chapter"].as_u64().unwrap() as u32, c["fraction"].as_f64().unwrap() as f32)?;
                Value::Null
            }
            "archive" => {
                self.library.set_archived(s("id"), c["on"] == true)?;
                Value::Null
            }
            "inbox" => {
                self.library.set_inbox(s("id"), c["on"] == true)?;
                Value::Null
            }
            "mark" => {
                self.library.edit_highlights(s("id"), passages(&s("new")), passages(&s("gone")))?;
                Value::Null
            }
            op => panic!("unknown op {op}"),
        })
    }
}

fn main() {
    let open = line().unwrap();
    let s = |key: &str| open[key].as_str().unwrap().to_string();
    let client = SyncClient::open_with(s("dir"), s("kind"), s("server"), Arc::new(Bridge), Box::new(FileKeys(s("keys"))));
    let mut app = App { client, documents: DocumentStore::open(s("dir")).unwrap(), library: Library::open(s("dir")).unwrap(), session: None, pending: None };
    say(json!({ "ok": true }));
    while let Some(command) = line() {
        say(match app.run(&command) {
            Ok(value) => json!({ "ok": true, "value": value }),
            Err(e) => json!({ "ok": false, "error": name(e) }),
        });
    }
}
