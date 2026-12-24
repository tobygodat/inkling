//! Speak unambiguous English quantities here so both voices read the same words.
//! Leave unfamiliar notation alone. In particular, never guess the order of a slash date.

const SMALL: [&str; 20] = [
    "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
    "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
];
const TENS: [&str; 10] = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"];
const MONTHS: [&str; 12] = [
    "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December",
];

fn cardinal(n: u64) -> String {
    if n < 20 { return SMALL[n as usize].into(); }
    if n < 100 {
        let ten = TENS[(n / 10) as usize];
        return if n.is_multiple_of(10) { ten.into() } else { format!("{ten}-{}", cardinal(n % 10)) };
    }
    let (scale, name) = match n {
        ..1_000 => (100, "hundred"),
        1_000..1_000_000 => (1_000, "thousand"),
        1_000_000..1_000_000_000 => (1_000_000, "million"),
        1_000_000_000..1_000_000_000_000 => (1_000_000_000, "billion"),
        _ => (1_000_000_000_000, "trillion"),
    };
    let mut result = format!("{} {name}", cardinal(n / scale));
    if !n.is_multiple_of(scale) { result.push(' '); result.push_str(&cardinal(n % scale)); }
    result
}

fn ordinal(n: u64) -> String {
    let mut word = cardinal(n);
    for (ending, spoken) in [
        ("one", "first"), ("two", "second"), ("three", "third"), ("five", "fifth"),
        ("eight", "eighth"), ("nine", "ninth"), ("twelve", "twelfth"), ("y", "ieth"),
    ] {
        if let Some(stem) = word.strip_suffix(ending) { return format!("{stem}{spoken}"); }
    }
    word.push_str("th");
    word
}

fn year(n: u64) -> String {
    match n {
        1000..=1999 | 2010..=2099 => {
            let first = cardinal(n / 100);
            match n % 100 {
                0 => format!("{first} hundred"),
                v @ 1..=9 => format!("{first} oh {}", cardinal(v)),
                v => format!("{first} {}", cardinal(v)),
            }
        }
        _ => cardinal(n),
    }
}

pub(super) fn month(s: &str) -> Option<&'static str> {
    MONTHS.into_iter().find(|m| *m == s || &m[..3] == s || *m == "September" && s == "Sept")
}

fn iso_date(s: &str) -> Option<String> {
    let (y, md) = s.split_once('-')?;
    let (m, d) = md.split_once('-')?;
    if y.len() != 4 || m.len() != 2 || d.len() != 2 { return None; }
    let y = digits(y)?;
    let m = digits(m)?;
    let d = digits(d)?;
    let last = match m {
        2 if y.is_multiple_of(400) || y.is_multiple_of(4) && !y.is_multiple_of(100) => 29,
        2 => 28,
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    };
    if y == 0 || !(1..=12).contains(&m) || !(1..=last).contains(&d) { return None; }
    Some(format!("{} {}, {}", MONTHS[m as usize - 1], ordinal(d), year(y)))
}

pub(super) fn meridiem(s: &str) -> Option<&'static str> {
    match s.to_ascii_lowercase().as_str() {
        "a.m" | "am" => Some("A.M"),
        "p.m" | "pm" => Some("P.M"),
        _ => None,
    }
}

fn time(s: &str, next: &str) -> Option<String> {
    let end = s.find(|c: char| c.is_ascii_alphabetic()).unwrap_or(s.len());
    let (clock, suffix) = s.split_at(end);
    let period = meridiem(suffix);
    if !suffix.is_empty() && period.is_none() { return None; }
    let twelve = period.is_some() || meridiem(next).is_some();
    let mut result = if let Some((h, m)) = clock.split_once(':') {
        if h.len() > 2 || m.len() != 2 { return None; }
        let h = digits(h)?;
        let m = digits(m)?;
        if h >= 24 || m >= 60 || twelve && !(1..=12).contains(&h) { return None; }
        match m {
            0 if twelve => cardinal(h),
            0 if h == 0 || h > 12 => format!("{} hundred", cardinal(h)),
            0 => format!("{} o'clock", cardinal(h)),
            1..=9 => format!("{} oh {}", cardinal(h), cardinal(m)),
            _ => format!("{} {}", cardinal(h), cardinal(m)),
        }
    } else {
        let h = digits(clock)?;
        if period.is_none() || !(1..=12).contains(&h) { return None; }
        cardinal(h)
    };
    if let Some(period) = period { result.push(' '); result.push_str(period); }
    Some(result)
}

fn digits(s: &str) -> Option<u64> {
    if !s.as_bytes().iter().all(u8::is_ascii_digit) { return None; }
    s.parse().ok()
}

fn spelled_digits(s: &str) -> Option<String> {
    if s.is_empty() || s.len() > 15 || !s.as_bytes().iter().all(u8::is_ascii_digit) { return None; }
    Some(s.bytes().map(|digit| SMALL[(digit - b'0') as usize]).collect::<Vec<_>>().join(" "))
}

fn integer(s: &str) -> Option<u64> {
    if !s.contains(',') { return digits(s); }
    let mut groups = s.split(',');
    if !(1..=3).contains(&groups.next()?.len()) || groups.any(|group| group.len() != 3) { return None; }
    digits(&s.replace(',', ""))
}

fn quantity(s: &str) -> Option<String> {
    let (digits, decimal) = s.split_once('.').unwrap_or((s, ""));
    let mut spoken = if digits.starts_with('0') && digits.len() > 1 {
        spelled_digits(digits)?
    } else if digits.is_empty() {
        "zero".into()
    } else {
        cardinal(integer(digits)?)
    };
    if !decimal.is_empty() { spoken.push_str(" point "); spoken.push_str(&spelled_digits(decimal)?); }
    Some(spoken)
}

pub(super) fn scaled_price(price: &str, scale: &str) -> bool {
    price.starts_with(['$', '£', '€']) && matches!(scale, "thousand" | "million" | "billion" | "trillion")
}

fn money(s: &str, currency: &str, fraction: &str) -> Option<String> {
    if let Some((amount, scale)) = s.split_once(' ') {
        return Some(format!("{} {scale} {currency}s", quantity(amount)?));
    }
    let (whole, cents) = s.split_once('.').unwrap_or((s, ""));
    let n = if whole.is_empty() { 0 } else { integer(whole)? };
    let c = match cents.len() {
        0 if !whole.is_empty() => 0,
        1 => 10 * digits(cents)?,
        2 => digits(cents)?,
        _ => return None,
    };
    let mut result = String::new();
    if n != 0 || c == 0 {
        result = format!("{} {currency}{}", cardinal(n), if n == 1 { "" } else { "s" });
    }
    if c != 0 {
        if n != 0 { result.push_str(" and "); }
        let unit = match (fraction, c) {
            ("penny", 1) => "penny", ("penny", _) => "pence", (_, 1) => "cent", _ => "cents",
        };
        result.push_str(&format!("{} {unit}", cardinal(c)));
    }
    Some(result)
}

fn chapter_number(mut s: &str) -> Option<String> {
    let mut n = 0;
    for (digit, unit) in [
        ("M", 1000), ("CM", 900), ("D", 500), ("CD", 400), ("C", 100),
        ("XC", 90), ("L", 50), ("XL", 40), ("X", 10), ("IX", 9), ("V", 5), ("IV", 4), ("I", 1),
    ] {
        while let Some(rest) = s.strip_prefix(digit) {
            n += unit;
            s = rest;
        }
    }
    (s.is_empty() && (1..=3999).contains(&n)).then(|| cardinal(n))
}

pub(super) fn number(s: &str, prev: &str, next: &str) -> Option<String> {
    if s.len() <= 15 && matches!(prev, "Chapter" | "CHAPTER" | "Book" | "BOOK" | "Part" | "PART" | "Volume" | "VOLUME")
        && let Some(number) = chapter_number(s) {
        return Some(number);
    }
    if s.len() > 24 || !s.contains(|c: char| c.is_ascii_digit()) { return None; }
    if let Some(unsigned) = s.strip_prefix('+') {
        return Some(format!("plus {}", number(unsigned, prev, next)?));
    }
    if let Some(unsigned) = s.strip_prefix(['-', '−']) {
        return Some(format!("minus {}", number(unsigned, prev, next)?));
    }
    if s.contains('-') { return iso_date(s); }
    if s.contains(':') || s.ends_with(['m', 'M']) { return time(s, next); }
    if let Some(amount) = s.strip_prefix('$') { return money(amount, "dollar", "cent"); }
    if let Some(amount) = s.strip_prefix('€') { return money(amount, "euro", "cent"); }
    if let Some(amount) = s.strip_prefix('£') { return money(amount, "pound", "penny"); }
    if let Some(part) = s.strip_suffix('%') { return Some(format!("{} percent", quantity(part)?)); }
    for ending in ["st", "nd", "rd", "th"] {
        if let Some(raw) = s.strip_suffix(ending) {
            let n = integer(raw)?;
            let expected = match (n % 100, n % 10) {
                (11..=13, _) => "th", (_, 1) => "st", (_, 2) => "nd", (_, 3) => "rd", _ => "th",
            };
            return (expected == ending).then(|| ordinal(n));
        }
    }
    if let Some(n) = digits(s) {
        if (1..=31).contains(&n) && month(prev).is_some() { return Some(ordinal(n)); }
        if s.len() == 4 && (1000..=2099).contains(&n)
            && (next.is_empty() || matches!(prev, "in" | "In" | "from" | "since" | "by" | "until" | "of" | "during") || digits(prev).is_some() || month(prev).is_some()) {
            return Some(year(n));
        }
    }
    quantity(s)
}
