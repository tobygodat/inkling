//! Names and titles in a reporting clause. Reject ambiguous nouns and organizations.

use super::{PronounFamily, verbs::is_preposition};

#[derive(Clone, Debug)]
pub(super) struct Tok<'a> {
    pub(super) core: &'a str,
    pub(super) start: usize,
    pub(super) end: usize,
    pub(super) trail_punct: &'a str,
}

pub(super) fn is_token_edge_punct(c: char) -> bool {
    matches!(
        c,
        '.' | ','
            | ';'
            | ':'
            | '!'
            | '?'
            | '…'
            | '—'
            | '–'
            | '('
            | ')'
            | '['
            | ']'
            | '“'
            | '”'
            | '‘'
            | '’'
            | '"'
            | '\''
            | '«'
            | '»'
    )
}

pub(super) fn tokenize_slice(s: &str, base: usize) -> Vec<Tok<'_>> {
    let mut out = Vec::new();
    let mut idx = 0usize;
    let bytes = s.as_bytes();
    while idx < bytes.len() {
        // Skip whitespace and bare em/en dashes between words
        let rest = &s[idx..];
        let Some(ch) = rest.chars().next() else { break };
        if ch.is_whitespace() || ch == '\u{2063}' || ch == '\u{ad}' {
            idx += ch.len_utf8();
            continue;
        }
        // Em-dash / en-dash separates adjacent words (e.g. `Wait—Elena`)
        if matches!(ch, '—' | '–') {
            idx += ch.len_utf8();
            continue;
        }
        let start = idx;
        while idx < bytes.len() {
            let Some(c) = s[idx..].chars().next() else {
                break;
            };
            if c.is_whitespace() || matches!(c, '—' | '–') {
                break;
            }
            idx += c.len_utf8();
        }
        let raw = &s[start..idx];
        let lead_trimmed = raw.trim_start_matches(is_token_edge_punct);
        let lead_len = raw.len() - lead_trimmed.len();
        let core_trimmed = lead_trimmed.trim_end_matches(is_token_edge_punct);
        let trail_start = lead_len + core_trimmed.len();
        let mut trail_punct = &raw[trail_start..];
        let mut core = core_trimmed;

        // Keep abbreviation dot on known honorifics (`Dr.`, `Mr.`, etc.) and single-letter initials (`J.`).
        if let Some(rest_trail) = trail_punct.strip_prefix('.') {
            let is_initial = core.chars().count() == 1 && core.starts_with(char::is_uppercase);
            if is_initial || is_dotted_title(core) {
                core = &raw[lead_len..trail_start + 1];
                trail_punct = rest_trail;
            }
        }

        if !core.is_empty() {
            out.push(Tok {
                core,
                start: base + start + lead_len,
                end: base + start + lead_len + core.len(),
                trail_punct,
            });
        }
    }
    out
}

fn is_dotted_title(word: &str) -> bool {
    [
        "Dr", "Mr", "Mrs", "Ms", "Prof", "Rev", "Capt", "Lt", "Gen", "Col", "Sgt", "Maj", "Cmdr",
        "Adm", "Insp", "Det", "St", "Hon", "Pres", "Gov", "Sen", "Rep",
    ]
    .contains(&word)
}

fn is_title_word(word: &str) -> bool {
    let bare = word.strip_suffix('.').unwrap_or(word);
    is_dotted_title(bare)
        || matches!(
            bare,
            // Common honorifics
            "Miss" | "Professor" | "Reverend"
            // Ranks
            | "Captain" | "Lieutenant" | "General" | "Colonel" | "Sergeant" | "Major" | "Commander"
            | "Admiral" | "Inspector" | "Detective"
            // Offices
            | "Officer" | "Judge" | "Justice" | "Mayor" | "President" | "Governor" | "Senator"
            | "Minister" | "Doctor"
            // Titles
            | "Sir" | "Dame" | "Lord" | "Lady" | "King" | "Queen" | "Prince" | "Princess" | "Duke"
            | "Duchess" | "Baron" | "Baroness" | "Count" | "Countess" | "Earl"
            // Forms of address
            | "Master" | "Mistress" | "Madam" | "Madame" | "Monsieur"
            // Family and clergy
            | "Father" | "Mother" | "Sister" | "Brother" | "Uncle" | "Aunt" | "Saint"
        )
}

pub(super) fn title_pronoun_family(word: &str) -> Option<PronounFamily> {
    let bare = word.strip_suffix('.').unwrap_or(word);
    match bare {
        "Mr" | "Sir" | "Lord" | "King" | "Prince" | "Duke" | "Baron" | "Count" | "Earl"
        | "Father" | "Uncle" | "Brother" | "Monsieur" => Some(PronounFamily::He),
        "Mrs" | "Ms" | "Miss" | "Dame" | "Lady" | "Queen" | "Princess" | "Duchess" | "Baroness"
        | "Countess" | "Mother" | "Aunt" | "Sister" | "Madam" | "Madame" | "Mistress" => {
            Some(PronounFamily::She)
        }
        _ => None,
    }
}

fn is_initial_word(word: &str) -> bool {
    let mut chars = word.chars();
    matches!((chars.next(), chars.next(), chars.next()), (Some(c), Some('.'), None) if c.is_uppercase())
}

fn is_surname_particle(word: &str) -> bool {
    [
        "de", "da", "di", "du", "del", "della", "van", "von", "la", "le", "el", "al", "bin", "ibn",
    ]
    .contains(&word)
}

fn is_determiner(word: &str) -> bool {
    [
        "the", "a", "an", "this", "that", "these", "those", "my", "your", "his", "her", "its",
        "our", "their", "some", "any", "every", "each", "no", "another", "other", "one", "two",
        "three", "both", "all", "such", "several", "many", "few",
    ]
    .contains(&word.to_ascii_lowercase().as_str())
}

fn is_possessive_token(word: &str) -> bool {
    word.ends_with("'s")
        || word.ends_with("’s")
        || word.ends_with("'S")
        || word.ends_with("’S")
        || word.ends_with("s'")
        || word.ends_with("s’")
}

fn is_non_name_word(word: &str) -> bool {
    is_structural_stopword(word)
        || is_institution_suffix(word)
        || matches!(
            word.to_ascii_lowercase().as_str(),
            // Conjunctions, prepositions, discourse adverbs
            "slowly" | "quietly" | "softly" | "loudly" | "quickly" | "gently" | "calmly"
            | "sharply" | "coldly" | "warmly" | "dryly" | "flatly" | "weakly" | "fiercely"
            | "angrily" | "sadly" | "happily" | "barely" | "hardly" | "nearly" | "almost"
            | "anyway" | "besides" | "moreover" | "furthermore" | "otherwise" | "afterward"
            | "afterwards" | "inside" | "outside" | "above" | "below" | "behind" | "beneath"
            | "beside" | "between" | "beyond" | "across" | "around" | "through" | "toward"
            | "towards" | "into" | "onto" | "from" | "with" | "without" | "under" | "over" | "down"
            | "up" | "out" | "off" | "away" | "back" | "forward" | "together" | "alone" | "alas"
            | "wait" | "look" | "listen" | "please" | "sorry" | "thanks" | "hello" | "goodbye"
            | "true" | "false"
            // Days, months, seasons, holidays
            | "monday" | "tuesday" | "wednesday" | "thursday" | "friday" | "saturday" | "sunday"
            | "january" | "february" | "march" | "april" | "may" | "june" | "july" | "august"
            | "september" | "october" | "november" | "december" | "spring" | "summer" | "autumn"
            | "fall" | "winter" | "christmas" | "easter" | "thanksgiving" | "halloween"
            // Compass & structural / document / inanimate nouns
            | "north" | "south" | "east" | "west" | "northern" | "southern" | "eastern" | "western"
            | "chapter" | "part" | "book" | "section" | "volume" | "act" | "scene" | "page"
            | "note" | "figure" | "table" | "appendix" | "prologue" | "epilogue" | "preface"
            | "introduction" | "conclusion" | "summary" | "warning" | "notice" | "sign" | "banner"
            | "plaque" | "label" | "letter" | "report" | "message" | "voice" | "voices" | "crowd"
            | "audience" | "chorus" | "echo" | "wind" | "rain" | "storm" | "thunder" | "clock"
            | "bell" | "phone" | "radio" | "screen" | "speaker" | "machine" | "engine" | "ship"
            | "train" | "car" | "room" | "door" | "wall" | "floor" | "window" | "sky" | "sun"
            | "moon" | "earth" | "world" | "history" | "science" | "nature" | "time" | "life"
            | "death" | "fate" | "destiny" | "truth" | "justice" | "freedom" | "peace" | "war"
            | "love" | "fear" | "hope" | "silence" | "darkness" | "light" | "shadow" | "night"
            | "morning" | "evening" | "day" | "year" | "century" | "age" | "era"
            // Generic people / roles when capitalized without proper name
            | "man" | "woman" | "boy" | "girl" | "child" | "kid" | "stranger" | "guard" | "guards"
            | "soldier" | "soldiers" | "officer" | "driver" | "clerk" | "waiter" | "nurse"
            | "teacher" | "student" | "priest" | "lawyer" | "servant" | "maid" | "butler" | "cook"
            | "farmer" | "merchant" | "sailor" | "pilot" | "pirate" | "thief" | "knight" | "wizard"
            | "witch" | "ghost" | "spirit" | "angel" | "demon" | "monster" | "beast" | "creature"
            | "narrator" | "author" | "writer" | "reader" | "editor" | "reporter" | "host"
            | "guest" | "friend" | "enemy" | "neighbor" | "neighbour" | "person" | "people"
            | "folk" | "folks" | "pair" | "couple" | "twin" | "twins" | "group" | "mob" | "team"
            | "crew" | "staff" | "family" | "parent" | "parents" | "husband" | "wife" | "son"
            | "daughter" | "cousin" | "chief" | "boss" | "manager" | "director"
            // Common capitalized title adjectives (`Old Man`, `Central Park`, `United States`)
            | "new" | "old" | "great" | "little" | "big" | "small" | "high" | "low" | "long"
            | "short" | "upper" | "lower" | "central" | "national" | "federal" | "royal"
            | "imperial" | "united" | "public" | "private" | "local" | "global" | "modern"
            | "ancient" | "early" | "late"
        )
}

fn is_structural_stopword(word: &str) -> bool {
    is_preposition(word)
        || matches!(
            word.to_ascii_lowercase().as_str(),
            // Pronouns, determiners and quantifiers
            "i" | "you" | "he" | "she" | "it" | "we" | "they" | "me" | "him" | "her" | "us"
            | "them" | "my" | "your" | "his" | "its" | "our" | "their" | "mine" | "yours" | "ours"
            | "theirs" | "myself" | "yourself" | "himself" | "herself" | "itself" | "ourselves"
            | "themselves" | "the" | "a" | "an" | "this" | "that" | "these" | "those" | "some"
            | "any" | "no" | "every" | "each" | "either" | "neither" | "all" | "both" | "half"
            | "many" | "much" | "more" | "most" | "few" | "several" | "other" | "another" | "such"
            | "what" | "which" | "who" | "whom" | "whose" | "someone" | "somebody" | "anyone"
            | "anybody" | "everyone" | "everybody" | "nobody" | "nothing" | "something"
            | "anything" | "everything" | "none" | "one" | "ones" | "others"
            // Conjunctions, time and discourse
            | "and" | "but" | "or" | "nor" | "for" | "so" | "yet" | "because" | "although"
            | "though" | "unless" | "until" | "since" | "if" | "whether" | "while" | "when"
            | "where" | "why" | "how" | "then" | "now" | "here" | "there" | "still" | "just"
            | "only" | "even" | "ever" | "never" | "always" | "often" | "sometimes" | "already"
            | "again" | "soon" | "later" | "before" | "after" | "first" | "second" | "third"
            | "next" | "last" | "finally" | "suddenly" | "however" | "therefore" | "thus" | "hence"
            | "nevertheless" | "nonetheless" | "meanwhile" | "instead" | "indeed" | "perhaps"
            | "maybe" | "yes" | "well" | "oh" | "ah"
            // Common reporting clauses
            | "said" | "asked" | "replied" | "answered" | "whispered" | "shouted" | "yelled"
            | "screamed" | "cried" | "called" | "murmured" | "muttered" | "laughed" | "sighed"
        )
}

fn is_hard_org_suffix(word: &str) -> bool {
    matches!(
        word.to_ascii_lowercase().as_str(),
        // Publications
        "times" | "press" | "news" | "journal" | "herald" | "tribune" | "gazette" | "magazine"
        | "review" | "chronicle"
        // Schools
        | "university" | "college" | "school" | "academy" | "institute"
        // Companies
        | "company" | "corporation" | "corp" | "inc" | "ltd"
        // Authorities
        | "council" | "senate" | "congress" | "parliament" | "government" | "ministry"
        | "department" | "bureau" | "office" | "agency" | "committee" | "board" | "association"
        | "foundation"
    )
}

fn is_institution_suffix(word: &str) -> bool {
    is_hard_org_suffix(word)
        || matches!(
            word.to_ascii_lowercase().as_str(),
            // Places and buildings
            "post" | "daily" | "weekly" | "museum" | "library" | "hospital" | "hotel" | "station"
            | "airport" | "bank" | "court" | "church" | "cathedral" | "temple" | "house" | "hall"
            | "tower" | "castle" | "palace" | "building" | "theater" | "theatre" | "street"
            | "avenue" | "road" | "lane" | "square" | "park" | "plaza" | "bridge" | "river"
            | "lake" | "sea" | "ocean" | "mountain" | "valley" | "island" | "forest" | "desert"
            | "city" | "town" | "village" | "county" | "state" | "country" | "nation" | "empire"
            | "kingdom" | "republic" | "union" | "league" | "order" | "guild"
            // Groups and services
            | "army" | "navy" | "fleet" | "force" | "police" | "squad" | "club" | "party"
            | "society" | "trust" | "fund" | "system" | "project" | "program" | "network"
            | "television"
        )
}

fn has_capitalized_name_shape(word: &str) -> bool {
    if word.is_empty() || is_possessive_token(word) || word.ends_with('.') {
        return false;
    }
    let mut chars = word.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if !first.is_uppercase() {
        return false;
    }
    if word.chars().any(|c| c.is_ascii_digit()) {
        return false;
    }
    let alpha_count = word.chars().filter(|c| c.is_alphabetic()).count();
    if alpha_count < 2 {
        return false;
    }
    // Reject ALL-CAPS acronyms/headings (`FBI`, `NASA`, `CHAPTER`, `STOP`).
    if word
        .chars()
        .filter(|c| c.is_alphabetic())
        .all(char::is_uppercase)
    {
        return false;
    }
    // Only allow letters, combining marks, hyphens, and apostrophes inside names.
    word.chars()
        .all(|c| c.is_alphabetic() || matches!(c, '-' | '\'' | '’') || is_combining_mark(c))
}

fn is_proper_name_token(word: &str) -> bool {
    has_capitalized_name_shape(word) && !is_non_name_word(word) && !is_title_word(word)
}

fn is_surname_token(word: &str, preceded_by_person_title: bool) -> bool {
    if !has_capitalized_name_shape(word) || is_structural_stopword(word) || is_title_word(word) {
        return false;
    }
    if preceded_by_person_title {
        !is_hard_org_suffix(word)
    } else {
        !is_institution_suffix(word)
    }
}

fn is_combining_mark(c: char) -> bool {
    ('\u{0300}'..='\u{036f}').contains(&c)
}

/// Try to parse a full character name starting at `toks[start]`, returning `(end_exclusive, name_str)`.
pub(super) fn match_name_forward<'a>(
    para: &'a str,
    toks: &[Tok<'a>],
    start: usize,
) -> Option<(usize, &'a str)> {
    if start >= toks.len() {
        return None;
    }
    // Reject if preceded immediately by a determiner or possessive in the same clause.
    if start > 0 {
        let prev = &toks[start - 1];
        if prev.trail_punct.is_empty()
            && (is_determiner(prev.core) || is_possessive_token(prev.core))
        {
            return None;
        }
    }

    let mut i = start;
    let mut saw_proper = false;
    let mut saw_title = false;
    let mut saw_initial = false;
    let mut count = 0usize;

    // Optional leading title (`Dr.`, `Captain`, `Lady`, etc.)
    if is_title_word(toks[i].core) {
        if !toks[i].trail_punct.is_empty() {
            return None;
        }
        saw_title = true;
        i += 1;
        count += 1;
    }

    while i < toks.len() && count < 4 {
        let tok = &toks[i];
        if i > start && !toks[i - 1].trail_punct.is_empty() {
            break;
        }
        if is_initial_word(tok.core) {
            saw_initial = true;
            i += 1;
            count += 1;
            continue;
        }
        if saw_proper && is_surname_particle(tok.core) && i + 1 < toks.len() {
            i += 1;
            count += 1;
            continue;
        }
        let valid_here = if saw_title || saw_initial || saw_proper {
            is_surname_token(tok.core, saw_title)
        } else {
            is_proper_name_token(tok.core)
        };
        if valid_here {
            saw_proper = true;
            i += 1;
            count += 1;
            // Stop if this token carries sentence/clause punctuation after it.
            if !tok.trail_punct.is_empty() {
                break;
            }
            continue;
        }
        break;
    }

    // Trim trailing particles or lone initials if nothing proper followed them.
    while i > start && (is_surname_particle(toks[i - 1].core) || is_initial_word(toks[i - 1].core))
    {
        i -= 1;
    }

    if !saw_proper || i <= start {
        return None;
    }

    // Reject if immediately followed by an institutional suffix (`New York Times`, `Harvard University`).
    if i < toks.len() && toks[i - 1].trail_punct.is_empty() && is_institution_suffix(toks[i].core) {
        return None;
    }

    // Reject if the final token itself is an institutional suffix (unless preceded by a person title like `Dr. House`).
    if (!saw_title && is_institution_suffix(toks[i - 1].core))
        || (saw_title && is_hard_org_suffix(toks[i - 1].core))
    {
        return None;
    }

    // Reject if followed by more capitalized proper words making a 5+ word title.
    if count >= 4
        && i < toks.len()
        && toks[i - 1].trail_punct.is_empty()
        && has_capitalized_name_shape(toks[i].core)
    {
        return None;
    }

    let name_start = toks[start].start;
    let name_end = toks[i - 1].end;
    Some((i, &para[name_start..name_end]))
}

/// Try to parse a full character name ending at `toks[end_inclusive]`, returning `(start_inclusive, name_str)`.
pub(super) fn match_name_backward<'a>(
    para: &'a str,
    toks: &[Tok<'a>],
    end_inclusive: usize,
) -> Option<(usize, &'a str)> {
    if end_inclusive >= toks.len() {
        return None;
    }
    if !has_capitalized_name_shape(toks[end_inclusive].core)
        || is_structural_stopword(toks[end_inclusive].core)
        || is_title_word(toks[end_inclusive].core)
    {
        return None;
    }
    let mut start = end_inclusive;
    let mut count = 1usize;

    while start > 0 && count < 4 {
        let prev = &toks[start - 1];
        if !prev.trail_punct.is_empty() {
            break;
        }
        if is_title_word(prev.core) {
            start -= 1;
            break;
        }
        if is_proper_name_token(prev.core)
            || is_initial_word(prev.core)
            || (start >= 2
                && is_surname_particle(prev.core)
                && is_proper_name_token(toks[start - 2].core))
        {
            start -= 1;
            count += 1;
            continue;
        }
        break;
    }

    // Check determiner/possessive directly before the name.
    if start > 0 {
        let before = &toks[start - 1];
        if before.trail_punct.is_empty()
            && (is_determiner(before.core) || is_possessive_token(before.core))
        {
            return None;
        }
    }

    // Validate with forward matcher to keep institutional & length checks identical.
    let (fwd_end, name) = match_name_forward(para, toks, start)?;
    if fwd_end == end_inclusive + 1 {
        Some((start, name))
    } else {
        None
    }
}
