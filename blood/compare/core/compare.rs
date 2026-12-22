use inkling_core::Review;
use serde_json::{Value, json};
use std::{
    io::Write,
    process::{Command, Stdio},
};
fn run(input: String, expected: Vec<Value>) -> usize {
    let mut child = Command::new("./runner")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    child
        .stdin
        .take()
        .unwrap()
        .write_all(input.as_bytes())
        .unwrap();
    let output = child.wait_with_output().unwrap();
    assert!(output.status.success());
    let actual = String::from_utf8(output.stdout).unwrap();
    assert_eq!(actual.split_terminator('\n').count(), expected.len());
    let mut bad = 0;
    for ((line, want), source) in actual
        .split_terminator('\n')
        .zip(expected)
        .zip(input.split_terminator('\n'))
    {
        let got: Value = serde_json::from_str(line).unwrap();
        if got != want {
            if bad < 1 {
                eprintln!("{source} got {got}, expected {want}");
            }
            bad += 1;
        }
    }
    bad
}
fn main() {
    words();
    prompts_and_settings();
    disk();
    providers();
    if std::env::args().any(|a| a == "--providers") {
        return;
    }
    let src = include_str!("../../../core/src/review/tests.rs");
    let raw = src
        .split_once("= &[")
        .unwrap()
        .1
        .split_once("];")
        .unwrap()
        .0;
    let vocab: Vec<String> =
        serde_json::from_str(&format!("[{}]", raw.trim_end().trim_end_matches(','))).unwrap();
    let mut seed = 2938237u64;
    let mut rng = |n: usize| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        seed as usize % n
    };
    let mut bad = 0;
    for _ in 0..100 {
        let mut input = String::new();
        let mut expected = vec![];
        for _ in 0..2000 {
            let tokens = (0..rng(40))
                .map(|_| vocab[rng(vocab.len())].as_str())
                .collect::<Vec<_>>();
            let draft = tokens.concat();
            let mut version = String::new();
            if rng(4) == 0 {
                for _ in 0..rng(40) {
                    version.push_str(&vocab[rng(vocab.len())]);
                }
            } else {
                let count = rng(40);
                for (i, t) in tokens.iter().enumerate() {
                    match if i < count { rng(4) } else { 3 } {
                        0 => version.push_str(&vocab[rng(vocab.len())]),
                        1 => (),
                        2 => {
                            version.push_str(t);
                            version.push_str(&vocab[rng(vocab.len())]);
                        }
                        _ => version.push_str(t),
                    }
                }
            }
            let mut review = Review::new(&draft, &version);
            let decisions = rng(100000);
            for (i, id) in review
                .changes()
                .map(|c| c.id)
                .collect::<Vec<_>>()
                .into_iter()
                .enumerate()
            {
                match (decisions >> (i % 16)) % 3 {
                    0 => review.accept(id),
                    1 => review.reject(id),
                    _ => (),
                }
            }
            let s = review.stats();
            let edits = review
                .edits()
                .into_iter()
                .map(|e| json!({"start":e.range.start,"end":e.range.end,"text":e.text}))
                .collect::<Vec<_>>();
            review.accept_rest();
            let mut all = Review::new(&draft, &version);
            all.accept_rest();
            let hunks = all
                .edits()
                .into_iter()
                .map(|e| json!({"start":e.range.start,"end":e.range.end,"text":e.text}))
                .collect::<Vec<_>>();
            expected.push(json!({"all":hunks,"mixed":edits,"added":s.words_added,"removed":s.words_removed,"result":review.result()}));
            input += &json!([draft, version, decisions.to_string()]).to_string();
            input.push('\n');
        }
        bad += run(input, expected);
    }
    println!("200000 reviews, {bad} mismatches");
    assert_eq!(bad, 0);
}

#[path = "../../../core/src/mock.rs"]
mod mock;
fn providers() {
    use inkling_core::{Cancel, Prompt, Provider, providers::stream_at};
    let prompt = Prompt {
        system: "Be brief.".into(),
        user: "Once".into(),
    };
    let mut input = String::new();
    let mut expected = vec![];
    for p in Provider::ALL {
        let (delta, end, error) = match p {
            Provider::Claude => (
                r#"{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi 🐈"}}"#,
                r#"{"type":"message_stop"}"#,
                r#"{"type":"message_delta","delta":{"stop_reason":"refusal"}}"#,
            ),
            Provider::Gemini => (
                r#"{"candidates":[{"content":{"parts":[{"thought":true,"text":"ignore"},{"text":"Hi 🐈"}]}}]}"#,
                r#"{"candidates":[{"finishReason":"STOP"}]}"#,
                r#"{"promptFeedback":{"blockReason":"SAFETY"}}"#,
            ),
            Provider::ChatGpt => (
                r#"{"type":"response.output_text.delta","delta":"Hi 🐈"}"#,
                r#"{"type":"response.completed"}"#,
                r#"{"type":"response.failed","response":{"error":{"code":"rate_limit_exceeded"}}}"#,
            ),
        };
        for model in [p.default_model(), "other-model"] {
            for (status, body) in [
                (200, format!("data: {delta}\r\n\r\ndata: {end}\n\n")),
                (200, format!("data: {delta}\n\n")),
                (200, format!("data: {delta}\n\ndata: {error}\n\n")),
                (401, "{}".into()),
                (503, "{}".into()),
                (429, "{}".into()),
            ] {
                let (base, seen) = mock::serve(if status == 200 {
                    mock::Reply::Stream {
                        events: vec![body.clone()],
                        hold: false,
                    }
                } else {
                    mock::Reply::Status {
                        code: status,
                        body: body.clone(),
                    }
                });
                let mut pieces = vec![];
                let error = stream_at(
                    &base,
                    p,
                    model,
                    "test-key",
                    &prompt,
                    &Cancel::default(),
                    &mut |s| pieces.push(s),
                )
                .err()
                .unwrap_or_default();
                let req = seen.recv().unwrap();
                assert!(req.line.starts_with("POST "));
                assert_eq!(req.header("content-type"), Some("application/json"));
                input += &json!([p, model, status.to_string(), body]).to_string();
                input.push('\n');
                expected.push(json!({"body":req.body,"pieces":pieces,"error":error}));
            }
        }
    }
    let n = expected.len();
    let bad = run(input, expected);
    println!("{n} provider requests and responses, {bad} mismatches");
    assert_eq!(bad, 0);
}

fn disk() {
    use inkling_core::{
        Citation, Conversation, Documents, Mode, Part, Paths, Provider, Rgb, Settings, Turn, View,
    };
    use std::fs;
    let paths = Paths {
        dir: "target/roundtrip".into(),
    };
    let docs = Documents::new(&paths);
    let mut s = Settings::default();
    let mut c = Conversation::default();
    for i in 0..8 {
        if i > 0 {
            s.provider = Provider::ALL[i % 3];
            s.set_model(s.provider, " X \"a\" 🐈\nnext ");
            s.document = Some("doc".into());
            s.set_synced(false, View::Writing);
            s.change_look(View::Reading, |a| a.mode = Mode::TONES[i % 5]);
            s.change_look(View::Writing, |a| {
                a.paint(Part::Text, Rgb::new(0xabcdef));
                a.markdown = false;
            });
            c.push(Turn {
                asked: format!("cat {i}\n\t猫"),
                answer: "a \"quoted\" answer".into(),
                made: u64::MAX,
                citations: vec![Citation {
                    n: 1,
                    title: "title".into(),
                    chapter: u32::MAX,
                    ..Citation::default()
                }],
                ..Turn::default()
            });
        }
        s.save(&paths).unwrap();
        c.save(&paths).unwrap();
        docs.write("doc", "# Title\r\n\r\n猫").unwrap();
        let bytes = || {
            [paths.settings(), paths.conversation(), docs.path("doc")].map(|p| fs::read(p).unwrap())
        };
        let before = bytes();
        assert_eq!(
            run(
                "[\"disk\",\"roundtrip\"]\n".into(),
                vec![json!(["disk", "roundtrip"])]
            ),
            0
        );
        for (left, right) in before.iter().zip(bytes()) {
            assert_eq!(
                String::from_utf8_lossy(left),
                String::from_utf8_lossy(&right)
            );
        }
        assert_eq!(Settings::load(&paths), s);
        assert_eq!(Conversation::load(&paths), c);
        assert_eq!(docs.read("doc").unwrap(), "# Title\r\n\r\n猫");
    }
    println!("24 Rust → Blood → Rust files, 0 byte mismatches");
}

fn words() {
    use unicode_segmentation::UnicodeSegmentation;
    let mut input = String::new();
    let mut expected = vec![];
    for line in include_str!("WordBreakTest.txt").lines() {
        let text = line
            .split('#')
            .next()
            .unwrap()
            .split_whitespace()
            .filter_map(|part| u32::from_str_radix(part, 16).ok())
            .map(|c| char::from_u32(c).unwrap())
            .collect::<String>();
        if text.is_empty() {
            continue;
        }
        expected.push(json!([
            text.split_word_bounds().collect::<Vec<_>>(),
            text.unicode_words().collect::<Vec<_>>()
        ]));
        input += &json!(["words", text]).to_string();
        input.push('\n');
    }
    let count = expected.len();
    let bad = run(input, expected);
    println!("{count} Rust word split and count cases, {bad} mismatches");
    assert_eq!(bad, 0);
}

fn prompts_and_settings() {
    use inkling_core::{Ask, Request, Settings};
    let mut input = String::new();
    let mut expected = vec![];
    for draft in [
        "Once upon a time",
        "here　i dont think teh big house was very quiet\n",
        "said 'hello' 🐈.",
        "word\r\n小さい",
    ] {
        for (action, ask) in [
            ("fix", Ask::FixGrammar),
            ("word", Ask::FindWord(0..4)),
            ("next", Ask::NextLine { at: 4 }),
            ("edit", Ask::Freeform("  tighten  ".into())),
        ] {
            let r = Request::new(draft, ask).unwrap();
            let p = r.prompt();
            input += &json!([action, draft]).to_string();
            input.push('\n');
            expected.push(json!([p.system, p.user, r.fake_answer()]));
        }
    }
    let bad = run(input, expected);
    println!("16 quick action prompts and canned answers, {bad} mismatches");
    assert_eq!(bad, 0);
    let mut input = String::new();
    let mut expected = vec![];
    let fields = json!([
        null,
        false,
        true,
        "Comic Sans",
        ["junk"],
        123.6,
        -2000,
        9876,
        "Georgia",
        "sepia",
        "dark",
        "comfortable",
        "paged",
        "#fff",
        "custom",
        "Charter"
    ]);
    for i in 0..512 {
        let field = |n: usize| &fields[((i * 17 + n * 11) ^ (i >> (n % 8))) % 16];
        let raw = json!({"provider":"Gemini","models":{"Gemini":"g"},"appearance":{"mode":field(1),"text_size":field(2),"line_spacing":field(3),"markdown":field(4),"maths":field(5),"face":field(6),"page_width":field(7),"custom":{"text":field(8)}},"reading":{"synced":field(9),"pages":field(10),"density":field(11),"look":{"mode":field(12)}}});
        let s: Settings = serde_json::from_value(raw.clone()).unwrap();
        input += &json!(["settings", raw.to_string()]).to_string();
        input.push('\n');
        expected.push(json!(serde_json::to_string_pretty(&s).unwrap()));
    }
    let bad = run(input, expected);
    println!("512 settings decodes and re-encodes, {bad} mismatches");
    assert_eq!(bad, 0);
}
