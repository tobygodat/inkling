use std::collections::HashMap;

use super::*;
use crate::narration::{Phrase, Span, phrases, with_pronunciations};
use proptest::prelude::*;

fn run(text: &str, before: &str, after: &str, cast: bool) -> Vec<Directed> {
    direct(text, before, after, phrases(text), cast)
}

fn summary(items: &[Directed]) -> Vec<(&str, Option<&str>)> {
    items
        .iter()
        .map(|d| (d.phrase.spoken.as_str(), d.speaker.as_deref()))
        .collect()
}

fn assert_spans_valid(text: &str, items: &[Directed]) {
    let source_u16: Vec<u16> = text.encode_utf16().collect();
    let mut cursor = 0;
    for item in items {
        assert!(
            (0.92..=1.06).contains(&item.pace) && item.pace.is_finite(),
            "pace out of bounds: {:?}",
            item
        );
        assert!(
            (-2.0..=2.0).contains(&item.gain_db) && item.gain_db.is_finite(),
            "gain_db out of bounds: {:?}",
            item
        );
        assert!(item.pause_ms > 0, "pause_ms must be positive: {:?}", item);
        let spoken_u16: Vec<u16> = item.phrase.spoken.encode_utf16().collect();
        let mut offset = 0;
        for span in &item.phrase.spans {
            assert!(
                span.source.start >= cursor && !span.source.is_empty(),
                "bad source span {:?} after cursor {cursor} in {:?}",
                span.source,
                item
            );
            assert!(
                span.spoken.start >= offset && !span.spoken.is_empty(),
                "bad spoken span {:?} after offset {offset} in {:?}",
                span.spoken,
                item
            );
            assert!(span.source.end <= source_u16.len());
            assert!(span.spoken.end <= spoken_u16.len());
            assert!(String::from_utf16(&source_u16[span.source.clone()]).is_ok());
            assert!(String::from_utf16(&spoken_u16[span.spoken.clone()]).is_ok());
            cursor = span.source.end;
            offset = span.spoken.end;
        }
        if !item.phrase.spans.is_empty() {
            assert_eq!(
                offset,
                spoken_u16.len(),
                "rebased spans must reach end of spoken string in {:?}",
                item
            );
        }
    }
}

/// Replace one exact word token in `phrases` to simulate a pronunciation lexicon rewrite.
fn rewrite_word(mut input: Vec<Phrase>, target: &str, replacement: &str) -> Vec<Phrase> {
    for phrase in &mut input {
        let mut new_spoken = String::new();
        let mut new_spans = Vec::new();
        let old_u16: Vec<u16> = phrase.spoken.encode_utf16().collect();
        let mut at = 0usize;
        for span in &phrase.spans {
            if !new_spoken.is_empty() {
                new_spoken.push(' ');
                at += 1;
            }
            let raw = String::from_utf16(&old_u16[span.spoken.clone()]).unwrap();
            let replaced = raw.replace(target, replacement);
            let start = at;
            new_spoken.push_str(&replaced);
            at += replaced.encode_utf16().count();
            new_spans.push(Span {
                source: span.source.clone(),
                spoken: start..at,
            });
        }
        phrase.spoken = new_spoken;
        phrase.spans = new_spans;
    }
    input
}

#[test]
fn cast_off_never_splits_or_assigns_speakers_but_directs_delivery() {
    let text = "“Hold still,” Elena whispered, “or the glass will crack.”";
    let items = run(text, "", "", false);
    assert_eq!(items.len(), 1, "cast=false should keep continuous phrasing");
    assert_eq!(items[0].speaker, None);
    assert_eq!(items[0].phrase.spoken, text);
    assert!(
        items[0].pace < 0.99 && items[0].gain_db < -0.5,
        "whispered line should still soften delivery with cast off: {:?}",
        items[0]
    );
    assert_spans_valid(text, &items);
}

#[test]
fn cast_on_splits_post_quote_tags_standard_and_inverted() {
    let text = "“Leave now,” Elena said.";
    let items = run(text, "", "", true);
    assert_eq!(
        summary(&items),
        [("“Leave now,”", Some("Elena")), ("Elena said.", None)]
    );
    assert!(
        (90..=170).contains(&items[0].pause_ms),
        "expected ~130ms dialogue tag pause, got {}",
        items[0].pause_ms
    );
    assert!(
        (460..=620).contains(&items[1].pause_ms),
        "expected ~530ms paragraph pause, got {}",
        items[1].pause_ms
    );
    assert_spans_valid(text, &items);

    let inv = "“Why?” asked Dr. J. R. Bell.";
    let inv_items = run(inv, "", "", true);
    assert_eq!(
        summary(&inv_items),
        [
            ("“Why?”", Some("Dr. J. R. Bell")),
            ("asked Doctor J. R. Bell.", None)
        ]
    );
    assert_spans_valid(inv, &inv_items);
}

#[test]
fn cast_on_handles_pre_quote_tags_and_addressees() {
    let text = "Elena turned to Marcus and whispered, “Stay by the lantern.”";
    let items = run(text, "", "", true);
    assert_eq!(
        summary(&items),
        [
            ("Elena turned to Marcus and whispered,", None),
            ("“Stay by the lantern.”", Some("Elena")),
        ]
    );
    assert!((90..=170).contains(&items[0].pause_ms));
    assert_spans_valid(text, &items);

    let told = "“Keep moving,” Elena told Marcus.";
    let told_items = run(told, "", "", true);
    assert_eq!(
        summary(&told_items),
        [
            ("“Keep moving,”", Some("Elena")),
            ("Elena told Marcus.", None)
        ]
    );

    let to_obj = "“Keep moving,” said Elena to Marcus.";
    let to_items = run(to_obj, "", "", true);
    assert_eq!(
        summary(&to_items),
        [
            ("“Keep moving,”", Some("Elena")),
            ("said Elena to Marcus.", None)
        ]
    );

    let lead_adv = "Then Elena replied: “Never again.”";
    let adv_items = run(lead_adv, "", "", true);
    assert_eq!(
        summary(&adv_items),
        [
            ("Then Elena replied:", None),
            ("“Never again.”", Some("Elena")),
        ]
    );

    let heard = "Marcus heard Elena whisper, “Don't look down.”";
    let heard_items = run(heard, "", "", true);
    assert_eq!(
        summary(&heard_items),
        [
            ("Marcus heard Elena whisper,", None),
            ("“Don't look down.”", Some("Elena")),
        ]
    );
}

#[test]
fn interrupted_dialogue_and_em_dash_splits() {
    let text = "“Listen,” Elena whispered, “someone is on the stairs.”";
    let items = run(text, "", "", true);
    assert_eq!(
        summary(&items),
        [
            ("“Listen,”", Some("Elena")),
            ("Elena whispered,", None),
            ("“someone is on the stairs.”", Some("Elena")),
        ]
    );
    assert!((90..=170).contains(&items[0].pause_ms));
    assert!((90..=170).contains(&items[1].pause_ms));
    assert_spans_valid(text, &items);

    let dash = "“We should”—Elena gasped—“turn back now.”";
    let dash_items = run(dash, "", "", true);
    assert_eq!(
        dash_items.len(),
        3,
        "expected 3 split segments: {:?}",
        dash_items
    );
    assert_eq!(dash_items[0].speaker.as_deref(), Some("Elena"));
    assert_eq!(dash_items[1].speaker, None);
    assert_eq!(dash_items[2].speaker.as_deref(), Some("Elena"));
    assert_spans_valid(dash, &dash_items);

    // An interruption is often printed without spaces. Both boundaries
    // must work for the dictionary without turning a hyphen into a break.
    let dash = "“Wait—Caoimhe!”—Aoife cried—“Caoimhe—stop!”";
    let readings = [
        ("Caoimhe".into(), "Keeva".into()),
        ("Aoife".into(), "Eefa".into()),
    ]
    .into();
    let parts = direct(dash, "", "", with_pronunciations(dash, &readings), true);
    let spoken = parts
        .iter()
        .map(|piece| piece.phrase.spoken.as_str())
        .collect::<String>()
        .replace(' ', "");
    assert_eq!(spoken, "“Wait—Keeva!”—Eefacried—“Keeva—stop!”");
    assert_eq!(parts.len(), 3);
    assert_eq!(parts[0].speaker.as_deref(), Some("Aoife"));
    assert_eq!(parts[1].speaker, None);
    assert_eq!(parts[2].speaker.as_deref(), Some("Aoife"));
    assert_spans_valid(dash, &parts);

    let same_turn = "“Wait,” Elena said. “Don't forget your coat.”";
    let turn_items = run(same_turn, "", "", true);
    assert_eq!(
        summary(&turn_items),
        [
            ("“Wait,”", Some("Elena")),
            ("Elena said.", None),
            ("“Don't forget your coat.”", Some("Elena")),
        ]
    );
    assert_spans_valid(same_turn, &turn_items);
}

#[test]
fn multi_sentence_and_multi_paragraph_quotes() {
    let multi = "“Lock the cellar. Check the latch twice.” Elena warned.";
    let items = run(multi, "", "", true);
    assert_eq!(
        summary(&items),
        [
            ("“Lock the cellar.", Some("Elena")),
            ("Check the latch twice.”", Some("Elena")),
            ("Elena warned.", None),
        ]
    );
    assert!((90..=170).contains(&items[1].pause_ms));
    assert_spans_valid(multi, &items);

    // Multi-paragraph quote continuing from `before`
    let before = "Elena began, “First we cross the ridge before sunrise.\n\n";
    let text = "“Then we follow the dry creek all the way home.”";
    let cont = run(text, before, "", true);
    assert_eq!(
        summary(&cont),
        [(
            "“Then we follow the dry creek all the way home.”",
            Some("Elena")
        )]
    );

    // Multi-paragraph quote attributed at the end in `after`
    let p1 = "“First we cross the ridge before sunrise.";
    let after = "\n\n“Then we follow the creek,” Elena explained.";
    let lookahead = run(p1, "", after, true);
    assert_eq!(
        summary(&lookahead),
        [("“First we cross the ridge before sunrise.", Some("Elena"))]
    );

    // Pre-quote colon at end of `before`
    let intro = "Dr. Vance lowered his notebook and said:\n\n";
    let reply = "“The ledger does not lie.”";
    let colon_items = run(reply, intro, "", true);
    assert_eq!(
        summary(&colon_items),
        [("“The ledger does not lie.”", Some("Dr. Vance"))]
    );
}

#[test]
fn nested_and_british_quotes_preserve_outer_speaker_and_reject_ambiguous() {
    let nested = "“He told me, ‘Don’t look back,’ before he vanished,” Elena murmured.";
    let items = run(nested, "", "", true);
    assert_eq!(
        summary(&items),
        [
            (
                "“He told me, ‘Don’t look back,’ before he vanished,”",
                Some("Elena")
            ),
            ("Elena murmured.", None),
        ]
    );
    assert_spans_valid(nested, &items);

    let british = "‘Come inside before the rain starts,’ Renée called.";
    let br_items = run(british, "", "", true);
    assert_eq!(
        summary(&br_items),
        [
            ("‘Come inside before the rain starts,’", Some("Renée")),
            ("Renée called.", None),
        ]
    );
    assert_spans_valid(british, &br_items);

    // Ambiguous broken nested straight double quotes stay narrator
    let broken = "Elena said \"he shouted \"run\" right then\" loudly.";
    let broken_items = run(broken, "", "", true);
    assert!(broken_items.iter().all(|d| d.speaker.is_none()));
    assert_spans_valid(broken, &broken_items);
}

#[test]
fn conservative_rejection_avoids_random_nouns_and_guessing() {
    let cases = [
        "“Stop!” Everyone shouted.",
        "“Stop!” Someone called from the stairs.",
        "“Stop!” the Guard cried.",
        "“Stop!” Marcus's brother replied.",
        "“Stop!” Elena and Marcus shouted together.",
        "Elena never said, “Stop.”",
        "Elena called it a “miracle” in her diary.",
        "Elena read “Great Expectations” on the train.",
        "The New York Times reported, “Markets fell.”",
        "The Sign read: “Keep Out.”",
        "Marcus entered the room. “You're late.”",
        "“Why?” she asked.",
        "Elena and Claire looked up. “Why?” she asked.",
        "Marcus shook his head. “Why?” she asked.",
        "At length, tired of her book, she said, “How pleasant.”",
        "Anxious and uneasy, the wait had tried her patience. “Enough,” said she.",
        "Finn looked at her watch. “The tide is out,” she said.",
        "He glanced at Mr. Bell. “Come here,” he said.",
        "“Yes,” told Marcus.",
        "“Wait,” Elena said. Marcus frowned. “Too late.”",
    ];
    for text in cases {
        let items = run(text, "", "", true);
        if text == "“Wait,” Elena said. Marcus frowned. “Too late.”" {
            // Only the first quote is explicitly attributed; the second must stay narrator.
            assert_eq!(items[0].speaker.as_deref(), Some("Elena"), "case: {text}");
            assert_eq!(items.last().unwrap().speaker, None, "case: {text}");
        } else {
            assert!(
                items.iter().all(|d| d.speaker.is_none()),
                "expected narrator-only for `{text}`, got {:?}",
                items
            );
        }
        assert_spans_valid(text, &items);
    }

    // Explicitly self-bound pronoun in same paragraph with sole character IS safe
    let bound = "Elena shook her head. “Not tonight,” she whispered.";
    let bound_items = run(bound, "", "", true);
    assert_eq!(
        summary(&bound_items),
        [
            ("Elena shook her head.", None),
            ("“Not tonight,”", Some("Elena")),
            ("she whispered.", None),
        ]
    );
    assert_spans_valid(bound, &bound_items);
}

#[test]
fn scene_breaks_reset_context_and_extend_pause() {
    // Context must NOT leak across a scene break
    let before = "Elena began, “First we cross the ridge.\n\n* * *\n\n";
    let text = "“Who goes there?” she asked.";
    let items = run(text, before, "", true);
    assert!(items.iter().all(|d| d.speaker.is_none()));

    // Scene break in `after` lengthens trailing pause well beyond paragraph pause
    let normal = run(
        "The lantern flickered out.",
        "",
        "\n\nThe stairs creaked.",
        false,
    );
    let scene_after = run(
        "The lantern flickered out.",
        "",
        "\n\n* * *\n\nMorning broke.",
        false,
    );
    let triple_nl = run(
        "The lantern flickered out.",
        "",
        "\n\n\nMorning broke.",
        false,
    );
    assert!(
        (460..=620).contains(&normal[0].pause_ms),
        "normal paragraph pause: {}",
        normal[0].pause_ms
    );
    assert!(
        scene_after[0].pause_ms >= 800 && scene_after[0].pause_ms > normal[0].pause_ms + 250,
        "scene break pause should be much longer than paragraph pause: {} vs {}",
        scene_after[0].pause_ms,
        normal[0].pause_ms
    );
    assert!(triple_nl[0].pause_ms >= 800);

    // Internal scene break inside `text`
    let combined = "The lantern went out.\n*\u{2003}*\u{2003}*\nMorning broke.";
    let comb_items = run(combined, "", "", false);
    assert_eq!(comb_items.len(), 2);
    assert!(comb_items[0].pause_ms >= 800);
    assert_spans_valid(combined, &comb_items);
}

#[test]
fn preserves_pronunciation_corrections_original_spelling_and_rebased_spans() {
    let text = "“Pay $5 to 🌊 Café,” Siobhan whispered.";
    let normalized = rewrite_word(phrases(text), "Siobhan", "Shih-vawn");
    let items = direct(text, "", "", normalized, true);
    assert_eq!(
        summary(&items),
        [
            ("“Pay five dollars to 🌊 Café,”", Some("Siobhan")),
            ("Shih-vawn whispered.", None),
        ]
    );
    assert_spans_valid(text, &items);

    // Verify exact source -> spoken mapping after rebase
    let src_u16: Vec<u16> = text.encode_utf16().collect();
    let tag_u16: Vec<u16> = items[1].phrase.spoken.encode_utf16().collect();
    let first_tag_span = &items[1].phrase.spans[0];
    assert_eq!(
        String::from_utf16(&src_u16[first_tag_span.source.clone()]).unwrap(),
        "Siobhan"
    );
    assert_eq!(
        String::from_utf16(&tag_u16[first_tag_span.spoken.clone()]).unwrap(),
        "Shih-vawn"
    );
    assert_eq!(first_tag_span.spoken.start, 0);

    // Multi-word lexicon replacement via `with_pronunciations`
    let multi_text = "“Leave the lamp,” Elena Vance murmured.";
    let mut corrections = HashMap::new();
    corrections.insert("Elena Vance".into(), "Eh-lay-nuh Vahns".into());
    let multi_phrases = with_pronunciations(multi_text, &corrections);
    let multi_items = direct(multi_text, "", "", multi_phrases, true);
    assert_eq!(
        summary(&multi_items),
        [
            ("“Leave the lamp,”", Some("Elena Vance")),
            ("Eh-lay-nuh Vahns murmured.", None),
        ]
    );
    assert_spans_valid(multi_text, &multi_items);
}

#[test]
fn handles_titled_surnames_period_before_pre_tag_and_unattributed_continuity() {
    // Titled/given-name surnames work while standalone nouns/places stay narrator
    for (text, expected) in [
        ("“Check the chart,” Dr. House muttered.", Some("Dr. House")),
        ("“Ring twice,” Elena Bell called.", Some("Elena Bell")),
        ("“Welcome,” Mr. Park replied.", Some("Mr. Park")),
        ("“Stop!” Bell shouted.", None),
        ("“Stop!” Old Man shouted.", None),
        ("Central Park announced, “Gates close at nine.”", None),
        ("Harvard University declared, “Classes begin.”", None),
    ] {
        let items = run(text, "", "", true);
        let speakers: Vec<Option<&str>> = items.iter().map(|d| d.speaker.as_deref()).collect();
        if let Some(name) = expected {
            assert_eq!(speakers[0], Some(name), "case: {text}");
            assert_eq!(speakers[1], None, "case: {text}");
        } else {
            assert!(
                speakers.iter().all(Option::is_none),
                "expected narrator-only for `{text}`, got {:?}",
                items
            );
        }
        assert_spans_valid(text, &items);
    }

    // Period inside quote followed by pre-quote comma tag introduces the NEXT quote only
    let split_turn = "“Not a word.” Elena whispered, “He is right outside.”";
    let items = run(split_turn, "", "", true);
    assert_eq!(
        summary(&items),
        [
            ("“Not a word.”", None),
            ("Elena whispered,", None),
            ("“He is right outside.”", Some("Elena")),
        ]
    );
    assert_spans_valid(split_turn, &items);

    // Unattributed quote + tag stays unsplit even when cast is enabled
    let unattr = "“Why?” she asked.";
    let unattr_items = run(unattr, "", "", true);
    assert_eq!(summary(&unattr_items), [("“Why?” she asked.", None)]);
    assert_spans_valid(unattr, &unattr_items);

    // Mid-paragraph chunk boundary (`after` has no leading newline and starts with post-tag)
    let chunk = "“Keep your voice down,”";
    let after_same_para = " Elena whispered.";
    let chunk_items = run(chunk, "", after_same_para, true);
    assert_eq!(
        summary(&chunk_items),
        [("“Keep your voice down,”", Some("Elena"))]
    );
    assert!((100..=160).contains(&chunk_items[0].pause_ms));
}

#[test]
fn delivery_and_pause_hierarchy_follow_context_deterministically() {
    let neutral = run("The harbor was quiet before noon.", "", "\n\nNext.", false);
    let whisper = run(
        "“Don't make a sound,” Elena whispered.",
        "",
        "\n\nNext.",
        true,
    );
    let shout = run(
        "“Get back right now!” Marcus shouted.",
        "",
        "\n\nNext.",
        true,
    );

    assert!((0.98..=1.02).contains(&neutral[0].pace));
    assert!((-0.3..=0.3).contains(&neutral[0].gain_db));
    assert!(whisper[0].pace < neutral[0].pace && whisper[0].gain_db < neutral[0].gain_db - 0.5);
    assert!(shout[0].pace > neutral[0].pace && shout[0].gain_db > neutral[0].gain_db + 0.5);

    // Pause hierarchy: dialogue tag (~130) < inter-clause (~170) < sentence (~340) < paragraph (~530) < scene (>800)
    let tag_pause = whisper[0].pause_ms;

    let long_clause = format!(
        "{}and finally, {}the end.",
        "far ".repeat(23),
        "another ".repeat(15)
    );
    let clause_items = run(&long_clause, "", "", false);
    assert_eq!(clause_items.len(), 2);
    let clause_pause = clause_items[0].pause_ms;

    let two_sentences = run("The wind shifted. Rain followed.", "", "\n\nNext.", false);
    assert_eq!(two_sentences.len(), 2);
    let sentence_pause = two_sentences[0].pause_ms;
    let paragraph_pause = two_sentences[1].pause_ms;

    let scene_items = run("Rain followed.", "", "\n\n---\n\nLater.", false);
    let scene_pause = scene_items[0].pause_ms;

    assert!(
        tag_pause < clause_pause
            && clause_pause < sentence_pause
            && sentence_pause < paragraph_pause
            && paragraph_pause < scene_pause,
        "pause hierarchy broken: tag={tag_pause}, clause={clause_pause}, sentence={sentence_pause}, para={paragraph_pause}, scene={scene_pause}"
    );
    assert!((100..=160).contains(&tag_pause));
    assert!((145..=210).contains(&clause_pause));
    assert!((290..=390).contains(&sentence_pause));
    assert!((470..=600).contains(&paragraph_pause));
    assert!(scene_pause >= 800);

    // Determinism check
    let a = run(
        "“Run!” Elena shouted, “the bridge is failing!”",
        "",
        "\n\n* * *",
        true,
    );
    let b = run(
        "“Run!” Elena shouted, “the bridge is failing!”",
        "",
        "\n\n* * *",
        true,
    );
    assert_eq!(a.len(), b.len());
    for (x, y) in a.iter().zip(b.iter()) {
        assert_eq!(x.phrase.spoken, y.phrase.spoken);
        assert_eq!(x.speaker, y.speaker);
        assert_eq!(x.pace.to_bits(), y.pace.to_bits());
        assert_eq!(x.gain_db.to_bits(), y.gain_db.to_bits());
        assert_eq!(x.pause_ms, y.pause_ms);
    }
}

proptest! {
    #[test]
    fn preserves_utf16_invariants_and_bounds_for_arbitrary_text(
        tokens in prop::collection::vec(prop_oneof![
            Just("Elena".into()),
            Just("Marcus".into()),
            Just("Dr.".into()),
            Just("Vance".into()),
            Just("said,".into()),
            Just("whispered,".into()),
            Just("shouted!".into()),
            Just("asked?".into()),
            Just("“Hello,”".into()),
            Just("“Wait!”".into()),
            Just("“No…”".into()),
            Just("‘run’".into()),
            Just("\"test\"".into()),
            Just("—".into()),
            Just("🌊".into()),
            Just("$9.25".into()),
            Just("Renée".into()),
            Just("a\u{301}".into()),
            Just("\n".into()),
            Just("\n* * *\n".into()),
            "[A-Za-z]{1,10}[.,!?]?",
        ], 0..40),
        cast in any::<bool>(),
    ) {
        let text = tokens.join(" ");
        let input = phrases(&text);
        let original_span_count: usize = input.iter().map(|p| p.spans.len()).sum();
        let directed = direct(&text, "", "", input, cast);
        assert_spans_valid(&text, &directed);
        if !cast {
            prop_assert!(directed.iter().all(|d| d.speaker.is_none()));
        }
        // Splitting may split an intra-span token into more spans, never lose spans
        let out_span_count: usize = directed.iter().map(|d| d.phrase.spans.len()).sum();
        prop_assert!(out_span_count >= original_span_count);
    }
}

#[test]
fn a_neutral_beat_follows_its_scene_and_leaves_room_for_the_reply() {
    let line = "She turned the key.";
    for cast in [false, true] {
        let still = run(line, "He exhaled and fell silent.\n", "", cast);
        let sudden = run(line, "Something struck the glass.\n", "", cast);
        let neutral = run(line, "", "", cast);
        assert!(still[0].pace < neutral[0].pace && still[0].gain_db < neutral[0].gain_db);
        assert!(sudden[0].pace > neutral[0].pace && sudden[0].gain_db > neutral[0].gain_db);
        let reset = run(line, "Something struck the glass.\n* * *\n", "", cast);
        assert_eq!(reset[0].pace, neutral[0].pace);
        let dialogue = "“Where to?” said Jules.";
        let reply = run(dialogue, "", "\n“Home,” said Nina.", cast);
        let description = run(dialogue, "", "\nThe street was winding and narrow.", cast);
        assert!(reply.last().unwrap().pause_ms + 80 < description.last().unwrap().pause_ms);
        let action = run(
            line,
            "",
            "\nThe wheels screeched and the cart crashed.",
            cast,
        );
        assert!(action[0].pause_ms < neutral[0].pause_ms);
    }
}

proptest! {
    #[test]
    fn unicode_dialogue_does_not_drop_or_fabricate_text(
        text in ".{0,90}", before in ".{0,20}", after in ".{0,20}"
    ) {
        let input = phrases(&text);
        let normalized = |s: &str| s.chars().filter(|c| !c.is_whitespace()).collect::<String>();
        let expected = input.iter().map(|p| normalized(&p.spoken)).collect::<String>();
        let result = direct(&text, &before, &after, input, true);
        assert_spans_valid(&text, &result);
        prop_assert_eq!(result.iter().map(|d| normalized(&d.phrase.spoken)).collect::<String>(), expected);
    }
}
