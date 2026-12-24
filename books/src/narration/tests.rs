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
    assert_eq!(spoken("At 9:05 a.m. on Jan. 2, 2024, I paid $1,250.50."),
               ["At nine oh five A M on January second, twenty twenty-four, I paid one thousand two hundred fifty dollars and fifty cents."]);
}

#[test]
fn skips_clutter_without_losing_words() {
    assert_eq!(spoken("The\u{ad}ory[1, 3–5] and practice.\u{fffc} More at https://example.org/v1.2?q=3. Next."),
               ["Theory and practice.", "More at.", "Next."]);
}
