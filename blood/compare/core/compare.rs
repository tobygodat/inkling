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
