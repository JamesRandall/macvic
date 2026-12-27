//! BASIC V2's programs: listing them, and making them from text.
//!
//! In text, keywords are in capitals and what's typed without SHIFT is in small letters, so a capital in quotes is
//! a shifted letter. A program with no small letters at all is taken to be as the screen shows it. Colours, cursor
//! movements and graphics are named in curly brackets, as in {clr}, {5 down} and {$a6}.

use crate::keys;

/// Where a program goes, which depends on the extra memory: with none, with 3K, and with 8K or more.
pub const STARTS: [u16; 3] = [0x1001, 0x0401, 0x1201];
/// Where it goes with these blocks of extra memory, and where the screen does.
pub fn places(blocks: u8) -> (u16, u16) {
    match blocks & 3 {
        0 => (STARTS[0], 0x1E00),
        1 => (STARTS[1], 0x1E00),
        _ => (STARTS[2], 0x1000),
    }
}
/// Where BASIC keeps its places: the program, its variables, its arrays, and what's free after them.
pub const START: u16 = 0x2B;
pub const VARIABLES: u16 = 0x2D;
pub const ARRAYS: u16 = 0x2F;
pub const FREE: u16 = 0x31;
/// The line it's running, with 255 for its high byte if it's none.
pub const CURRENT: u16 = 0x39;
/// Where in the program it is.
pub const TEXT: u16 = 0x7A;
/// What it goes through before each statement.
pub const STATEMENT: u16 = 0x0308;

const WORDS: [&str; 76] = [
    "END", "FOR", "NEXT", "DATA", "INPUT#", "INPUT", "DIM", "READ", "LET", "GOTO", "RUN", "IF", "RESTORE", "GOSUB", "RETURN", "REM",
    "STOP", "ON", "WAIT", "LOAD", "SAVE", "VERIFY", "DEF", "POKE", "PRINT#", "PRINT", "CONT", "LIST", "CLR", "CMD", "SYS", "OPEN",
    "CLOSE", "GET", "NEW", "TAB(", "TO", "FN", "SPC(", "THEN", "NOT", "STEP", "+", "-", "*", "/", "^", "AND",
    "OR", ">", "=", "<", "SGN", "INT", "ABS", "USR", "FRE", "POS", "SQR", "RND", "LOG", "EXP", "COS", "SIN",
    "TAN", "ATN", "PEEK", "LEN", "STR$", "VAL", "ASC", "CHR$", "LEFT$", "RIGHT$", "MID$", "GO",
];
const DATA: u8 = 0x83;
const REM: u8 = 0x8F;
const PRINT: u8 = 0x99;

/// Printed characters that do things.
const NAMES: [(&str, u8); 48] = [
    ("clr", 0x93), ("home", 0x13), ("down", 0x11), ("up", 0x91), ("right", 0x1D), ("left", 0x9D), ("rvon", 0x12), ("rvof", 0x92), ("inst", 0x94), ("del", 0x14),
    ("blk", 0x90), ("wht", 0x05), ("red", 0x1C), ("cyn", 0x9F), ("pur", 0x9C), ("grn", 0x1E), ("blu", 0x1F), ("yel", 0x9E),
    ("orng", 0x81), ("brn", 0x95), ("lred", 0x96), ("gry1", 0x97), ("gry2", 0x98), ("lgrn", 0x99), ("lblu", 0x9A), ("gry3", 0x9B),
    ("f1", 0x85), ("f3", 0x86), ("f5", 0x87), ("f7", 0x88), ("f2", 0x89), ("f4", 0x8A), ("f6", 0x8B), ("f8", 0x8C), ("swlc", 0x0E), ("swuc", 0x8E), ("return", 0x0D),
    ("rght", 0x1D), ("clear", 0x93), ("black", 0x90), ("white", 0x05), ("cyan", 0x9F), ("purple", 0x9C), ("green", 0x1E), ("blue", 0x1F), ("yellow", 0x9E), ("rvs on", 0x12), ("rvs off", 0x92),
];

/// A 5 byte number.
pub fn real(b: &[u8]) -> f64 {
    if b[0] == 0 {
        return 0.0;
    }
    let m = u32::from_be_bytes([b[1], b[2], b[3], b[4]]);
    let v = (m | 0x8000_0000) as f64 / 4294967296.0 * 2f64.powi(b[0] as i32 - 128);
    if m & 0x8000_0000 != 0 { -v } else { v }
}

/// As PRINT shows them: nine figures.
pub fn show(v: f64) -> String {
    if v == 0.0 {
        return "0".into();
    }
    let e = v.abs().log10().floor() as i32;
    if (-2..9).contains(&e) {
        let s = format!("{:.*}", (8 - e).max(0) as usize, v);
        let s = if s.contains('.') { s.trim_end_matches('0').trim_end_matches('.').to_string() } else { s };
        return s.replacen("0.", ".", (v.abs() < 1.0) as usize);
    }
    let s = format!("{v:.8E}");
    let (m, x) = s.split_once('E').unwrap();
    let x: i32 = x.parse().unwrap();
    format!("{}E{}{:02}", if m.contains('.') { m.trim_end_matches('0').trim_end_matches('.') } else { m }, if x < 0 { '-' } else { '+' }, x.abs())
}

pub struct Variable {
    pub name: String,
    pub value: String,
    /// Where its value is.
    pub address: u16,
    pub kind: &'static str,
}

pub fn variables(ram: &[u8]) -> Vec<Variable> {
    let byte = |a: usize| ram[a & 0xFFFF];
    let word = |a: usize| u16::from_le_bytes([byte(a), byte(a + 1)]) as usize;
    let mut out = vec![];
    let value = |kind: &str, at: usize| match kind {
        "Integer" => i16::from_be_bytes([byte(at), byte(at + 1)]).to_string(),
        "String" => format!("\"{}\"", (0..byte(at) as usize).map(|i| quoted(byte(word(at + 1) + i), true)).collect::<String>()),
        _ => show(real(&[0, 1, 2, 3, 4].map(|i| byte(at + i)))),
    };
    for (from, to, array) in [(VARIABLES, ARRAYS, false), (ARRAYS, FREE, true)] {
        let (mut at, end) = (word(from as usize), word(to as usize));
        while at + 7 <= end && out.len() < 1000 {
            let (a, b) = (byte(at), byte(at + 1));
            let mut name: String = [a, b].iter().map(|c| c & 0x7F).filter(|c| *c > 32).map(|c| c.to_ascii_lowercase() as char).collect();
            let (suffix, kind, size) = match (a & 0x80, b & 0x80) {
                (0, 0) => ("", "Real", 5),
                (0, _) => ("$", "String", 3),
                (_, 0) => ("", "", 5),
                _ => ("%", "Integer", 2),
            };
            name += suffix;
            if array {
                let (length, n) = (word(at + 2), byte(at + 4) as usize);
                let mut d: Vec<String> = (0..n).map(|i| (u16::from_be_bytes([byte(at + 5 + i * 2), byte(at + 6 + i * 2)]) as i32 - 1).to_string()).collect();
                d.reverse();
                let first = at + 5 + n * 2;
                let mut v: Vec<String> = (first..at + length).step_by(size).take(17).map(|k| value(kind, k)).collect();
                if v.len() > 16 {
                    v[16] = "…".into();
                }
                out.push(Variable { name: format!("{name}({})", d.join(",")), value: v.join(", "), address: first as u16, kind: "Array" });
                if length < 7 {
                    break;
                }
                at += length;
            } else {
                // (One kind's a function that's been defined.)
                if !kind.is_empty() {
                    out.push(Variable { name, value: value(kind, at + 2), address: at as u16 + 2, kind });
                }
                at += 7;
            }
        }
    }
    out
}

pub struct Line {
    pub number: u16,
    /// Where it is, from the start of the program.
    pub at: usize,
    pub text: String,
}

/// Each line's number, where it is, and what's in it.
fn lines(d: &[u8]) -> Vec<(u16, usize, &[u8])> {
    let mut out = vec![];
    let mut at = 0;
    // (Each starts with where the next is, but only whether that's 0 matters: it might not be where it was made.)
    while at + 4 < d.len() && d[at + 1] != 0 {
        let Some(n) = d[at + 4..].iter().take(256).position(|b| *b == 0) else { break };
        out.push((u16::from_le_bytes([d[at + 2], d[at + 3]]), at, &d[at + 4..at + 4 + n]));
        at += n + 5;
    }
    out
}

/// A tokenised program's lines.
pub fn list(d: &[u8]) -> Vec<Line> {
    lines(d).into_iter().map(|(number, at, b)| Line { number, at, text: line_text(b) }).collect()
}

/// Whether something loaded at an address is a program in BASIC: its first line has to lead to its second.
pub fn is(at: u16, d: &[u8]) -> bool {
    let Some(b) = d.get(..5) else { return false };
    let n = u16::from_le_bytes([b[0], b[1]]).wrapping_sub(at) as usize;
    (6..=260).contains(&n) && n + 1 < d.len() && d[n - 1] == 0 && at & 0xFF == 1
}
/// Puts right where each line says the next is, after it's been moved.
pub fn relink(d: &mut [u8], start: u16) {
    let places: Vec<(usize, usize)> = lines(d).iter().map(|l| (l.1, l.1 + l.2.len() + 5)).collect();
    for (at, next) in places {
        d[at..at + 2].copy_from_slice(&(start.wrapping_add(next as u16)).to_le_bytes());
    }
}

/// How long it is, with the two noughts at its end.
pub fn length(d: &[u8]) -> usize {
    lines(d).last().map_or(0, |l| l.1 + l.2.len() + 5) + 2
}

pub fn text(d: &[u8]) -> String {
    list(d).iter().map(|l| format!("{} {}\n", l.number, l.text)).collect()
}

/// A character from inside quotes. `letters` if capitals can stand for the shifted ones.
fn quoted(c: u8, letters: bool) -> String {
    match c {
        0x41..=0x5A => (c + 32) as char,
        0xC1..=0xDA if letters => (c - 128) as char,
        0x20..=0x5B | 0x5D => c as char,
        0x5C => '£',
        0x5E => '↑',
        0x5F => '←',
        0xFF => 'π',
        _ => return NAMES.iter().find(|n| n.1 == c).map_or(format!("{{${c:02x}}}"), |n| format!("{{{}}}", n.0)),
    }
    .into()
}

fn line_text(d: &[u8]) -> String {
    let make = |letters: bool| {
        let (mut o, mut quote, mut rem) = (String::new(), false, false);
        for &c in d {
            if c == b'"' {
                quote = !quote;
            }
            match c {
                0x80..=0xCB if !quote && !rem => {
                    o += WORDS[c as usize - 0x80];
                    rem = c == REM;
                }
                _ => o += &quoted(c, letters),
            }
        }
        o
    };
    let o = make(true);
    // (It'd be read back as if it had none.)
    if o.chars().any(|c| c.is_ascii_uppercase()) && !small(&o) { make(false) } else { o }
}

/// Whether there are small letters, not counting names in brackets.
fn small(t: &str) -> bool {
    let mut inside = false;
    t.chars().any(|c| {
        inside = c == '{' || inside && c != '}';
        c.is_ascii_lowercase() && !inside
    })
}

/// What's in brackets.
fn named(n: &str) -> Option<Vec<u8>> {
    let n = n.trim().to_lowercase();
    let one = |n: &str| match n {
        "space" => Some(0x20),
        _ => match n.strip_prefix('$') {
            Some(h) => u8::from_str_radix(h, 16).ok(),
            None => NAMES.iter().find(|x| x.0 == n).map(|x| x.1),
        },
    };
    if let Some(c) = one(&n) {
        return Some(vec![c]);
    }
    let (a, b) = n.split_once(['*', ' '])?;
    let (n, c) = match (a.trim().parse::<usize>(), b.trim().parse::<usize>()) {
        (Ok(n), _) => (n, one(b.trim())?),
        (_, Ok(n)) => (n, one(a.trim())?),
        _ => return None,
    };
    Some(vec![c; n.min(80)])
}

/// Makes a program from text, as if each line were typed, to go at an address.
pub fn tokenise(text: &str, start: u16) -> Result<Vec<u8>, String> {
    let mut lines = std::collections::BTreeMap::new();
    // (A listing’s all one way or the other.)
    let shifted = small(text);
    for (i, l) in text.lines().enumerate() {
        let l = l.trim_start().trim_end_matches('\r');
        if l.trim().is_empty() || l.starts_with('\x1A') {
            continue;
        }
        let digits = l.bytes().take_while(|c| c.is_ascii_digit()).count();
        let n: u32 = l[..digits].parse().map_err(|_| format!("Line {} of the text has no line number.", i + 1))?;
        if n > 63999 {
            return Err(format!("There can’t be a line {n}: they go up to 63999."));
        }
        let body = tokenise_line(l[digits..].trim_start(), shifted).map_err(|e| format!("Line {n}: {e}"))?;
        if body.len() > 250 {
            return Err(format!("Line {n} is too long."));
        }
        // (Typing just a number takes the line out.)
        if body.is_empty() {
            lines.remove(&(n as u16));
        } else {
            lines.insert(n as u16, body);
        }
    }
    let mut out = vec![];
    for (n, b) in lines {
        let next = start as usize + out.len() + b.len() + 5;
        if next > 0x7F00 {
            return Err("That program’s too big.".into());
        }
        out.extend((next as u16).to_le_bytes());
        out.extend(n.to_le_bytes());
        out.extend(b);
        out.push(0);
    }
    out.extend([0, 0]);
    Ok(out)
}

fn tokenise_line(text: &str, shifted: bool) -> Result<Vec<u8>, String> {
    // First what each character is, and then which of them are words.
    let mut s: Vec<u8> = vec![];
    let (mut it, mut quote) = (text.chars(), false);
    while let Some(c) = it.next() {
        match c {
            '{' => {
                let n: String = it.by_ref().take_while(|c| *c != '}').collect();
                s.extend(named(&n).ok_or(format!("there’s no “{{{n}}}”."))?);
                continue;
            }
            '"' | '“' | '”' => {
                quote = !quote;
                s.push(b'"');
                continue;
            }
            _ => {}
        }
        let c = if c.is_ascii_uppercase() && !(quote && shifted) { c.to_ascii_lowercase() } else { c };
        s.push(keys::petscii(if c == '\t' { ' ' } else { c }).ok_or(format!("the Vic has no “{c}”."))?);
    }
    let (mut o, mut i) = (vec![], 0);
    let (mut quote, mut data, mut rem) = (false, false, false);
    while i < s.len() {
        let c = s[i];
        if c == b'"' {
            quote = !quote;
        }
        if c == b':' && !quote {
            data = false;
        }
        if quote || rem || data || c == b' ' || c == 0xFF || c.is_ascii_digit() || matches!(c, b':' | b';' | b'"') {
            o.push(c);
            i += 1;
        } else if c == b'?' {
            o.push(PRINT);
            i += 1;
        } else if let Some(t) = WORDS.iter().position(|w| s[i..].starts_with(w.as_bytes())) {
            let k = t as u8 | 0x80;
            o.push(k);
            i += WORDS[t].len();
            (rem, data) = (k == REM, k == DATA);
        } else {
            o.push(c);
            i += 1;
        }
    }
    Ok(o)
}
