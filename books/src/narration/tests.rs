use super::*;

fn spoken(text: &str) -> Vec<String> {
    phrases(text).into_iter().map(|p| p.spoken).collect()
}

#[test]
fn dialogue_and_initials_keep_their_context() {
    assert_eq!(spoken("“Why?” she asked. “Ask Dr. J. R. Bell.” He smiled."),
               ["“Why?” she asked.", "“Ask Doctor J. R. Bell.”", "He smiled."]);
}

#[test]
fn numbers_are_spoken_in_context() {
    assert_eq!(spoken("At 6:15 a.m., the library was still dark."),
               ["At six fifteen A.M., the library was still dark."]);
    assert_eq!(spoken("At 9:05 a.m. on Jan. 2, 2024, I paid $1,250.50."),
               ["At nine oh five A.M. on January second, twenty twenty-four, I paid one thousand two hundred fifty dollars and fifty cents."]);
}

#[test]
fn skips_clutter_without_losing_words() {
    assert_eq!(spoken("The\u{ad}ory[1, 3–5] and practice.\u{fffc} More at https://example.org/v1.2?q=3. Next."),
               ["Theory and practice.", "More at.", "Next."]);
}

#[test]
fn dates_and_decimals_are_not_sentence_breaks() {
    assert_eq!(spoken("On 2024-02-29 at 4:00pm, sales rose 2.05%. In 1905 they fell."),
               ["On February twenty-ninth, twenty twenty-four at four P.M, sales rose two point zero five percent.", "In nineteen oh five they fell."]);
    assert_eq!(spoken("Dates: 1900-02-29, 02/03/04. Version 1.2.3."),
               ["Dates: 1900-02-29, 02/03/04.", "Version 1.2.3."]);
}

#[test]
fn money_keeps_the_unit_and_scale_of_the_amount() {
    assert_eq!(spoken("Pay £1.01, €0.25 and $1.5 million. Then $2 billion."),
               ["Pay one pound and one penny, twenty-five cents and one point five million dollars.", "Then two billion dollars."]);
    assert_eq!(spoken("Paid $0.05. A −5.2% change."),
               ["Paid five cents.", "A minus five point two percent change."]);
}

#[test]
fn handles_books_headings_lists_and_acronyms() {
    assert_eq!(spoken("Chapter XIV\n1.\tA U.S. senator.\n•\tSee Fig. 2, e.g. the 21st entry."),
               ["Chapter fourteen", "one, A U.S. senator.", "See figure two, for example the twenty-first entry."]);
    assert_eq!(spoken("The A.I. industry. Very large."), ["The A.I. industry.", "Very large."]);
    assert_eq!(spoken("I read [the book] in [1972].\n*\u{2003}*\u{2003}*\nhttps://example.org"),
               ["I read [the book] in [nineteen seventy-two]."]);
}

#[test]
fn mapped_words_survive_transforms_and_control_characters() {
    let text = "🌊 Café\u{2063} paid\u{ad} $9.25\u{2063} today.\u{2028}Again!";
    let source: Vec<_> = text.encode_utf16().collect();
    let phrases = phrases(text);
    assert_eq!(phrases.len(), 2);
    let mut pairs = Vec::new();
    for phrase in phrases {
        let spoken: Vec<_> = phrase.spoken.encode_utf16().collect();
        for span in phrase.spans {
            pairs.push((String::from_utf16(&source[span.source]).unwrap(), String::from_utf16(&spoken[span.spoken]).unwrap()));
        }
    }
    assert_eq!(pairs.iter().map(|(a,b)| (a.as_str(),b.as_str())).collect::<Vec<_>>(), [
        ("🌊","🌊"), ("Café","Café"), ("paid","paid"), ("$9.25","nine dollars and twenty-five cents"), ("today.","today."), ("Again!","Again!"),
    ]);
}

#[test]
fn a_reading_belongs_to_the_whole_printed_term() {
    let text = "🌊 “Ann Lee,” said Ann. “ANN!” Annette re-annexed ANN’s C++ code and SQL.\nAnn. Lee.";
    let readings = [
        ("ann lee", "An Lee"), ("Ann", "Anne"), ("C++", "C plus plus"), ("SQL", "sequel"),
    ].map(|(name, sound)| (name.to_owned(), sound.to_owned())).into();
    let parts = with_pronunciations(text, &readings);
    let heard = parts.iter().map(|p| p.spoken.as_str()).collect::<Vec<_>>().join(" ");
    assert_eq!(heard, "🌊 “An Lee,” said Anne. “Anne!” Annette re-annexed Anne’s C plus plus code and sequel. Anne. Lee.");
    let source = text.encode_utf16().collect::<Vec<_>>();
    let first = &parts[0].spans[1];
    assert_eq!(String::from_utf16(&source[first.source.clone()]).unwrap(), "“Ann Lee,”");
    assert_eq!(String::from_utf16(&parts[0].spoken.encode_utf16().collect::<Vec<_>>()[first.spoken.clone()]).unwrap(), "“An Lee,”");
    let last = parts.last().unwrap().spans.last().unwrap();
    assert_eq!(last.source.end, source.len());

    let technical = [("A.P.I.".into(), "ay pee eye".into()), ("Rust".into(), "Ruhst".into())].into();
    let read = with_pronunciations("Try the A.P.I. first. Rusty writes Rust. https://rust.example", &technical);
    assert_eq!(read[0].spoken, "Try the ay pee eye first.");
    assert_eq!(read[1].spoken, "Rusty writes Ruhst.");

    let text = "Ann-Marie, pages 2—5, Rust-free. https://example.org/one—Rust";
    let read = with_pronunciations(text, &readings);
    assert_eq!(read[0].spoken, phrases(text)[0].spoken);
}

#[test]
fn readings_do_not_recurse_cross_breaks_or_overflow_a_phrase() {
    let readings = [
        ("Caoimhe".into(), "Keeva".into()), ("Keeva".into(), "another name".into()),
        ("New York".into(), "one city".into()), ("broken".into(), "too ".repeat(200)),
        ("omit".into(), " ".into()),
    ].into();
    let text = format!("Caoimhe\u{2063} paid $5. New\nYork. broken omit. {}", "Caoimhe ".repeat(90));
    let parts = with_pronunciations(&text, &readings);
    let heard = parts.iter().map(|p| p.spoken.as_str()).collect::<Vec<_>>().join(" ");
    assert!(heard.starts_with("Keeva paid five dollars. New York. broken omit. "));
    assert_eq!(heard.matches("Keeva").count(), 91);
    assert!(parts.iter().all(|p| cost(&p.spoken) <= LIMIT));
}

#[test]
fn prefers_a_clause_then_words_and_only_then_graphemes() {
    let sentence = format!("{}and finally, {}the end.", "far ".repeat(23), "another ".repeat(15));
    let parts = spoken(&sentence);
    assert_eq!(parts.len(), 2);
    assert!(parts[0].ends_with("finally,"));
    assert_eq!(parts.join(" "), sentence);
    let word = "a\u{301}🌊".repeat(250);
    let parts = spoken(&word);
    assert!(parts.iter().all(|part| part.encode_utf16().count() <= LIMIT && !part.starts_with('\u{301}')));
    assert_eq!(parts.concat(), word);
}

use proptest::prelude::*;

proptest! {
    #[test]
    fn spans_advance_at_character_boundaries_and_utterances_fit(
        words in prop::collection::vec(prop_oneof![
            "[\\p{Letter}\\p{Mark}]{1,20}", "\\$[0-9]{1,9}\\.[0-9]{2}",
            "[0-9]{1,20}", "[-.,!?;()%\\[\\]‘’“”]{1,8}", Just("🌊".into()),
            Just("\u{2063}".into()), Just("\n".into()), Just("Dr.".into()),
        ], 0..65)
    ) {
        let text = words.join(" ");
        let source: Vec<_> = text.encode_utf16().collect();
        let mut cursor = 0;
        for phrase in phrases(&text) {
            let spoken: Vec<_> = phrase.spoken.encode_utf16().collect();
            prop_assert!(spoken.len() <= LIMIT && !phrase.spans.is_empty());
            let mut offset = 0;
            for span in phrase.spans {
                prop_assert!(span.source.start >= cursor && !span.source.is_empty());
                prop_assert!(span.spoken.start >= offset && !span.spoken.is_empty());
                cursor = span.source.end;
                offset = span.spoken.end;
                prop_assert!(String::from_utf16(&source[span.source]).is_ok());
                prop_assert!(String::from_utf16(&spoken[span.spoken]).is_ok());
            }
            prop_assert_eq!(offset, spoken.len());
        }
    }
}
