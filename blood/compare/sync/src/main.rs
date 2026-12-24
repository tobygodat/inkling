mod lib_compare;

use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use inkling_books::{Book, Chapter, Entry, Format, Highlight, Library, Position, Source, article::Artwork, import, library};
use inkling_core::{Documents, Paths};
use inkling_sync::Api;
use inkling_sync::documents::{self, Disk, Local, State as DocState};
use inkling_sync::fake::{Doc as FakeDoc, FAKE_SERVER, Fake};
use inkling_sync::{Error, Method, Response, SignIn, Transport};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::sync::Mutex;
use std::time::{Duration, Instant, UNIX_EPOCH};

// ---------------------------------------------------------------------------
// Deterministic PRNG (SplitMix64)
// ---------------------------------------------------------------------------

pub(crate) struct Rng(pub(crate) u64);

impl Rng {
    pub(crate) fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }

    pub(crate) fn range(&mut self, n: usize) -> usize {
        (self.next() as usize) % n
    }

    pub(crate) fn chance(&mut self, num: usize, den: usize) -> bool {
        self.range(den) < num
    }
}

// ---------------------------------------------------------------------------
// Shared JSON wire types between Rust harness and Blood `sync-driver`
// ---------------------------------------------------------------------------

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(crate) struct RecordedReq {
    pub(crate) method: String,
    pub(crate) url: String,
    pub(crate) auth: Option<String>,
    pub(crate) ct: Option<String>,
    pub(crate) body_b64: String,
}

#[derive(Clone, Debug, Default, Serialize)]
struct DocOpJson {
    op: String,
    d: usize,
    #[serde(skip_serializing_if = "Option::is_none")]
    k: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    saved_at: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    fail_step: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    dup409: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    interleave_doc: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    interleave_text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    full_disk: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    held: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    open: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    typing_k: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    typing_text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    typing_saved_at: Option<u64>,
}

#[derive(Debug, Deserialize)]
struct DocSeqOut {
    requests: Vec<RecordedReq>,
    devices: Vec<DeviceOut>,
    server: BTreeMap<String, ServerDocOut>,
}

#[derive(Debug, PartialEq, Eq, Deserialize)]
struct DeviceOut {
    sync_json: String,
    files: BTreeMap<String, String>,
}

#[derive(Debug, PartialEq, Eq, Deserialize)]
struct ServerDocOut {
    text: String,
    device: String,
    version: u64,
    deleted: bool,
}

#[derive(Debug, Deserialize)]
struct DiskSeqOut {
    requests: Vec<RecordedReq>,
}

#[derive(Debug, Deserialize)]
pub(crate) struct CrossReadOut {
    pub(crate) device: String,
    pub(crate) doc_bases: usize,
    pub(crate) docs: BTreeMap<String, String>,
    pub(crate) books: usize,
    pub(crate) book_ids: Vec<String>,
    pub(crate) chapters: usize,
    pub(crate) highlights: usize,
}

// ---------------------------------------------------------------------------
// Persistent Blood `sync-driver` child process
// ---------------------------------------------------------------------------

pub(crate) struct BloodDriver {
    child: Child,
    stdin: ChildStdin,
    stdout: BufReader<ChildStdout>,
}

impl BloodDriver {
    pub(crate) fn spawn(bin: &Path) -> Self {
        let mut child = Command::new(bin)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::inherit())
            .spawn()
            .unwrap_or_else(|e| panic!("failed to spawn {}: {e}", bin.display()));
        let stdin = child.stdin.take().unwrap();
        let stdout = BufReader::new(child.stdout.take().unwrap());
        BloodDriver { child, stdin, stdout }
    }

    pub(crate) fn call<T: for<'de> Deserialize<'de>>(&mut self, req: &Value) -> T {
        let line = serde_json::to_string(req).unwrap();
        writeln!(self.stdin, "{line}").expect("write to sync-driver");
        self.stdin.flush().expect("flush sync-driver");
        let mut resp = String::new();
        let n = self.stdout.read_line(&mut resp).expect("read from sync-driver");
        assert!(n > 0, "sync-driver exited prematurely");
        serde_json::from_str(&resp).unwrap_or_else(|e| panic!("bad JSON from sync-driver: {e}\nraw: {resp}"))
    }
}

impl Drop for BloodDriver {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

// ---------------------------------------------------------------------------
// Recording + fault-injecting Transport over Rust `Fake`
// ---------------------------------------------------------------------------

#[derive(Default)]
struct RecState {
    reqs: Vec<RecordedReq>,
    fail_step: usize,
    step_count: usize,
    dup409: bool,
    dup409_fired: bool,
    interleave_doc: Option<String>,
    interleave_text: Option<String>,
    interleave_fired: bool,
}

struct RecordingTransport<'a> {
    fake: &'a Fake,
    rec: Mutex<RecState>,
}

impl<'a> RecordingTransport<'a> {
    fn new(fake: &'a Fake) -> Self {
        RecordingTransport { fake, rec: Mutex::default() }
    }

    fn configure(
        &self,
        fail_step: usize,
        dup409: bool,
        interleave_doc: Option<String>,
        interleave_text: Option<String>,
    ) {
        let mut st = self.rec.lock().unwrap();
        st.fail_step = fail_step;
        st.step_count = 0;
        st.dup409 = dup409;
        st.dup409_fired = false;
        st.interleave_doc = interleave_doc;
        st.interleave_text = interleave_text;
        st.interleave_fired = false;
    }

    fn clear_faults(&self) {
        self.configure(0, false, None, None);
    }

    fn take_reqs(&self) -> Vec<RecordedReq> {
        self.rec.lock().unwrap().reqs.clone()
    }
}

pub(crate) fn method_str(m: Method) -> &'static str {
    match m {
        Method::Get => "GET",
        Method::Put => "PUT",
        Method::Post => "POST",
        Method::Delete => "DELETE",
    }
}

impl Transport for RecordingTransport<'_> {
    fn send(&self, method: Method, url: &str, headers: &[(&str, &str)], body: Option<(&str, &[u8])>) -> Result<Response, Error> {
        let auth = headers
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case("authorization"))
            .map(|(_, v)| (*v).to_string());
        let (ct, body_bytes) = match body {
            Some((c, b)) => (Some(c.to_string()), b),
            None => (None, &[][..]),
        };
        let entry = RecordedReq {
            method: method_str(method).to_string(),
            url: url.to_string(),
            auth,
            ct,
            body_b64: B64.encode(body_bytes),
        };
        let (should_fail, should_dup409, interleave_pair) = {
            let mut st = self.rec.lock().unwrap();
            st.reqs.push(entry);
            st.step_count += 1;
            let sf = st.fail_step > 0 && st.step_count == st.fail_step;
            let sd = !sf && st.dup409 && !st.dup409_fired && method == Method::Put && url.contains("/v1/documents/");
            if sd {
                st.dup409_fired = true;
            }
            let ip = if !sf && !st.interleave_fired && method == Method::Get && url.ends_with("/v1/documents") {
                match (st.interleave_doc.clone(), st.interleave_text.clone()) {
                    (Some(did), Some(dtxt)) => {
                        st.interleave_fired = true;
                        Some((did, dtxt))
                    }
                    _ => None,
                }
            } else {
                None
            };
            (sf, sd, ip)
        };
        if should_fail {
            return Err(Error::Offline);
        }
        if should_dup409 {
            let _ = self.fake.send(method, url, headers, body)?;
            return Ok(Response { status: 409, body: br#"{"error":"conflict"}"#.to_vec() });
        }
        let resp = self.fake.send(method, url, headers, body)?;
        if let Some((did, dtxt)) = interleave_pair {
            self.fake.with(|s| {
                let cur_ver = s.documents.get(&did).map_or(0, |d| d.version);
                s.documents.insert(
                    did,
                    FakeDoc {
                        text: dtxt,
                        saved_at: 999,
                        device: "remote-skew".to_string(),
                        version: cur_ver + 1,
                        deleted: false,
                    },
                );
            });
        }
        Ok(resp)
    }
}

// ---------------------------------------------------------------------------
// Request comparison (byte-for-byte, normalizing only wall-clock deleted saved_at)
// ---------------------------------------------------------------------------

pub(crate) fn compare_requests(rust_reqs: &[RecordedReq], blood_reqs: &[RecordedReq]) -> Result<(), String> {
    if rust_reqs.len() != blood_reqs.len() {
        return Err(format!(
            "request count mismatch: rust={} blood={}\nrust_last={:?}\nblood_last={:?}",
            rust_reqs.len(),
            blood_reqs.len(),
            rust_reqs.last(),
            blood_reqs.last()
        ));
    }
    for (i, (r, b)) in rust_reqs.iter().zip(blood_reqs.iter()).enumerate() {
        if r.method != b.method || r.url != b.url || r.auth != b.auth || r.ct != b.ct {
            return Err(format!("request #{i} meta mismatch:\n  rust : {r:?}\n  blood: {b:?}"));
        }
        if r.body_b64 == b.body_b64 {
            continue;
        }
        let rb = B64.decode(&r.body_b64).unwrap();
        let bb = B64.decode(&b.body_b64).unwrap();
        // Allow ONLY wall-clock `saved_at` difference on `deleted: true` document PUTs.
        if r.method == "PUT" && r.url.contains("/v1/documents/") {
            if let (Ok(mut rv), Ok(mut bv)) = (serde_json::from_slice::<Value>(&rb), serde_json::from_slice::<Value>(&bb)) {
                if rv.get("deleted") == Some(&Value::Bool(true)) && bv.get("deleted") == Some(&Value::Bool(true)) {
                    let rs = rv["saved_at"].as_u64().unwrap_or(0);
                    let bs = bv["saved_at"].as_u64().unwrap_or(0);
                    if rs.abs_diff(bs) < 60_000 {
                        rv["saved_at"] = Value::from(0);
                        bv["saved_at"] = Value::from(0);
                        // Also verify exact key order and canonical serialization once saved_at is equalized.
                        let r_norm = serde_json::to_string(&rv).unwrap();
                        let b_norm = serde_json::to_string(&bv).unwrap();
                        if r_norm == b_norm {
                            continue;
                        }
                    }
                }
            }
        }
        return Err(format!(
            "request #{i} ({} {}) body byte mismatch:\n  rust : {}\n  blood: {}",
            r.method,
            r.url,
            String::from_utf8_lossy(&rb),
            String::from_utf8_lossy(&bb),
        ));
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// Mode A: Rust execution + independent data-loss oracle for `doc_seq`
// ---------------------------------------------------------------------------

struct RustCmpDisk<'a> {
    files: &'a mut BTreeMap<String, (String, u64)>,
    held: BTreeSet<String>,
    open: Option<String>,
    full_disk: bool,
}

impl Disk for RustCmpDisk<'_> {
    fn read(&self, id: &str) -> Option<String> {
        self.files.get(id).map(|(t, _)| t.clone())
    }
    fn write(&mut self, id: &str, text: &str, saved_at: u64) -> Result<(), String> {
        if self.full_disk {
            return Err("disk full".into());
        }
        self.files.insert(id.to_string(), (text.to_string(), saved_at));
        Ok(())
    }
    fn remove(&mut self, id: &str) -> Result<(), String> {
        if self.full_disk || self.open.as_deref() == Some(id) {
            return Err("blocked".into());
        }
        self.files.remove(id);
        Ok(())
    }
    fn open_to_sync(&self, id: &str) -> bool {
        !self.held.contains(id)
    }
}

struct RustDev {
    files: BTreeMap<String, (String, u64)>,
    state: DocState,
}

fn rust_run_one_sync(
    api: &Api,
    rec: &RecordingTransport,
    dev: &mut RustDev,
    op: &DocOpJson,
    kept: &mut BTreeSet<String>,
) {
    rec.configure(
        op.fail_step.unwrap_or(0),
        op.dup409.unwrap_or(false),
        op.interleave_doc.clone(),
        op.interleave_text.clone(),
    );
    let locals: Vec<Local> = dev
        .files
        .iter()
        .map(|(id, (text, saved_at))| Local { id: id.clone(), text: text.clone(), saved_at: *saved_at })
        .collect();
    let mut n = 0usize;
    let out_res = documents::sync(api, &dev.state, &locals, |_| false, |taken| loop {
        n += 1;
        let id = format!("copy{n}");
        if !taken.contains(&id) {
            return id;
        }
    });
    rec.clear_faults();

    // Typing concurrently before `apply`
    if let (Some(tk), Some(tt)) = (op.typing_k, op.typing_text.as_ref()) {
        let keys: Vec<String> = dev.files.keys().cloned().collect();
        if !keys.is_empty() {
            let id = keys[tk % keys.len()].clone();
            if let Some((old, _)) = dev.files.insert(id, (tt.clone(), op.typing_saved_at.unwrap_or(1))) {
                kept.remove(&old);
            }
            kept.insert(tt.clone());
        }
    }

    if let Ok(outcome) = out_res {
        let held: BTreeSet<String> = op.held.clone().unwrap_or_default().into_iter().collect();
        let mut disk = RustCmpDisk {
            files: &mut dev.files,
            held,
            open: op.open.clone(),
            full_disk: op.full_disk.unwrap_or(false),
        };
        documents::apply(outcome, &mut dev.state, &mut disk);
    }
}

fn run_rust_doc_seq(num_devices: usize, ops: &[DocOpJson]) -> (DocSeqOut, BTreeSet<String>) {
    let fake = Fake::memory();
    let rec = RecordingTransport::new(&fake);
    let api = Api::new(&rec, FAKE_SERVER, "fake-access".to_string());

    let names = ["mac", "phone", "ipad"];
    let mut devs: Vec<RustDev> = (0..num_devices)
        .map(|i| RustDev {
            files: BTreeMap::new(),
            state: DocState {
                device: names.get(i).map(|s| (*s).to_string()).unwrap_or_else(|| format!("dev{i}")),
                documents: BTreeMap::new(),
            },
        })
        .collect();

    // Independent data-loss oracle: tracks every text typed by any writer that was NOT
    // explicitly overwritten or deleted by a writer on a device holding that text.
    let mut kept: BTreeSet<String> = BTreeSet::new();
    let mut copy = Default::default();

    for op in ops {
        if op.d >= devs.len() {
            continue;
        }
        match op.op.as_str() {
            "new" => {
                let id = op.id.clone().unwrap();
                let text = op.text.clone().unwrap();
                let saved_at = op.saved_at.unwrap_or(1);
                if !devs[op.d].files.contains_key(&id) {
                    devs[op.d].files.insert(id, (text.clone(), saved_at));
                    kept.insert(text);
                }
            }
            "edit" => {
                let keys: Vec<String> = devs[op.d].files.keys().cloned().collect();
                if !keys.is_empty() {
                    let id = keys[op.k.unwrap_or(0) % keys.len()].clone();
                    let text = op.text.clone().unwrap();
                    let saved_at = op.saved_at.unwrap_or(1);
                    let matches_base = devs[op.d]
                        .state
                        .documents
                        .get(&id)
                        .is_some_and(|b| b.hash == documents::hash(&text));
                    if let Some((old, _)) = devs[op.d].files.insert(id, (text.clone(), saved_at)) {
                        if old != text {
                            kept.remove(&old);
                        }
                    }
                    if !matches_base {
                        kept.insert(text);
                    }
                }
            }
            "delete" => {
                let keys: Vec<String> = devs[op.d].files.keys().cloned().collect();
                if !keys.is_empty() {
                    let id = keys[op.k.unwrap_or(0) % keys.len()].clone();
                    if let Some((old, _)) = devs[op.d].files.remove(&id) {
                        kept.remove(&old);
                    }
                }
            }
            "crash_state" => {
                devs[op.d].state.documents.clear();
            }
            "copy" => copy = fake.with(|s| s.documents.clone()),
            "restore" => {
                fake.with(|s| s.documents = copy.clone());
                // A text no device had yet can't come back from anywhere.
                kept.retain(|text| devs.iter().any(|d| d.files.values().any(|(t, _)| t == text)));
            }
            "sync" => {
                // If an out-of-order interleave write fires on an existing server doc, it models
                // an extra device editing that doc from its current server text to `interleave_text`.
                let prev_srv_text = op
                    .interleave_doc
                    .as_ref()
                    .and_then(|did| fake.with(|s| s.documents.get(did).and_then(|d| (!d.deleted).then(|| d.text.clone()))));
                rust_run_one_sync(&api, &rec, &mut devs[op.d], op, &mut kept);
                if let Some(itxt) = &op.interleave_text {
                    if let Some(old) = prev_srv_text {
                        kept.remove(&old);
                    }
                    // Only if interleave actually fired (i.e. GET /v1/documents didn't fail at step 1)
                    if op.fail_step != Some(1) {
                        kept.insert(itxt.clone());
                    }
                }
            }
            _ => {}
        }
    }

    let clean_sync = DocOpJson {
        op: "sync".into(),
        d: 0,
        k: None,
        id: None,
        text: None,
        saved_at: None,
        fail_step: None,
        dup409: None,
        interleave_doc: None,
        interleave_text: None,
        full_disk: None,
        held: None,
        open: None,
        typing_k: None,
        typing_text: None,
        typing_saved_at: None,
    };
    for _ in 0..4 {
        for dev in &mut devs {
            rust_run_one_sync(&api, &rec, dev, &clean_sync, &mut kept);
        }
    }

    let devices: Vec<DeviceOut> = devs
        .into_iter()
        .map(|dev| DeviceOut {
            sync_json: serde_json::to_string_pretty(&dev.state).unwrap(),
            files: dev.files.into_iter().map(|(k, (t, _))| (k, t)).collect(),
        })
        .collect();
    let server: BTreeMap<String, ServerDocOut> = fake.with(|s| {
        s.documents
            .iter()
            .map(|(k, d)| {
                (
                    k.clone(),
                    ServerDocOut {
                        text: d.text.clone(),
                        device: d.device.clone(),
                        version: d.version,
                        deleted: d.deleted,
                    },
                )
            })
            .collect()
    });
    (DocSeqOut { requests: rec.take_reqs(), devices, server }, kept)
}

fn check_data_loss_invariant(label: &str, out: &DocSeqOut, kept: &BTreeSet<String>) -> Result<(), String> {
    assert!(!out.devices.is_empty());
    let ref_texts: BTreeSet<String> = out.devices[0].files.values().cloned().collect();
    let mut ref_sorted: Vec<String> = out.devices[0].files.values().cloned().collect();
    ref_sorted.sort();
    for (i, dev) in out.devices.iter().enumerate() {
        let mut dev_sorted: Vec<String> = dev.files.values().cloned().collect();
        dev_sorted.sort();
        if dev_sorted != ref_sorted {
            return Err(format!("{label}: device {i} diverged from device 0: {:?} vs {:?}", dev_sorted, ref_sorted));
        }
    }
    let missing: Vec<&String> = kept.difference(&ref_texts).collect();
    if !missing.is_empty() {
        return Err(format!(
            "{label}: DATA LOSS! kept texts missing from final devices: {missing:?}\n  final texts: {ref_texts:?}\n  server: {:?}",
            out.server
        ));
    }
    let live_server: BTreeSet<String> = out
        .server
        .values()
        .filter(|d| !d.deleted)
        .map(|d| d.text.clone())
        .collect();
    let missing_srv: Vec<&String> = kept.difference(&live_server).collect();
    if !missing_srv.is_empty() {
        return Err(format!("{label}: DATA LOSS on server! missing: {missing_srv:?}"));
    }
    if live_server != ref_texts {
        return Err(format!("{label}: live server texts {:?} != device texts {:?}", live_server, ref_texts));
    }
    Ok(())
}

/// `--server-loss`: an old copy put back can lose text in both, so
/// only the comparison counts then.
static SERVER_LOSS: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

fn generate_doc_seq(seed: u64) -> (usize, Vec<DocOpJson>) {
    let mut rng = Rng(seed ^ 0xA5A5_5A5A_1234_9876);
    let num_devices = if seed % 2 == 0 { 2 } else { 3 };
    let len = 5 + rng.range(36); // 5..40 ops
    let mut ops = Vec::with_capacity(len);
    let mut written = 0u64;
    let mut ts = 1_700_000_000_000u64 + seed * 1000;

    let text_for = |seed: u64, n: u64, roll: usize| -> String {
        match roll % 5 {
            0 => format!("text-{seed}-{n}"),
            1 => format!("# Café {seed}\n\n\"Quoted\" \\slash\\ — 日本語 ({n})"),
            2 => format!("Line 1\r\nLine 2\t{seed}-{n}\n"),
            3 => format!("short-{n}"),
            _ => format!("Paragraph {seed}/{n} with emoji 🌊 and\n\nmultiple\nblocks."),
        }
    };

    for _ in 0..len {
        let d = rng.range(num_devices);
        let roll = rng.range(100);
        ts += 10;
        let op = if roll < 22 {
            written += 1;
            let k = rng.range(4);
            let txt = text_for(seed, written, rng.range(12));
            DocOpJson {
                op: "new".into(),
                d,
                k: None,
                id: Some(format!("doc{k}")),
                text: Some(txt),
                saved_at: Some(ts),
                fail_step: None,
                dup409: None,
                interleave_doc: None,
                interleave_text: None,
                full_disk: None,
                held: None,
                open: None,
                typing_k: None,
                typing_text: None,
                typing_saved_at: None,
            }
        } else if roll < 44 {
            written += 1;
            let txt = text_for(seed, written, rng.range(12));
            DocOpJson {
                op: "edit".into(),
                d,
                k: Some(rng.range(5)),
                id: None,
                text: Some(txt),
                saved_at: Some(ts),
                fail_step: None,
                dup409: None,
                interleave_doc: None,
                interleave_text: None,
                full_disk: None,
                held: None,
                open: None,
                typing_k: None,
                typing_text: None,
                typing_saved_at: None,
            }
        } else if roll < 58 {
            DocOpJson {
                op: "delete".into(),
                d,
                k: Some(rng.range(5)),
                id: None,
                text: None,
                saved_at: None,
                fail_step: None,
                dup409: None,
                interleave_doc: None,
                interleave_text: None,
                full_disk: None,
                held: None,
                open: None,
                typing_k: None,
                typing_text: None,
                typing_saved_at: None,
            }
        } else if roll < 64 {
            DocOpJson {
                op: "crash_state".into(),
                d,
                k: None,
                id: None,
                text: None,
                saved_at: None,
                fail_step: None,
                dup409: None,
                interleave_doc: None,
                interleave_text: None,
                full_disk: None,
                held: None,
                open: None,
                typing_k: None,
                typing_text: None,
                typing_saved_at: None,
            }
        } else {
            // Sync with optional faults: typing, held, open, full_disk, fail_step, dup409, interleave.
            let fail_step = if rng.chance(1, 7) { Some(1 + rng.range(5)) } else { None };
            let dup409 = if fail_step.is_none() && rng.chance(1, 9) { Some(true) } else { None };
            let (interleave_doc, interleave_text) = if fail_step.is_none() && dup409.is_none() && rng.chance(1, 10) {
                written += 1;
                let k = rng.range(4);
                (Some(format!("doc{k}")), Some(format!("skew-{seed}-{written}")))
            } else {
                (None, None)
            };
            let full_disk = if rng.chance(1, 9) { Some(true) } else { None };
            let held = if rng.chance(1, 8) {
                Some(vec![format!("doc{}", rng.range(4))])
            } else {
                None
            };
            let open = if rng.chance(1, 8) {
                Some(format!("doc{}", rng.range(4)))
            } else {
                None
            };
            let (typing_k, typing_text, typing_saved_at) = if rng.chance(1, 4) {
                written += 1;
                (Some(rng.range(5)), Some(format!("typed-{seed}-{written}")), Some(ts + 1))
            } else {
                (None, None, None)
            };
            DocOpJson {
                op: "sync".into(),
                d,
                k: None,
                id: None,
                text: None,
                saved_at: None,
                fail_step,
                dup409,
                interleave_doc,
                interleave_text,
                full_disk,
                held,
                open,
                typing_k,
                typing_text,
                typing_saved_at,
            }
        };
        ops.push(op);
    }
    // The server is put back as it was at "copy", or emptied when that comes later.
    if SERVER_LOSS.load(std::sync::atomic::Ordering::Relaxed) {
        for name in ["copy", "restore"] {
            let at = rng.range(ops.len() + 1);
            ops.insert(at, DocOpJson { op: name.into(), ..Default::default() });
        }
    }
    (num_devices, ops)
}

/// Builds a rich multi-doc conflict+edit+delete scenario and interrupts it at every step `step` (1..=12).
fn step_interruption_seq(step: usize) -> (usize, Vec<DocOpJson>) {
    let mk_sync = |d: usize, fail_step: Option<usize>| DocOpJson {
        op: "sync".into(),
        d,
        k: None,
        id: None,
        text: None,
        saved_at: None,
        fail_step,
        dup409: None,
        interleave_doc: None,
        interleave_text: None,
        full_disk: None,
        held: None,
        open: None,
        typing_k: None,
        typing_text: None,
        typing_saved_at: None,
    };
    let mk_new = |d: usize, id: &str, text: &str, saved_at: u64| DocOpJson {
        op: "new".into(),
        d,
        k: None,
        id: Some(id.into()),
        text: Some(text.into()),
        saved_at: Some(saved_at),
        fail_step: None,
        dup409: None,
        interleave_doc: None,
        interleave_text: None,
        full_disk: None,
        held: None,
        open: None,
        typing_k: None,
        typing_text: None,
        typing_saved_at: None,
    };
    let mk_edit = |d: usize, k: usize, text: &str, saved_at: u64| DocOpJson {
        op: "edit".into(),
        d,
        k: Some(k),
        id: None,
        text: Some(text.into()),
        saved_at: Some(saved_at),
        fail_step: None,
        dup409: None,
        interleave_doc: None,
        interleave_text: None,
        full_disk: None,
        held: None,
        open: None,
        typing_k: None,
        typing_text: None,
        typing_saved_at: None,
    };
    let mk_del = |d: usize, k: usize| DocOpJson {
        op: "delete".into(),
        d,
        k: Some(k),
        id: None,
        text: None,
        saved_at: None,
        fail_step: None,
        dup409: None,
        interleave_doc: None,
        interleave_text: None,
        full_disk: None,
        held: None,
        open: None,
        typing_k: None,
        typing_text: None,
        typing_saved_at: None,
    };
    let ops = vec![
        mk_new(0, "doc0", "base-0", 100),
        mk_new(0, "doc1", "base-1", 101),
        mk_new(0, "doc2", "base-2", 102),
        mk_sync(0, None),
        mk_sync(1, None),
        // Now create a conflict on doc0, delete doc1 on dev0, edit doc2 on dev1, add doc3 on dev1.
        mk_edit(0, 0, "mac-conflict-0", 200),
        mk_del(0, 1),
        mk_sync(0, None),
        mk_edit(1, 0, "phone-conflict-0", 205),
        mk_edit(1, 2, "phone-edit-2", 206),
        mk_new(1, "doc3", "phone-new-3", 207),
        // Interrupt dev1 at exact HTTP step `step`!
        mk_sync(1, Some(step)),
    ];
    (2, ops)
}

// ---------------------------------------------------------------------------
// Mode B: Real-folder sequences (`disk_seq`) + bidirectional cross-opening
// ---------------------------------------------------------------------------

struct RustFolderDisk<'a> {
    store: &'a Documents,
}

impl Disk for RustFolderDisk<'_> {
    fn read(&self, id: &str) -> Option<String> {
        self.store.read(id).ok()
    }
    fn write(&mut self, id: &str, text: &str, saved_at: u64) -> Result<(), String> {
        self.store
            .restore(id, text, UNIX_EPOCH + Duration::from_millis(saved_at))
            .map_err(|e| e.to_string())
    }
    fn remove(&mut self, id: &str) -> Result<(), String> {
        self.store.remove(id).map_err(|e| e.to_string())
    }
}

fn rust_disk_sync_docs(api: &Api, data_dir: &Path, state: &mut DocState) {
    let paths = Paths { dir: data_dir.to_path_buf() };
    let folder = Documents::new(&paths);
    let locals: Vec<Local> = folder
        .list()
        .into_iter()
        .filter_map(|d| {
            let text = folder.read(&d.id).ok()?;
            let saved_at = d.changed.duration_since(UNIX_EPOCH).map_or(0, |t| t.as_millis() as u64);
            Some(Local { id: d.id, text, saved_at })
        })
        .collect();
    let mut n = 0usize;
    if let Ok(outcome) = documents::sync(api, state, &locals, |id| folder.path(id).exists(), |taken| loop {
        n += 1;
        let id = format!("copy{n}");
        if !taken.contains(&id) && !folder.path(&id).exists() {
            return id;
        }
    }) {
        let mut disk = RustFolderDisk { store: &folder };
        documents::apply(outcome, state, &mut disk);
    }
}

pub(crate) fn apply_rust_lib_outcome(lib: &mut Library, out: inkling_sync::library::Outcome) {
    for e in out.books {
        let _ = lib.record(e);
    }
    for (id, pos, chapters, at) in out.positions {
        let _ = lib.take_position(&id, pos, chapters, at);
    }
    for (id, marks) in out.highlights {
        let _ = lib.join_highlights(&id, marks);
    }
    for art in out.artwork {
        let _ = lib.add(&art);
    }
    for imp in out.imported {
        let _ = lib.add(&imp);
    }
}

fn run_rust_disk_seq(root: &Path, seed: u64) -> Vec<RecordedReq> {
    let d0 = root.join("dev0");
    let d1 = root.join("dev1");
    let lib0_dir = d0.join("library");
    let lib1_dir = d1.join("library");

    let fake = Fake::memory();
    let rec = RecordingTransport::new(&fake);
    let api = Api::new(&rec, FAKE_SERVER, "fake-access".to_string());

    let mut lib0 = Library::open(&lib0_dir).unwrap();
    let mut lib1 = Library::open(&lib1_dir).unwrap();

    // 1. Seed book with chapters, inline image, cover, position, highlights on dev0.
    let book_title = format!("Book {seed}");
    let bid = import::book_id(book_title.as_bytes());
    let ch0_text = format!("Chapter one of {book_title}.\n\n![Pic](images/{}/1.png \"Fig\")\n", bid.0);
    let ch1_text = format!("Chapter two of {book_title} with more prose.\n");
    let book = Book {
        id: bid.clone(),
        title: book_title.clone(),
        author: Some(format!("Author {seed}")),
        format: Format::Epub,
        parser: inkling_books::book::PARSER,
        chapters: vec![
            Chapter { title: Some("One".into()), text: ch0_text },
            Chapter { title: None, text: ch1_text },
        ],
        source: None,
    };
    fs::create_dir_all(lib0_dir.join("books")).unwrap();
    library::write_atomic(&library::book_path(&lib0_dir, &bid), &serde_json::to_vec(&book).unwrap()).unwrap();
    let img_dir0 = lib0_dir.join(import::image_dir(&bid));
    fs::create_dir_all(&img_dir0).unwrap();
    library::write_atomic(&img_dir0.join("1.png"), b"\x89PNG\r\n\x1a\nimg").unwrap();
    let cov_name = format!("{}.jpg", bid.0);
    fs::create_dir_all(lib0_dir.join("covers")).unwrap();
    library::write_atomic(&lib0_dir.join("covers").join(&cov_name), b"\xff\xd8\xffcov").unwrap();
    let entry0 = Entry {
        id: bid.clone(),
        title: book_title,
        author: Some(format!("Author {seed}")),
        format: Format::Epub,
        position: Position { chapter: 0, fraction: 0.25 },
        added: 1_700_000_000 + seed,
        chapters: 2,
        cover: Some(cov_name),
        opened: 0,
        position_at: 1_700_000_000_100 + seed,
        archived: 0,
        site: None,
        words: 15,
        excerpt: None,
        picture: None,
        icon: None,
        inbox: false,
        newsletter: false,
        moved: vec![],
    };
    lib0.record(entry0).unwrap();

    let hl_count: u64 = if seed % 25 == 0 { 505 } else { (seed % 4) + 1 };
    let hls0: Vec<Highlight> = (0..hl_count)
        .map(|i| Highlight {
            chapter: 0,
            start: (i * 3) as usize,
            end: (i * 3 + 2) as usize,
            words: format!("w{i}"),
            made: 1_700_000_000_000 + i,
        })
        .collect();
    lib0.edit_highlights(&bid, hls0, &[]).unwrap();

    // Seed Article with artwork (lead + icon) on dev0.
    let art_url = format!("https://shore.example/art-{seed}");
    let aid = import::book_id(art_url.as_bytes());
    let art_book = Book {
        id: aid.clone(),
        title: format!("Article {seed}"),
        author: Some("Ana".into()),
        format: Format::Article,
        parser: inkling_books::book::PARSER,
        chapters: vec![Chapter { title: None, text: format!("# Article {seed}\n\nWaves rolled back out to sea.\n") }],
        source: Some(Box::new(Source {
            url: art_url,
            site: Some("The Shore".into()),
            published: None,
            excerpt: Some(format!("Summary {seed}")),
        })),
    };
    library::write_atomic(&library::book_path(&lib0_dir, &aid), &serde_json::to_vec(&art_book).unwrap()).unwrap();
    let lead_rel = library::store_artwork(&lib0_dir, &aid, Artwork::Lead, b"\xff\xd8\xfflead").unwrap();
    let icon_rel = library::store_artwork(&lib0_dir, &aid, Artwork::Icon, b"\x89PNG\r\n\x1a\nicon").unwrap();
    let art_entry = Entry {
        id: aid.clone(),
        title: format!("Article {seed}"),
        author: Some("Ana".into()),
        format: Format::Article,
        position: Position { chapter: 0, fraction: 0.0 },
        added: 1_700_000_500 + seed,
        chapters: 1,
        cover: None,
        opened: 0,
        position_at: 0,
        archived: 0,
        site: Some("The Shore".into()),
        words: 8,
        excerpt: Some(format!("Summary {seed}")),
        picture: lead_rel,
        icon: icon_rel,
        inbox: seed % 2 == 0,
        newsletter: false,
        moved: vec![],
    };
    lib0.record(art_entry).unwrap();

    // 2. Documents on dev0 and dev1 with deterministic timestamps, conflict, and deletion.
    let p0 = Paths { dir: d0.clone() };
    let p1 = Paths { dir: d1.clone() };
    let docs0 = Documents::new(&p0);
    let docs1 = Documents::new(&p1);
    let mut st0 = DocState { device: "mac".into(), documents: BTreeMap::new() };
    let mut st1 = DocState { device: "phone".into(), documents: BTreeMap::new() };
    docs0
        .restore("note1", &format!("# Note {seed}\n\nFrom Mac."), UNIX_EPOCH + Duration::from_millis(1_700_000_001_000 + seed))
        .unwrap();
    docs0
        .restore("ephemeral", &format!("# Temp {seed}\n\nWill be removed."), UNIX_EPOCH + Duration::from_millis(1_700_000_001_500 + seed))
        .unwrap();
    docs1
        .restore("note1", &format!("# Note {seed}\n\nFrom Phone."), UNIX_EPOCH + Duration::from_millis(1_700_000_002_000 + seed))
        .unwrap();

    // Sync dev0 -> server.
    rust_disk_sync_docs(&api, &d0, &mut st0);
    if let Ok(out) = inkling_sync::library::sync(&api, &lib0_dir) {
        apply_rust_lib_outcome(&mut lib0, out);
    }

    // Sync dev1 <-> server.
    rust_disk_sync_docs(&api, &d1, &mut st1);
    if let Ok(out) = inkling_sync::library::sync(&api, &lib1_dir) {
        apply_rust_lib_outcome(&mut lib1, out);
    }

    // Dev1 advances reading position, adds a highlight, deletes `ephemeral`, syncs back.
    let later = 1_700_000_000_500 + seed;
    let _ = lib1.take_position(&bid, Position { chapter: 1, fraction: 0.6 }, 2, later);
    let _ = lib1.edit_highlights(
        &bid,
        vec![Highlight {
            chapter: 1,
            start: 0,
            end: 7,
            words: "Chapter".into(),
            made: 1_700_000_009_000 + seed,
        }],
        &[],
    );
    let _ = docs1.remove("ephemeral");

    rust_disk_sync_docs(&api, &d1, &mut st1);
    if let Ok(out) = inkling_sync::library::sync(&api, &lib1_dir) {
        apply_rust_lib_outcome(&mut lib1, out);
    }

    // Dev0 syncs again.
    rust_disk_sync_docs(&api, &d0, &mut st0);
    if let Ok(out) = inkling_sync::library::sync(&api, &lib0_dir) {
        apply_rust_lib_outcome(&mut lib0, out);
    }

    // Every 10th seed, delete icon on dev1 to exercise artwork_repair.
    if seed % 10 == 0 {
        if let Some(ae) = lib1.entry(&aid).cloned() {
            if let Some(ip) = lib1.icon_path(&ae) {
                let _ = fs::remove_file(ip);
                if let Ok(out) = inkling_sync::library::sync(&api, &lib1_dir) {
                    apply_rust_lib_outcome(&mut lib1, out);
                }
            }
        }
    }

    inkling_sync::save_state(&p0, &st0).unwrap();
    inkling_sync::save_state(&p1, &st1).unwrap();

    // Exercise feeds, readwise, save_url via SignIn.
    let mut sign_in = SignIn {
        server: FAKE_SERVER.into(),
        client_id: "fake-client-1".into(),
        refresh_token: "fake-refresh".into(),
    };
    let _ = inkling_sync::readwise(&rec, &mut sign_in, Some(&format!("rw-tok-{seed}")));
    let f_res = inkling_sync::follow_feed(&rec, &mut sign_in, &format!("https://example.com/feed-{seed}.xml"));
    let _ = inkling_sync::feeds(&rec, &mut sign_in);
    if let Ok(feed) = f_res {
        let _ = inkling_sync::unfollow_feed(&rec, &mut sign_in, &feed.id);
    }
    let _ = inkling_sync::save_url(&rec, &mut sign_in, &format!("https://example.com/save-{seed}"), Some("<html><title>S</title></html>"));
    let _ = inkling_sync::readwise(&rec, &mut sign_in, None);

    rec.take_reqs()
}

pub(crate) fn collect_tree(root: &Path) -> BTreeMap<String, Vec<u8>> {
    fn walk(base: &Path, cur: &Path, out: &mut BTreeMap<String, Vec<u8>>) {
        let Ok(rd) = fs::read_dir(cur) else { return };
        for entry in rd.flatten() {
            let path = entry.path();
            if path.is_dir() {
                walk(base, &path, out);
            } else {
                let rel = path.strip_prefix(base).unwrap().to_string_lossy().replace('\\', "/");
                out.insert(rel, fs::read(&path).unwrap());
            }
        }
    }
    let mut out = BTreeMap::new();
    walk(root, root, &mut out);
    out
}

fn compare_trees(rust_root: &Path, blood_root: &Path) -> Result<(), String> {
    let rt = collect_tree(rust_root);
    let bt = collect_tree(blood_root);
    let rkeys: Vec<&String> = rt.keys().collect();
    let bkeys: Vec<&String> = bt.keys().collect();
    if rkeys != bkeys {
        return Err(format!("file tree paths differ:\n  rust : {rkeys:?}\n  blood: {bkeys:?}"));
    }
    for (rel, rbytes) in &rt {
        let bbytes = &bt[rel];
        if rbytes == bbytes {
            continue;
        }
        // `artwork-sync.json` contains wall-clock `checked` seconds; verify exact structure & <= 5s skew.
        if rel.ends_with("/artwork-sync.json") {
            if let (Ok(mut rv), Ok(mut bv)) = (serde_json::from_slice::<Value>(rbytes), serde_json::from_slice::<Value>(bbytes)) {
                let rc = rv["checked"].as_u64().unwrap_or(0);
                let bc = bv["checked"].as_u64().unwrap_or(0);
                if rc.abs_diff(bc) <= 5 {
                    rv["checked"] = Value::from(0);
                    bv["checked"] = Value::from(0);
                    if rv == bv {
                        continue;
                    }
                }
            }
        }
        return Err(format!(
            "file `{rel}` byte mismatch:\n  rust ({} B): {}\n  blood ({} B): {}",
            rbytes.len(),
            String::from_utf8_lossy(rbytes),
            bbytes.len(),
            String::from_utf8_lossy(bbytes),
        ));
    }
    Ok(())
}

/// Cross-open a folder with Rust (`inkling_sync`, `inkling_core`, `inkling_books`).
pub(crate) fn rust_inspect_folder(dir: &Path) -> CrossReadOut {
    let paths = Paths { dir: dir.to_path_buf() };
    let state = inkling_sync::load_state(&paths, "mac");
    let folder = Documents::new(&paths);
    let mut docs = BTreeMap::new();
    for d in folder.list() {
        let text = folder.read(&d.id).unwrap();
        docs.insert(d.id, text);
    }
    let lib = Library::open(&dir.join("library")).unwrap();
    let mut book_ids = Vec::new();
    let mut chapters = 0usize;
    let mut highlights = 0usize;
    for e in lib.entries() {
        book_ids.push(e.id.0.clone());
        if let Ok(b) = lib.load(&e.id) {
            chapters += b.chapters.len();
        }
        highlights += lib.highlights(&e.id).len();
    }
    CrossReadOut {
        device: state.device,
        doc_bases: state.documents.len(),
        docs,
        books: lib.entries().len(),
        book_ids,
        chapters,
        highlights,
    }
}

pub(crate) fn assert_cross_eq(label: &str, a: &CrossReadOut, b: &CrossReadOut) -> Result<(), String> {
    if a.device != b.device
        || a.doc_bases != b.doc_bases
        || a.docs != b.docs
        || a.books != b.books
        || a.book_ids != b.book_ids
        || a.chapters != b.chapters
        || a.highlights != b.highlights
    {
        return Err(format!("{label} cross-read mismatch:\n  a: {a:?}\n  b: {b:?}"));
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------

fn main() {
    let mut start_seed: u64 = 0;
    let mut doc_seqs: u64 = 10_000;
    let mut lib_seqs: u64 = 300;
    let mut disk_seqs: u64 = 50;
    let mut only = String::from("all");
    let mut dump_seed: Option<u64> = None;
    let mut dump_lib_seed: Option<u64> = None;
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--seed" => start_seed = args.next().unwrap().parse().unwrap(),
            "--doc-seqs" => doc_seqs = args.next().unwrap().parse().unwrap(),
            "--lib-seqs" => lib_seqs = args.next().unwrap().parse().unwrap(),
            "--disk-seqs" => disk_seqs = args.next().unwrap().parse().unwrap(),
            "--server-loss" => SERVER_LOSS.store(true, std::sync::atomic::Ordering::Relaxed),
            "--only" => only = args.next().unwrap(),
            "--dump-seed" => dump_seed = Some(args.next().unwrap().parse().unwrap()),
            "--dump-lib-seed" => dump_lib_seed = Some(args.next().unwrap().parse().unwrap()),
            other => panic!("unknown arg: {other}"),
        }
    }
    if let Some(s) = dump_lib_seed {
        lib_compare::dump_lib_seed(s);
        return;
    }
    let run_doc = only == "all" || only == "doc";
    let run_lib = only == "all" || only == "lib";
    let run_disk = only == "all" || only == "disk";
    let run_account = only == "all" || only == "account";
    let run_client = only == "all" || only == "client";

    if let Some(s) = dump_seed {
        let (nd, ops) = generate_doc_seq(s);
        println!("seed={s} num_devices={nd}");
        let fake = Fake::memory();
        let rec = RecordingTransport::new(&fake);
        let api = Api::new(&rec, FAKE_SERVER, "fake-access".to_string());
        let names = ["mac", "phone", "ipad"];
        let mut devs: Vec<RustDev> = (0..nd)
            .map(|i| RustDev {
                files: BTreeMap::new(),
                state: DocState { device: names[i].to_string(), documents: BTreeMap::new() },
            })
            .collect();
        let mut kept = BTreeSet::new();
        for (i, op) in ops.iter().enumerate() {
            println!("=== [{i:02}] {} ===", serde_json::to_string(op).unwrap());
            match op.op.as_str() {
                "new" => {
                    let id = op.id.clone().unwrap();
                    let text = op.text.clone().unwrap();
                    if !devs[op.d].files.contains_key(&id) {
                        devs[op.d].files.insert(id, (text.clone(), op.saved_at.unwrap_or(1)));
                        kept.insert(text);
                    }
                }
                "edit" => {
                    let keys: Vec<String> = devs[op.d].files.keys().cloned().collect();
                    if !keys.is_empty() {
                        let id = keys[op.k.unwrap_or(0) % keys.len()].clone();
                        let text = op.text.clone().unwrap();
                        if let Some((old, _)) = devs[op.d].files.insert(id.clone(), (text.clone(), op.saved_at.unwrap_or(1))) {
                            println!("  d{} edited {id}: {:?} -> {:?}", op.d, old, text);
                            kept.remove(&old);
                        }
                        kept.insert(text);
                    }
                }
                "delete" => {
                    let keys: Vec<String> = devs[op.d].files.keys().cloned().collect();
                    if !keys.is_empty() {
                        let id = keys[op.k.unwrap_or(0) % keys.len()].clone();
                        if let Some((old, _)) = devs[op.d].files.remove(&id) {
                            println!("  d{} deleted {id}: {:?}", op.d, old);
                            kept.remove(&old);
                        }
                    }
                }
                "crash_state" => devs[op.d].state.documents.clear(),
                "sync" => {
                    let prev_srv_text = op
                        .interleave_doc
                        .as_ref()
                        .and_then(|did| fake.with(|s| s.documents.get(did).and_then(|d| (!d.deleted).then(|| d.text.clone()))));
                    rust_run_one_sync(&api, &rec, &mut devs[op.d], op, &mut kept);
                    if let Some(itxt) = &op.interleave_text {
                        if let Some(old) = prev_srv_text { kept.remove(&old); }
                        if op.fail_step != Some(1) { kept.insert(itxt.clone()); }
                    }
                }
                _ => {}
            }
            for (di, dv) in devs.iter().enumerate() {
                let fs: BTreeMap<_, _> = dv.files.iter().map(|(k, (t, _))| (k.as_str(), t.as_str())).collect();
                let bs: BTreeMap<_, _> = dv.state.documents.iter().map(|(k, b)| (k.as_str(), (b.version, &b.hash[..6]))).collect();
                println!("  d{di} files={fs:?} base={bs:?}");
            }
            let srv: BTreeMap<_, _> = fake.with(|st| st.documents.iter().map(|(k, d)| (k.clone(), (d.version, d.deleted, d.text.clone()))).collect());
            println!("  srv={srv:?}");
            println!("  kept={kept:?}");
        }
        return;
    }

    let driver_bin = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("target/sync-driver");
    let mut driver = BloodDriver::spawn(&driver_bin);

    let start = Instant::now();
    let mut doc_mismatches = 0u64;
    let mut doc_loss_rust = 0u64;
    let mut doc_loss_blood = 0u64;

    if run_doc {
    // 1. Exhaustive step-by-step interruption tests (steps 1..=12).
    let step_cases = 12usize;
    for step in 1..=step_cases {
        let (num_devices, ops) = step_interruption_seq(step);
        let (rust_out, kept) = run_rust_doc_seq(num_devices, &ops);
        let blood_out: DocSeqOut = driver.call(&serde_json::json!({
            "mode": "doc_seq",
            "num_devices": num_devices,
            "ops": ops,
        }));
        if let Err(e) = check_data_loss_invariant(&format!("step-interrupt-{step} (rust)"), &rust_out, &kept) {
            eprintln!("RUST DATA LOSS: {e}");
            doc_loss_rust += 1;
        }
        if let Err(e) = check_data_loss_invariant(&format!("step-interrupt-{step} (blood)"), &blood_out, &kept) {
            eprintln!("BLOOD DATA LOSS: {e}");
            doc_loss_blood += 1;
        }
        if let Err(e) = compare_requests(&rust_out.requests, &blood_out.requests) {
            eprintln!("MISMATCH step-interrupt-{step} requests: {e}");
            doc_mismatches += 1;
        } else if rust_out.devices != blood_out.devices || rust_out.server != blood_out.server {
            eprintln!("MISMATCH step-interrupt-{step} state:\n  rust : {:?}\n  blood: {:?}", rust_out.devices, blood_out.devices);
            doc_mismatches += 1;
        }
    }

    // 1b. Empty document & identical-text non-conflict differential check.
    {
        let mk_new = |d: usize, id: &str, text: &str, saved_at: u64| DocOpJson {
            op: "new".into(),
            d,
            k: None,
            id: Some(id.into()),
            text: Some(text.into()),
            saved_at: Some(saved_at),
            fail_step: None,
            dup409: None,
            interleave_doc: None,
            interleave_text: None,
            full_disk: None,
            held: None,
            open: None,
            typing_k: None,
            typing_text: None,
            typing_saved_at: None,
        };
        let mk_sync = |d: usize| DocOpJson {
            op: "sync".into(),
            d,
            k: None,
            id: None,
            text: None,
            saved_at: None,
            fail_step: None,
            dup409: None,
            interleave_doc: None,
            interleave_text: None,
            full_disk: None,
            held: None,
            open: None,
            typing_k: None,
            typing_text: None,
            typing_saved_at: None,
        };
        let ops = vec![
            mk_new(0, "empty", "", 100),
            mk_new(0, "same", "identical prose", 101),
            mk_new(1, "same", "identical prose", 102),
            mk_sync(0),
            mk_sync(1),
        ];
        let (rust_out, _) = run_rust_doc_seq(2, &ops);
        let blood_out: DocSeqOut = driver.call(&serde_json::json!({
            "mode": "doc_seq",
            "num_devices": 2,
            "ops": ops,
        }));
        assert_eq!(rust_out.devices[0].files.len(), 2, "identical text must not create conflict copy");
        if let Err(e) = compare_requests(&rust_out.requests, &blood_out.requests) {
            eprintln!("MISMATCH empty/same requests: {e}");
            doc_mismatches += 1;
        } else if rust_out.devices != blood_out.devices || rust_out.server != blood_out.server {
            eprintln!("MISMATCH empty/same state");
            doc_mismatches += 1;
        }
    }

    // 2. Seeded 2-device and 3-device document sequences.
    let mut two_dev_count = 0u64;
    let mut three_dev_count = 0u64;
    let mut total_doc_requests = 0u64;
    for i in 0..doc_seqs {
        let seed = start_seed + i;
        let (num_devices, ops) = generate_doc_seq(seed);
        if num_devices == 2 {
            two_dev_count += 1;
        } else {
            three_dev_count += 1;
        }
        let (rust_out, kept) = run_rust_doc_seq(num_devices, &ops);
        let blood_out: DocSeqOut = driver.call(&serde_json::json!({
            "mode": "doc_seq",
            "num_devices": num_devices,
            "ops": ops,
        }));
        total_doc_requests += rust_out.requests.len() as u64;

        if let Err(e) = check_data_loss_invariant(&format!("doc_seq seed={seed} (rust)"), &rust_out, &kept) {
            if doc_loss_rust < 10 {
                eprintln!("RUST DATA LOSS seed={seed}: {e}");
            }
            doc_loss_rust += 1;
        }
        if let Err(e) = check_data_loss_invariant(&format!("doc_seq seed={seed} (blood)"), &blood_out, &kept) {
            if doc_loss_blood < 10 {
                eprintln!("BLOOD DATA LOSS seed={seed}: {e}");
            }
            doc_loss_blood += 1;
        }

        let mut mismatch_reason = None;
        if let Err(e) = compare_requests(&rust_out.requests, &blood_out.requests) {
            mismatch_reason = Some(format!("requests: {e}"));
        } else if rust_out.devices != blood_out.devices {
            mismatch_reason = Some(format!("devices differ:\n  rust : {:?}\n  blood: {:?}", rust_out.devices, blood_out.devices));
        } else if rust_out.server != blood_out.server {
            mismatch_reason = Some(format!("server differs:\n  rust : {:?}\n  blood: {:?}", rust_out.server, blood_out.server));
        }
        if let Some(reason) = mismatch_reason {
            if doc_mismatches < 10 {
                eprintln!("MISMATCH doc_seq seed={seed} ({num_devices} devices): {reason}");
            }
            doc_mismatches += 1;
        }
    }

    let doc_elapsed = start.elapsed();
    println!(
        "doc_seq: {} seeded (start={}) ({} 2-dev, {} 3-dev) + {} step-interrupts, {} HTTP requests | mismatches={} rust_data_loss={} blood_data_loss={} ({:.2}s)",
        doc_seqs,
        start_seed,
        two_dev_count,
        three_dev_count,
        step_cases,
        total_doc_requests,
        doc_mismatches,
        doc_loss_rust,
        doc_loss_blood,
        doc_elapsed.as_secs_f64()
    );
    }

    // 3. Random + deterministic library sequences, account OAuth/PKCE/query suite, and SyncClient suite.
    let lib_start = Instant::now();
    let lib_stats = lib_compare::run_all_lib_account_client(
        &mut driver,
        start_seed,
        lib_seqs,
        run_lib,
        run_account,
        run_client,
    );
    if run_lib || run_account || run_client {
        println!(
            "lib_seq: {} seeded (start={}) + {} edge/fault cases ({} cross-opens), {} HTTP requests | account={} client={} | mismatches={} ({:.2}s)",
            lib_stats.random_seqs,
            start_seed,
            lib_stats.det_cases,
            lib_stats.cross_opens,
            lib_stats.total_reqs,
            lib_stats.account_cases,
            lib_stats.client_cases,
            lib_stats.mismatches,
            lib_start.elapsed().as_secs_f64()
        );
    }

    // 4. Combined documents + library real-folder sequences + bidirectional cross-opening.
    let disk_start = Instant::now();
    let mut disk_mismatches = 0u64;
    let mut cross_mismatches = 0u64;
    let mut total_disk_requests = 0u64;

    if run_disk {
    for i in 0..disk_seqs {
        let seed = start_seed + i;
        let rust_tmp = tempfile::tempdir().unwrap();
        let blood_tmp = tempfile::tempdir().unwrap();

        let rust_reqs = run_rust_disk_seq(rust_tmp.path(), seed);
        let blood_res: DiskSeqOut = driver.call(&serde_json::json!({
            "mode": "disk_seq",
            "root": blood_tmp.path().to_string_lossy(),
            "seed": seed,
        }));
        total_disk_requests += rust_reqs.len() as u64;

        if let Err(e) = compare_requests(&rust_reqs, &blood_res.requests) {
            if disk_mismatches < 10 {
                eprintln!("MISMATCH disk_seq seed={seed} requests: {e}");
            }
            disk_mismatches += 1;
        }
        if let Err(e) = compare_trees(rust_tmp.path(), blood_tmp.path()) {
            if disk_mismatches < 10 {
                eprintln!("MISMATCH disk_seq seed={seed} disk tree: {e}");
            }
            disk_mismatches += 1;
        }

        // Cross-open BOTH dev0 and dev1 in BOTH directions (Rust opens Blood, Blood opens Rust).
        for sub in ["dev0", "dev1"] {
            let r_dir = rust_tmp.path().join(sub);
            let b_dir = blood_tmp.path().join(sub);

            let rust_on_rust = rust_inspect_folder(&r_dir);
            let rust_on_blood = rust_inspect_folder(&b_dir);
            if let Err(e) = assert_cross_eq(&format!("seed={seed} {sub} rust-opens-blood"), &rust_on_rust, &rust_on_blood) {
                if cross_mismatches < 10 {
                    eprintln!("MISMATCH {e}");
                }
                cross_mismatches += 1;
            }

            let blood_on_rust: CrossReadOut = driver.call(&serde_json::json!({
                "mode": "cross_read",
                "dir": r_dir.to_string_lossy(),
            }));
            if let Err(e) = assert_cross_eq(&format!("seed={seed} {sub} blood-opens-rust"), &rust_on_rust, &blood_on_rust) {
                if cross_mismatches < 10 {
                    eprintln!("MISMATCH {e}");
                }
                cross_mismatches += 1;
            }
        }
    }

    let disk_elapsed = disk_start.elapsed();
    println!(
        "disk_seq: {} real-folder sequences (start={}) ({} cross-opens), {} HTTP requests | disk_mismatches={} cross_mismatches={} ({:.2}s)",
        disk_seqs,
        start_seed,
        disk_seqs * 4,
        total_disk_requests,
        disk_mismatches,
        cross_mismatches,
        disk_elapsed.as_secs_f64()
    );
    }

    if doc_mismatches > 0
        || (!SERVER_LOSS.load(std::sync::atomic::Ordering::Relaxed) && (doc_loss_rust > 0 || doc_loss_blood > 0))
        || lib_stats.mismatches > 0
        || disk_mismatches > 0
        || cross_mismatches > 0
    {
        std::process::exit(1);
    }
}
