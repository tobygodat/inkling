//! Reporting verbs, tone and modifiers in dialogue tags.

use super::DeliveryTone;

#[derive(Clone, Copy, Debug)]
pub(super) struct VerbInfo {
    pub(super) tone: DeliveryTone,
    pub(super) strict: bool,
    pub(super) invertible: bool,
    pub(super) takes_addressee: bool,
}

pub(super) fn classify_speech_verb(word: &str) -> Option<VerbInfo> {
    let lower = word.to_ascii_lowercase();
    let v = match lower.as_str() {
        // Core neutral strict dialogue verbs
        "say" | "says" | "said" | "saying" | "reply" | "replies" | "replied" | "replying"
        | "respond" | "responds" | "responded" | "add" | "adds" | "added" | "continue"
        | "continues" | "continued" | "explain" | "explains" | "explained" | "state" | "states"
        | "stated" | "declare" | "declares" | "declared" | "announce" | "announces"
        | "announced" | "remark" | "remarks" | "remarked" | "observe" | "observes" | "observed"
        | "note" | "notes" | "noted" | "comment" | "comments" | "commented" | "inquire"
        | "inquires" | "inquired" | "enquire" | "enquires" | "enquired" | "query" | "queries"
        | "queried" | "repeat" | "repeats" | "repeated" | "echo" | "echoes" | "echoed"
        | "clarify" | "clarifies" | "clarified" | "confirm" | "confirms" | "confirmed" | "deny"
        | "denies" | "denied" | "admit" | "admits" | "admitted" | "confess" | "confesses"
        | "confessed" | "agree" | "agrees" | "agreed" | "concede" | "concedes" | "conceded"
        | "insist" | "insists" | "insisted" | "argue" | "argues" | "argued" | "protest"
        | "protests" | "protested" | "object" | "objects" | "objected" | "counter" | "counters"
        | "countered" | "retort" | "retorts" | "retorted" | "interrupt" | "interrupts"
        | "interrupted" | "interject" | "interjects" | "interjected" | "suggest" | "suggests"
        | "suggested" | "offer" | "offers" | "offered" | "propose" | "proposes" | "proposed"
        | "swear" | "swears" | "swore" | "vow" | "vows" | "vowed" | "speak" | "speaks"
        | "spoke" | "recite" | "recites" | "recited" | "intone" | "intones" | "intoned"
        | "chant" | "chants" | "chanted" | "sing" | "sings" | "sang" | "report" | "reports"
        | "reported" | "claim" | "claims" | "claimed" | "maintain" | "maintains" | "maintained"
        | "assert" | "asserts" | "asserted" | "venture" | "ventures" | "ventured" | "wonder"
        | "wonders" | "wondered" | "muse" | "muses" | "mused" | "tease" | "teases" | "teased"
        | "joke" | "jokes" | "joked" | "quip" | "quips" | "quipped" | "grumble" | "grumbles"
        | "grumbled" | "complain" | "complains" | "complained" | "exclaim" | "exclaims"
        | "exclaimed" | "call" | "calls" | "called" | "cry" | "cries" | "cried" | "begin"
        | "begins" | "began" | "finish" | "finishes" | "finished" | "conclude" | "concludes"
        | "concluded" => VerbInfo {
            tone: DeliveryTone::Neutral,
            strict: true,
            invertible: true,
            takes_addressee: false,
        },
        // Addressee-taking strict dialogue verbs (invertible)
        "ask" | "asks" | "asked" | "asking" | "answer" | "answers" | "answered" | "question"
        | "questions" | "questioned" | "correct" | "corrects" | "corrected" | "promise"
        | "promises" | "promised" | "warn" | "warns" | "warned" | "caution" | "cautions"
        | "cautioned" | "advise" | "advises" | "advised" | "urge" | "urges" | "urged"
        | "command" | "commands" | "commanded" | "order" | "orders" | "ordered" | "demand"
        | "demands" | "demanded" | "instruct" | "instructs" | "instructed" => VerbInfo {
            tone: DeliveryTone::Neutral,
            strict: true,
            invertible: true,
            takes_addressee: true,
        },
        // Addressee-taking strict dialogue verbs (NOT invertible: `“Hi,” told Marcus.` is invalid)
        "tell" | "tells" | "told" | "telling" | "inform" | "informs" | "informed" | "assure"
        | "assures" | "assured" | "remind" | "reminds" | "reminded" | "greet" | "greets"
        | "greeted" | "thank" | "thanks" | "thanked" => VerbInfo {
            tone: DeliveryTone::Neutral,
            strict: true,
            invertible: false,
            takes_addressee: true,
        },
        // Whispered / quiet strict dialogue verbs
        "whisper" | "whispers" | "whispered" | "whispering" | "murmur" | "murmurs" | "murmured"
        | "murmuring" | "mutter" | "mutters" | "muttered" | "mumble" | "mumbles" | "mumbled"
        | "breathe" | "breathes" | "breathed" | "hiss" | "hisses" | "hissed" | "purr" | "purrs"
        | "purred" | "coo" | "coos" | "cooed" => VerbInfo {
            tone: DeliveryTone::Whispered,
            strict: true,
            invertible: true,
            takes_addressee: false,
        },
        // Loud / urgent / angry strict dialogue verbs
        "shout" | "shouts" | "shouted" | "shouting" | "yell" | "yells" | "yelled" | "yelling"
        | "scream" | "screams" | "screamed" | "screaming" | "shriek" | "shrieks" | "shrieked"
        | "bellow" | "bellows" | "bellowed" | "roar" | "roars" | "roared" | "boom" | "booms"
        | "boomed" | "thunder" | "thunders" | "thundered" | "bark" | "barks" | "barked"
        | "snap" | "snaps" | "snapped" | "snarl" | "snarls" | "snarled" | "growl" | "growls"
        | "growled" | "holler" | "hollers" | "hollered" | "bawl" | "bawls" | "bawled" => VerbInfo {
            tone: DeliveryTone::Shouted,
            strict: true,
            invertible: true,
            takes_addressee: false,
        },
        // Hesitant / sad / pleading strict dialogue verbs
        "stammer" | "stammers" | "stammered" | "stutter" | "stutters" | "stuttered" | "falter"
        | "falters" | "faltered" | "plead" | "pleads" | "pleaded" | "pled" | "beg" | "begs"
        | "begged" | "wail" | "wailed" | "wails" | "sob" | "sobs" | "sobbed" | "whimper"
        | "whimpers" | "whimpered" | "moan" | "moans" | "moaned" | "groan" | "groans"
        | "groaned" | "drawl" | "drawls" | "drawled" => VerbInfo {
            tone: DeliveryTone::Hesitant,
            strict: true,
            invertible: true,
            takes_addressee: false,
        },
        // Urgent / breathless strict dialogue verbs
        "blurt" | "blurts" | "blurted" | "gasp" | "gasps" | "gasped" | "pant" | "pants"
        | "panted" | "babble" | "babbles" | "babbled" | "chatter" | "chatters" | "chattered"
        | "spit" | "spits" | "spat" => VerbInfo {
            tone: DeliveryTone::Urgent,
            strict: true,
            invertible: true,
            takes_addressee: false,
        },
        // Vocal reaction verbs (allowed directly tagging `,`/`?`/`!`/`—` or pre-quote `,`/`:`)
        "sigh" | "sighs" | "sighed" => VerbInfo {
            tone: DeliveryTone::Solemn,
            strict: false,
            invertible: true,
            takes_addressee: false,
        },
        "laugh" | "laughs" | "laughed" | "chuckle" | "chuckles" | "chuckled" | "giggle"
        | "giggles" | "giggled" | "cheer" | "cheers" | "cheered" => VerbInfo {
            tone: DeliveryTone::Brisk,
            strict: false,
            invertible: true,
            takes_addressee: false,
        },
        "snort" | "snorts" | "snorted" | "scoff" | "scoffs" | "scoffed" | "cough" | "coughs"
        | "coughed" | "wheeze" | "wheezes" | "wheezed" | "sniff" | "sniffs" | "sniffed"
        | "sniffle" | "sniffles" | "sniffled" | "hum" | "hums" | "hummed" | "jeer" | "jeers"
        | "jeered" => VerbInfo {
            tone: DeliveryTone::Neutral,
            strict: false,
            invertible: true,
            takes_addressee: false,
        },
        _ => return None,
    };
    Some(v)
}

pub(super) fn is_phrasal_speech_verb(verb: &str, particle: &str) -> Option<VerbInfo> {
    let v = verb.to_ascii_lowercase();
    let p = particle.to_ascii_lowercase();
    match (v.as_str(), p.as_str()) {
        ("called" | "call" | "calls", "out" | "back")
        | ("cried" | "cry" | "cries", "out")
        | ("spoke" | "speak" | "speaks", "up" | "out")
        | ("piped" | "pipe" | "pipes", "up")
        | ("chimed" | "chime" | "chimes", "in")
        | ("broke" | "break" | "breaks", "in")
        | ("cut" | "cuts", "in")
        | ("went" | "go" | "goes", "on")
        | ("pressed" | "press" | "presses", "on") => Some(VerbInfo {
            tone: DeliveryTone::Neutral,
            strict: true,
            invertible: true,
            takes_addressee: false,
        }),
        ("blurted" | "blurt" | "blurts", "out")
        | ("fired" | "fire" | "fires", "back")
        | ("shot" | "shoot" | "shoots", "back")
        | ("rushed" | "rush" | "rushes", "on") => Some(VerbInfo {
            tone: DeliveryTone::Urgent,
            strict: true,
            invertible: true,
            takes_addressee: false,
        }),
        ("shouted" | "shout" | "shouts", "out" | "back")
        | ("snapped" | "snap" | "snaps", "back")
        | ("yelled" | "yell" | "yells", "out" | "back") => Some(VerbInfo {
            tone: DeliveryTone::Shouted,
            strict: true,
            invertible: true,
            takes_addressee: false,
        }),
        ("whispered" | "whisper" | "whispers", "back") | ("hissed" | "hiss" | "hisses", "back") => {
            Some(VerbInfo {
                tone: DeliveryTone::Whispered,
                strict: true,
                invertible: true,
                takes_addressee: false,
            })
        }
        _ => None,
    }
}

pub(super) fn is_dash_pause_verb(word: &str) -> bool {
    matches!(
        word.to_ascii_lowercase().as_str(),
        "paused" | "hesitated" | "stopped" | "swallowed" | "exhaled" | "inhaled" | "gulped"
    )
}

pub(super) fn is_negation_word(word: &str) -> bool {
    let lower = word.to_ascii_lowercase();
    matches!(
        lower.as_str(),
        "not"
            | "never"
            | "hardly"
            | "barely"
            | "scarcely"
            | "cannot"
            | "can't"
            | "can’t"
            | "didn't"
            | "didn’t"
            | "doesn't"
            | "doesn’t"
            | "don't"
            | "don’t"
            | "won't"
            | "won’t"
            | "wouldn't"
            | "wouldn’t"
            | "couldn't"
            | "couldn’t"
            | "shouldn't"
            | "shouldn’t"
            | "hadn't"
            | "hadn’t"
            | "hasn't"
            | "hasn’t"
            | "wasn't"
            | "wasn’t"
            | "weren't"
            | "weren’t"
    )
}

pub(super) fn is_adverb_modifier(word: &str) -> bool {
    let lower = word.to_ascii_lowercase();
    lower.ends_with("ly")
        || matches!(
            lower.as_str(),
            "then"
                | "now"
                | "again"
                | "back"
                | "out"
                | "up"
                | "on"
                | "aloud"
                | "low"
                | "just"
                | "even"
                | "still"
                | "almost"
                | "once"
                | "twice"
                | "too"
                | "also"
        )
}

pub(super) fn is_preposition(word: &str) -> bool {
    matches!(
        word.to_ascii_lowercase().as_str(),
        "to" | "at"
            | "in"
            | "with"
            | "from"
            | "over"
            | "under"
            | "through"
            | "into"
            | "toward"
            | "towards"
            | "across"
            | "behind"
            | "beside"
            | "against"
            | "beneath"
            | "without"
            | "after"
            | "before"
            | "of"
            | "for"
            | "on"
            | "off"
            | "by"
    )
}

pub(super) fn is_object_pronoun(word: &str) -> bool {
    matches!(
        word.to_ascii_lowercase().as_str(),
        "him" | "her" | "them" | "me" | "us" | "you"
    )
}

pub(super) fn tone_from_tag_text(text: &str) -> DeliveryTone {
    let lower = text.to_ascii_lowercase();
    if lower.contains("in a whisper")
        || lower.contains("under her breath")
        || lower.contains("under his breath")
        || lower.contains("under their breath")
        || lower.contains("in a low voice")
        || lower.contains("barely audible")
        || lower.contains("in a hush")
    {
        return DeliveryTone::Whispered;
    }
    if lower.contains("at the top of") {
        return DeliveryTone::Shouted;
    }
    let mut tone = DeliveryTone::Neutral;
    for raw in lower.split(|c: char| !c.is_alphabetic()) {
        let t = match raw {
            "softly" | "quietly" | "gently" | "faintly" | "hushed" | "tenderly" | "timidly"
            | "shyly" | "meekly" => DeliveryTone::Whispered,
            "loudly" | "fiercely" | "angrily" | "furiously" | "sharply" | "harshly"
            | "vehemently" | "heatedly" | "wildly" | "forcefully" => DeliveryTone::Shouted,
            "urgently" | "frantically" | "desperately" | "breathlessly" | "quickly" | "rapidly"
            | "hurriedly" | "hastily" | "impatiently" => DeliveryTone::Urgent,
            "slowly" | "sadly" | "wearily" | "heavily" | "solemnly" | "gravely" | "mournfully"
            | "wistfully" | "tiredly" | "grimly" | "somberly" | "sombrely" | "hoarsely"
            | "deliberately" => DeliveryTone::Solemn,
            "hesitantly" | "reluctantly" | "uncertainly" | "weakly" | "faint" => {
                DeliveryTone::Hesitant
            }
            "brightly" | "cheerfully" | "briskly" | "eagerly" | "excitedly" | "promptly" => {
                DeliveryTone::Brisk
            }
            _ => DeliveryTone::Neutral,
        };
        tone = tone.combine(t);
    }
    tone
}
