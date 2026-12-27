//! A 6502 assembler, for patches and for whole programs: labels, macros, repeats, conditions, INCLUDE and
//! INCBIN, in the ways ACME, 64tass and ca65 write them. Undocumented instructions too.

use crate::disasm::{self, Mode};
use crate::expr::{self, Scope};
use crate::keys;
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

#[derive(Clone, Debug)]
pub struct Line {
    pub address: u16,
    pub bytes: Vec<u8>,
    pub source: String,
    /// Which of the files, and its line in it.
    pub file: usize,
    pub line: u32,
}

#[derive(Default, Debug)]
pub struct Program {
    pub lines: Vec<Line>,
    pub labels: Vec<(String, u16)>,
    pub files: Vec<String>,
    /// From .RUN, or the first byte.
    pub entry: Option<u16>,
}

fn forms() -> &'static HashMap<&'static str, Vec<(Mode, u8)>> {
    static F: OnceLock<HashMap<&'static str, Vec<(Mode, u8)>>> = OnceLock::new();
    F.get_or_init(|| {
        let mut m: HashMap<&'static str, Vec<(Mode, u8)>> = HashMap::new();
        // (What MOS documented comes first, so it's what gets used.)
        for wanted in [false, true] {
            for op in (0..=255u8).filter(|&o| disasm::undocumented(o) == wanted) {
                let (n, mode) = (disasm::name(op), disasm::mode(op));
                let v = m.entry(n).or_default();
                if !v.iter().any(|f| f.0 == mode) {
                    v.push((mode, op));
                }
            }
        }
        for (other, n) in [("kil", "jam"), ("hlt", "jam"), ("isb", "isc"), ("ins", "isc"), ("dcm", "dcp"), ("lse", "sre"), ("aso", "slo"), ("asr", "alr"), ("axs", "sbx"), ("ane", "xaa"), ("ahx", "sha"), ("axa", "sha"), ("shs", "tas"), ("lar", "las"), ("aax", "sax"), ("sxa", "shx"), ("sya", "shy")] {
            let v = m[n].clone();
            m.insert(other, v);
        }
        m
    })
}

struct Labels<'a> {
    own: &'a HashMap<String, i64>,
    outer: &'a dyn Scope,
    here: u16,
    /// The last main label, for `.local` and `@local` ones.
    parent: &'a str,
    /// Until everything's been seen once, what isn't known yet is taken to be here.
    guess: bool,
}
impl Scope for Labels<'_> {
    fn name(&self, n: &str) -> Option<i64> {
        if n == "*" {
            return Some(self.here as i64);
        }
        let l = n.to_lowercase();
        let local = l.trim_start_matches(['.', '@']);
        if let Some(v) = self.own.get(&format!("{}.{local}", self.parent)).filter(|_| local != l).or_else(|| self.own.get(&l)).or_else(|| self.own.get(local)) {
            return Some(*v);
        }
        self.outer.name(n).or(if self.guess { Some(self.here as i64) } else { None })
    }
    fn read(&self, a: u32, bytes: u32) -> u32 {
        self.outer.read(a, bytes)
    }
}
impl Labels<'_> {
    /// `<` and `>` in front take the low and high bytes of all that follows, as assemblers here do.
    fn value(&self, e: &str) -> Result<i64, String> {
        let e = e.trim();
        match e.strip_prefix('<').or(e.strip_prefix('>')) {
            Some(r) => {
                let v = self.value(r)?;
                Ok(if e.starts_with('<') { v & 0xFF } else { v >> 8 & 0xFF })
            }
            None => expr::eval(e, self),
        }
    }
}

/// Follows quotes: whether a character is outside them.
#[derive(Default)]
struct Quote(Option<char>);
impl Quote {
    fn outside(&mut self, c: char) -> bool {
        match self.0 {
            Some(q) => {
                if q == c {
                    self.0 = None;
                }
                false
            }
            None => {
                if matches!(c, '"' | '\'') {
                    self.0 = Some(c);
                }
                self.0.is_none()
            }
        }
    }
}

/// A line without its comment.
fn strip(l: &str) -> &str {
    let mut q = Quote::default();
    for (i, c) in l.char_indices() {
        if q.outside(c) && (c == ';' || c == '/' && l[i..].starts_with("//")) {
            return &l[..i];
        }
    }
    l
}

/// Splits at commas that aren't in quotes or brackets.
fn split(s: &str) -> Vec<String> {
    let (mut out, mut depth, mut q) = (vec![String::new()], 0, Quote::default());
    for c in s.chars() {
        if q.outside(c) {
            match c {
                '(' | '[' => depth += 1,
                ')' | ']' => depth -= 1,
                ',' if depth == 0 => {
                    out.push(String::new());
                    continue;
                }
                _ => {}
            }
        }
        out.last_mut().unwrap().push(c);
    }
    let out: Vec<String> = out.into_iter().map(|s| s.trim().to_string()).collect();
    if out == [""] { vec![] } else { out }
}

/// Whether brackets go all round it.
fn bracketed(s: &str) -> Option<&str> {
    let inner = s.strip_prefix('(')?.strip_suffix(')')?;
    let mut d = 0;
    for c in inner.chars() {
        d += (c == '(') as i32 - (c == ')') as i32;
        if d < 0 {
            return None;
        }
    }
    Some(inner)
}

fn instruction(name: &str, operands: &[String], here: u16, labels: &Labels, width: u8) -> Result<Vec<u8>, String> {
    use Mode::*;
    let list = forms().get(name).ok_or(format!("There’s no instruction “{name}”."))?;
    let find = |m: Mode| list.iter().find(|f| f.0 == m).map(|f| f.1);
    let cannot = || format!("{} can’t be used that way.", name.to_uppercase());
    let first = operands.first().map_or("", |s| s.as_str());
    let index = operands.get(1).map(|s| s.to_lowercase());
    if operands.len() > 2 {
        return Err(cannot());
    }
    if first.is_empty() || first.eq_ignore_ascii_case("a") && index.is_none() {
        return find(if first.is_empty() { Imp } else { Acc }).or_else(|| find(Acc).filter(|_| first.is_empty())).map(|o| vec![o]).ok_or_else(cannot);
    }
    if let Some(e) = first.strip_prefix('#') {
        let v = labels.value(e)?;
        if !labels.guess && !(-128..256).contains(&(v as i32)) {
            return Err(format!("{} is too big for a byte: use < or > for half of it.", v as i32));
        }
        return find(Imm).filter(|_| index.is_none()).map(|o| vec![o, v as u8]).ok_or_else(cannot);
    }
    // (Where it goes, and the modes for one byte and for two.)
    let (e, short, long) = match (bracketed(first), index.as_deref()) {
        (Some(i), None) => match split(i).as_slice() {
            [e, x] if x.eq_ignore_ascii_case("x") => (e.clone(), Some(IndX), None),
            [e] if find(Ind).is_some() => (e.clone(), None, Some(Ind)),
            _ => (first.into(), Some(Zp), Some(Abs)),
        },
        (Some(i), Some("y")) if find(IndY).is_some() => (i.into(), Some(IndY), None),
        (_, None) => (first.into(), Some(Zp), Some(Abs)),
        (_, Some("x")) => (first.into(), Some(ZpX), Some(AbsX)),
        (_, Some("y")) => (first.into(), Some(ZpY), Some(AbsY)),
        _ => return Err(cannot()),
    };
    let v = labels.value(&e)? as i32;
    if let Some(op) = find(Rel).filter(|_| index.is_none()) {
        let r = v - here as i32 - 2;
        if !labels.guess && !(-128..128).contains(&r) {
            return Err(format!("That’s too far for {}: branch the other way, round a JMP.", name.to_uppercase()));
        }
        return Ok(vec![op, r as u8]);
    }
    if !labels.guess && !(-32768..65536).contains(&v) {
        return Err(format!("{v} is too big."));
    }
    let v = v as u16;
    let (short, long) = (short.and_then(find), long.and_then(find));
    match (short, long) {
        (Some(o), l) if v < 256 && width != 2 || l.is_none() => {
            if v > 255 && !labels.guess {
                return Err(format!("${v:04X} isn’t in page zero."));
            }
            Ok(vec![o, v as u8])
        }
        (_, Some(o)) => Ok(vec![o, v as u8, (v >> 8) as u8]),
        _ => Err(cannot()),
    }
}

#[derive(Clone)]
struct Source {
    text: String,
    file: usize,
    line: u32,
}

/// Brings in INCLUDEs, and finds the files.
fn gather(text: &str, path: Option<&Path>, files: &mut Vec<String>, depth: u32) -> Result<Vec<Source>, String> {
    if depth > 16 {
        return Err("The INCLUDEs go round in circles.".into());
    }
    let file = files.len();
    files.push(path.map(|p| p.to_string_lossy().into_owned()).unwrap_or_default());
    let mut out = vec![];
    for (i, l) in text.lines().enumerate() {
        let s = strip(l).trim();
        let (w, r) = s.split_at(s.find([' ', '\t', '"']).unwrap_or(s.len()));
        if directive(&w.to_lowercase()) == Some("include") {
            let name = r.trim().trim_matches(['"', '\'']);
            let p = beside(path, name);
            let t = std::fs::read(&p).map_err(|e| format!("Line {}: {name} can’t be read: {e}", i + 1))?;
            out.extend(gather(&String::from_utf8_lossy(&t), Some(&p), files, depth + 1)?);
            continue;
        }
        out.push(Source { text: l.into(), file, line: i as u32 + 1 });
    }
    Ok(out)
}
fn beside(path: Option<&Path>, name: &str) -> PathBuf {
    path.and_then(|p| p.parent()).unwrap_or(Path::new("")).join(name.replace('\\', "/"))
}

/// Writes out macros where they're used: `\name` in one is what it was given.
fn expand(source: Vec<Source>) -> Result<Vec<Source>, String> {
    let mut macros: HashMap<String, (Vec<String>, Vec<Source>)> = HashMap::new();
    let mut open: Option<(String, Vec<String>, Vec<Source>)> = None;
    let mut out = vec![];
    let mut count = 0;
    // (What's still to do, last first, since macros can use others.)
    let mut todo: Vec<Source> = source.into_iter().rev().collect();
    while let Some(s) = todo.pop() {
        let t = strip(&s.text).trim().to_string();
        let (w, r) = t.split_at(t.find([' ', '\t', '(']).unwrap_or(t.len()));
        let r = r.trim().trim_end_matches('{').trim();
        let r = bracketed(r).unwrap_or(r);
        match directive(&w.to_lowercase()) {
            Some("macro") if open.is_none() => {
                let words = r.replace(',', " ");
                let mut words = words.split_whitespace().map(|w| w.trim_start_matches(['\\', '.', '~']).to_lowercase());
                open = Some((words.next().ok_or(format!("Line {}: a macro needs a name.", s.line))?, words.collect(), vec![]));
                continue;
            }
            Some("endmacro") => {
                let (n, a, b) = open.take().ok_or(format!("Line {}: there’s no macro to end.", s.line))?;
                macros.insert(n, (a, b));
                continue;
            }
            _ => {}
        }
        if let Some(o) = &mut open {
            o.2.push(s);
            continue;
        }
        let Some((names, body)) = macros.get(w.trim_start_matches(['+', '#', '.']).to_lowercase().as_str()) else {
            out.push(s);
            continue;
        };
        count += 1;
        if count > 20000 {
            return Err(format!("Line {}: that macro never ends.", s.line));
        }
        let given = split(r);
        for b in body.iter().rev() {
            let mut t = b.text.replace('@', &format!("@m{count}_"));
            let mut order: Vec<usize> = (0..names.len()).collect();
            order.sort_by_key(|&i| std::cmp::Reverse(names[i].len()));
            for i in order {
                t = t.replace(&format!("\\{}", names[i]), given.get(i).map_or("", |g| g));
            }
            todo.push(Source { text: t, file: s.file, line: s.line });
        }
    }
    if open.is_some() {
        return Err("There’s a macro that never ends.".into());
    }
    Ok(out)
}

/// A file and all it includes.
pub fn assemble_file(path: &Path, outer: &dyn Scope) -> Result<Program, String> {
    let t = std::fs::read(path).map_err(|e| e.to_string())?;
    build(&String::from_utf8_lossy(&t), Some(path), 0xC000, outer)
}
pub fn assemble(text: &str, at: u16, outer: &dyn Scope) -> Result<Program, String> {
    build(text, None, at, outer)
}

/// One name for each directive, however it's written.
fn directive(w: &str) -> Option<&'static str> {
    let dotted = w.starts_with(['.', '!']);
    let n = w.trim_start_matches(['.', '!']);
    Some(match n {
        "byte" | "db" | "dc.b" => "byte",
        "word" | "dw" | "dc.w" => "word",
        "org" => "org",
        "equ" => "equ",
        "include" => "include",
        "incbin" => "incbin",
        "align" => "align",
        "macro" => "macro",
        "endmacro" | "endm" => "endmacro",
        "text" | "ds" | "ds.b" if !dotted => if n == "text" { "text" } else { "fill" },
        _ if !dotted => return None,
        "byt" | "by" | "08" | "8" => "byte",
        "wo" | "addr" | "16" => "word",
        "text" | "pet" | "asc" | "tx" => "text",
        "scr" | "screen" => "screen",
        "raw" => "raw",
        "shift" => "shift",
        "null" => "null",
        "fill" | "res" | "ds" | "fi" => "fill",
        "source" | "src" | "import" => "include",
        "binary" | "bin" => "incbin",
        "if" => "if",
        "else" => "else",
        "endif" => "endif",
        "repeat" | "rept" => "repeat",
        "endrepeat" | "endr" | "endrep" => "endrepeat",
        "run" | "entry" => "run",
        "basic" => "basic",
        "end" => "end",
        "cpu" | "setcpu" | "to" | "encoding" => "nothing",
        _ => return None,
    })
}

fn build(text: &str, path: Option<&Path>, at: u16, outer: &dyn Scope) -> Result<Program, String> {
    let mut files = vec![];
    let source = expand(gather(text, path, &mut files, 0)?)?;
    let mut labels: HashMap<String, i64> = HashMap::new();
    let mut names: HashMap<String, String> = HashMap::new();
    let mut plain = vec![];
    // Until the labels settle, then once more to be strict.
    let mut settled = false;
    for _ in 0..16 {
        let before = labels.clone();
        one_pass(&source, &files, at, outer, &mut labels, &mut names, &mut plain, true)?;
        settled = before == labels;
        if settled {
            break;
        }
    }
    let mut result = one_pass(&source, &files, at, outer, &mut labels, &mut names, &mut plain, false)?;
    if !settled {
        return Err("The labels won’t settle: something depends on itself.".into());
    }
    result.labels = labels.iter().filter(|l| (0..0x10000).contains(l.1) && !l.0.contains(".m") ).filter_map(|(k, v)| Some((names.get(k)?.clone(), *v as u16))).collect();
    result.labels.sort_by_key(|l| (l.1, l.0.clone()));
    result.files = files;
    Ok(result)
}

/// The bytes of a list of strings and numbers.
fn data(list: &[String], kind: &str, l: &Labels) -> Result<Vec<u8>, String> {
    let mut bytes = vec![];
    for a in list {
        let q = a.chars().next().filter(|c| matches!(c, '"' | '\''));
        match q {
            Some(q) if a.ends_with(q) && a.chars().count() > 1 && (a.chars().count() != 3 || q == '"') && !a[1..a.len() - 1].contains(q) => {
                for c in a[1..a.len() - 1].chars() {
                    bytes.push(match kind {
                        "byte" | "raw" | "shift" => if c == '£' { 0x5C } else { c as u32 as u8 },
                        "screen" => keys::screen_code(keys::petscii(c).ok_or(format!("The Vic has no “{c}”."))?),
                        _ => keys::petscii(c).ok_or(format!("The Vic has no “{c}”."))?,
                    });
                }
            }
            _ => {
                let v = l.value(a)? as i32;
                if !l.guess && !(-128..256).contains(&v) {
                    return Err(format!("{v} is too big for a byte: use < or > for half of it."));
                }
                bytes.push(v as u8);
            }
        }
    }
    match kind {
        "shift" => {
            if let Some(b) = bytes.last_mut() {
                *b |= 0x80;
            }
        }
        "null" => bytes.push(0),
        _ => {}
    }
    Ok(bytes)
}

#[allow(clippy::too_many_arguments)]
fn one_pass(source: &[Source], files: &[String], at: u16, outer: &dyn Scope, labels: &mut HashMap<String, i64>, names: &mut HashMap<String, String>, plain: &mut Vec<(String, u16)>, guess: bool) -> Result<Program, String> {
    let mut p = Program::default();
    let mut here = at;
    let mut parent = String::new();
    let mut seen: std::collections::HashSet<String> = Default::default();
    let mut ifs: Vec<(bool, bool)> = vec![];
    let mut repeats: Vec<(usize, i64)> = vec![];
    // `+` and `-` labels: last time's, and this time's so far.
    let anonymous = std::mem::take(plain);
    let mut i = 0;
    let mut total = 0usize;
    'lines: while i < source.len() {
        let s = &source[i];
        i += 1;
        let place = || {
            let f = Path::new(&files[s.file]).file_name().map(|f| format!("{}, line {}", f.to_string_lossy(), s.line));
            f.unwrap_or(format!("Line {}", s.line))
        };
        let fail = |e: String| format!("{}: {e}", place());
        let mut rest = strip(&s.text).trim();
        let mut shown = false;
        let mut labelled = false;
        loop {
            // (`*=$1000`.)
            if let Some(e) = rest.strip_prefix('*').map(str::trim_start).and_then(|r| r.strip_prefix('=')) {
                if ifs.iter().all(|f| f.0) {
                    let l = Labels { own: labels, outer, here, parent: &parent, guess };
                    here = l.value(e).map_err(fail)? as u16;
                }
                break;
            }
            let sign = rest.find(|c| c != '+').filter(|&n| n > 0).or(rest.find(|c| c != '-').filter(|&n| n > 0)).unwrap_or(if rest.starts_with(['+', '-']) { rest.len() } else { 0 });
            if sign > 0 && rest[sign..].trim_start_matches(':').chars().next().is_none_or(char::is_whitespace) {
                if ifs.iter().all(|f| f.0) {
                    plain.push((rest[..sign].into(), here));
                }
                rest = rest[sign..].trim_start_matches(':').trim_start();
                continue;
            }
            let word_end = rest.char_indices().find(|&(k, c)| !(c.is_ascii_alphanumeric() || "_.@".contains(c) || k == 0 && c == '!')).map_or(rest.len(), |c| c.0);
            let word = &rest[..word_end];
            if word.is_empty() {
                if let Some(r) = rest.strip_prefix(':') {
                    rest = r.trim();
                    continue;
                }
                if rest.is_empty() {
                    break;
                }
                return Err(fail(format!("“{rest}” doesn’t make sense.")));
            }
            let lower = word.to_lowercase();
            let running = ifs.iter().all(|f| f.0);
            let mut after = rest[word_end..].trim_start();
            let colon = after.starts_with(':') && !after.starts_with(":=");
            let sets = after.starts_with(":=") || after.starts_with('=') && !after.starts_with("==");
            let is_op = !colon && !sets && (forms().contains_key(lower.as_str()) || directive(&lower).is_some());
            if !is_op {
                if !running {
                    break;
                }
                let bare = word.trim_start_matches(['.', '@']);
                let local = bare != word;
                let key = if local && !parent.is_empty() { format!("{parent}.{}", bare.to_lowercase()) } else { bare.to_lowercase() };
                let after_word = after.split_whitespace().next().unwrap_or("").to_lowercase();
                let value = if sets || after_word == "equ" {
                    let e = if after_word == "equ" { &after[3..] } else { after.trim_start_matches(':')[1..].trim() };
                    let l = Labels { own: labels, outer, here, parent: &parent, guess };
                    after = "";
                    l.value(e).map_err(fail)?
                } else {
                    // (Something that isn't at the edge, or followed by anything known, is a mistake.)
                    let next = after_word.trim_end_matches(':').split('+').next().unwrap_or("").to_string();
                    let known = forms().contains_key(next.as_str()) || directive(&next).is_some();
                    if labelled || !(colon || known || after.is_empty() && (s.text.starts_with(word) || local) || after.starts_with('*')) {
                        return Err(fail(format!("There’s no instruction “{word}”.")));
                    }
                    if !local {
                        parent = key.clone();
                    }
                    here as i64
                };
                labelled = true;
                if !seen.insert(key.clone()) && repeats.is_empty() && !sets {
                    return Err(fail(format!("“{word}” is there twice.")));
                }
                labels.insert(key.clone(), value);
                names.insert(key.clone(), if local && !parent.is_empty() { format!("{parent}.{bare}") } else { bare.into() });
                if !shown && !sets && value == here as i64 {
                    p.lines.push(Line { address: here, bytes: vec![], source: s.text.clone(), file: s.file, line: s.line });
                    shown = true;
                }
                rest = after.strip_prefix(':').unwrap_or(after).trim_start();
                continue;
            }
            // (`lda+2 $05` asks for two bytes.)
            let mut width = 0;
            if let Some(r) = after.strip_prefix("+1").or(after.strip_prefix("+2")).filter(|r| r.starts_with([' ', '\t']) && rest[word_end..].starts_with('+')) {
                width = after.as_bytes()[1] - b'0';
                after = r.trim();
            }
            // Up to a colon, except in quotes: a line can have several.
            let mut q = Quote::default();
            let end = after.char_indices().find(|&(_, c)| q.outside(c) && c == ':').map_or(after.len(), |c| c.0);
            let arguments = after[..end].trim();
            rest = after[end..].trim_start_matches(':').trim_start();
            // The nearest `+` ahead, or `-` behind.
            let near: String;
            let mut arguments = arguments;
            if !arguments.is_empty() && (arguments.chars().all(|c| c == '+') || arguments.chars().all(|c| c == '-')) {
                let list = if guess { &anonymous } else { &anonymous };
                let found = if arguments.starts_with('-') { plain.iter().rev().find(|a| a.0 == arguments) } else { list.iter().skip(plain.len()).find(|a| a.0 == arguments) };
                near = match found {
                    Some(a) => a.1.to_string(),
                    None if guess => here.to_string(),
                    None => return Err(fail(format!("There’s no “{arguments}” to go to."))),
                };
                arguments = &near;
            }
            let l = Labels { own: labels, outer, here, parent: &parent, guess };
            let value = |e: &str| l.value(e).map_err(fail);
            let d = directive(&lower);
            match d {
                Some("if") => {
                    let yes = running && value(arguments)? != 0;
                    ifs.push((yes, yes || !running));
                    continue;
                }
                Some("else") => {
                    let f = ifs.last_mut().ok_or_else(|| fail("There’s no IF for that.".into()))?;
                    f.0 = !f.1;
                    f.1 = true;
                    continue;
                }
                Some("endif") => {
                    ifs.pop().ok_or_else(|| fail("There’s no IF for that.".into()))?;
                    continue;
                }
                _ if !running => continue,
                _ => {}
            }
            let list = split(arguments);
            let one = |i: usize| list.get(i).map_or("", |s| s.as_str());
            let bytes = match d {
                Some("org") => {
                    here = value(one(0))? as u16;
                    continue;
                }
                Some("nothing") => continue,
                Some("end") => break 'lines,
                Some("run") => {
                    p.entry = Some(if arguments.is_empty() { here } else { value(one(0))? as u16 });
                    continue;
                }
                Some("repeat") => {
                    repeats.push((i, value(one(0))?));
                    continue;
                }
                Some("endrepeat") => {
                    let r = repeats.last_mut().ok_or_else(|| fail("There’s no REPEAT for that.".into()))?;
                    r.1 -= 1;
                    if r.1 > 0 { i = r.0 } else { repeats.pop(); }
                    continue;
                }
                Some(k @ ("byte" | "text" | "screen" | "raw" | "shift" | "null")) => data(&list, k, &l).map_err(fail)?,
                Some("word") => {
                    let mut b = vec![];
                    for a in &list {
                        b.extend((value(a)? as u16).to_le_bytes());
                    }
                    b
                }
                Some("fill") => {
                    let n = value(one(0))?;
                    let fill = if list.len() > 1 { value(one(1))? as u8 } else { 0 };
                    if !(0..=65536).contains(&n) {
                        return Err(fail("That’s too much space.".into()));
                    }
                    vec![fill; n as usize]
                }
                Some("align") => {
                    let n = value(one(0))?.clamp(1, 32768) as usize;
                    vec![0; (n - here as usize % n) % n]
                }
                Some("incbin") => {
                    let name = one(0).trim_matches(['"', '\'']);
                    let f = beside(Some(Path::new(&files[s.file])), name);
                    let mut b = std::fs::read(&f).map_err(|e| fail(format!("{name} can’t be read: {e}")))?;
                    if list.len() > 1 {
                        let from = value(one(1))?.max(0) as usize;
                        b.drain(..from.min(b.len()));
                    }
                    if list.len() > 2 {
                        b.truncate(value(one(2))?.max(0) as usize);
                    }
                    b
                }
                // A line of BASIC that starts what comes after it.
                Some("basic") => {
                    let number = if list.is_empty() { 10 } else { value(one(0))? as u16 };
                    let digits = (here as u32 + 12).to_string().len() as u16;
                    let next = here + 5 + digits + 1;
                    let start = next + 2;
                    p.entry = Some(start);
                    let mut b = vec![next as u8, (next >> 8) as u8, number as u8, (number >> 8) as u8, 0x9E];
                    b.extend(start.to_string().bytes());
                    b.extend([0, 0, 0]);
                    b
                }
                Some(k) => return Err(fail(format!("“{k}” can’t go there."))),
                None => instruction(&lower, &list, here, &l, width).map_err(fail)?,
            };
            total += bytes.len();
            if total > 1 << 17 {
                return Err(fail("There’s more than fits in memory.".into()));
            }
            let n = bytes.len();
            p.lines.push(Line { address: here, bytes, source: if shown { String::new() } else { s.text.clone() }, file: s.file, line: s.line });
            shown = true;
            here = here.wrapping_add(n as u16);
        }
    }
    if !ifs.is_empty() {
        return Err("There’s an IF with no ENDIF.".into());
    }
    if p.entry.is_none() {
        p.entry = p.lines.iter().find(|l| !l.bytes.is_empty()).map(|l| l.address);
    }
    Ok(p)
}

#[cfg(test)]
mod tests {
    use super::*;
    struct Nothing;
    impl Scope for Nothing {
        fn name(&self, _: &str) -> Option<i64> {
            None
        }
        fn read(&self, _: u32, _: u32) -> u32 {
            0
        }
    }
    fn bytes(t: &str) -> Vec<u8> {
        assemble(t, 0xC000, &Nothing).unwrap_or_else(|e| panic!("{e}\n{t}")).lines.iter().flat_map(|l| l.bytes.clone()).collect()
    }

    /// Everything the disassembler writes, the assembler reads back as the same instruction.
    #[test]
    fn reads_what_the_disassembler_writes() {
        for op in 0..=255u8 {
            let b = [op, 0x34, 0x12];
            let show = |b: &[u8]| disasm::disassemble(0xC000, &|a| b.get((a - 0xC000) as usize).copied().unwrap_or(0), &|_| None);
            let d = show(&b);
            let got = bytes(&format!(" {}", d.text));
            assert_eq!(show(&got).text, d.text);
            assert!(got == d.bytes || disasm::undocumented(op), "{} {got:02X?}", d.text);
        }
    }
    #[test]
    fn assembles_programs() {
        assert_eq!(bytes("* = $C000\nstart: ldx #0\n.loop lda message,x : beq done\n jsr $ffd2\n inx\n bne .loop\ndone rts\nmessage .text \"hi, A: \",13,0 ; hello\n"), b"\xA2\0\xBD\x0E\xC0\xF0\x06\x20\xD2\xFF\xE8\xD0\xF5\x60HI, \xC1: \r\0");
        assert_eq!(bytes("zp = $fb\n lda (zp),y\n lda (zp,x)\n jmp (zp)\n lda+2 zp\n lda zp,y\n ldx zp,y\n lda #<$1234+1\n lda #>$12ff+1\n asl\n asl a\n sta (zp+1),y"), [0xB1, 0xFB, 0xA1, 0xFB, 0x6C, 0xFB, 0, 0xAD, 0xFB, 0, 0xB9, 0xFB, 0, 0xB6, 0xFB, 0xA9, 0x35, 0xA9, 0x13, 0x0A, 0x0A, 0x91, 0xFC]);
        assert_eq!(bytes("- dex\n bne -\n bne +\n nop\n+ rts\n+ bpl -"), [0xCA, 0xD0, 0xFD, 0xD0, 1, 0xEA, 0x60, 0x10, 0xF7]);
        assert_eq!(bytes(".macro poke where, what\n lda #\\what\n sta \\where\n.endmacro\n poke $900f, 'A'\n poke(5, 1)\n.repeat 2\n nop\n.endrepeat\n.if 1 == 2\n nonsense here\n.else\n .word start\n.endif\nstart .scr \"aA1\"\n!byte -1,\"AB\"\n .shift \"END\""), [0xA9, 65, 0x8D, 0x0F, 0x90, 0xA9, 1, 0x85, 5, 0xEA, 0xEA, 0x0D, 0xC0, 1, 65, 49, 255, 65, 66, 69, 78, 0xC4]);
        assert_eq!(bytes("*=$0801\n.basic\n rts"), b"\x0B\x08\x0A\0\x9E2061\0\0\0\x60");
        // A label that turns out to be in page zero, after it's used.
        assert_eq!(bytes(" lda later\nx1 bne x1\nlater = 5"), [0xA5, 5, 0xD0, 0xFE]);
        for bad in ["lda #300", "bne $9000", "foo a", "lda nowhere", "a1:\na1:", "lda (300),y", ".if 1", "sta #1", "bne +"] {
            assert!(assemble(bad, 0xC000, &Nothing).is_err(), "{bad}");
        }
    }
}
