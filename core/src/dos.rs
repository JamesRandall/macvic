//! A disc drive without its ROM: what a 1541's DOS does, for programs that ask it in the usual ways.
//! Ones that put their own code in the drive need the real thing.

use crate::disc::{matches, Disc};
use crate::state::{State, Sync};
use std::sync::Arc;

#[derive(Clone, Default)]
struct Channel {
    /// 0 closed, 1 reading, 2 writing, 3 a buffer.
    mode: u8,
    data: Vec<u8>,
    at: usize,
    name: Vec<u8>,
    kind: u8,
}
impl Sync for Channel {
    fn sync(&mut self, s: &mut State) {
        self.mode.sync(s);
        s.vec(&mut self.data, 1 << 21);
        self.at.sync(s);
        s.vec(&mut self.name, 256);
        self.kind.sync(s);
    }
}

pub struct Dos {
    channels: Vec<Channel>,
    /// What's come for the command channel.
    command: Vec<u8>,
    status: Vec<u8>,
    status_at: usize,
    /// Its memory, for those who read and write it.
    ram: Vec<u8>,
}
impl Default for Dos {
    fn default() -> Dos {
        Dos { channels: vec![Channel::default(); 16], command: vec![], status: message(73, 0, 0), status_at: 0, ram: vec![0; 2048] }
    }
}
impl Sync for Dos {
    fn sync(&mut self, s: &mut State) {
        self.channels.iter_mut().for_each(|c| c.sync(s));
        s.vec(&mut self.command, 1024);
        s.vec(&mut self.status, 256);
        self.status_at.sync(s);
        s.bytes(&mut self.ram);
    }
}

fn message(n: u8, t: u8, s: u8) -> Vec<u8> {
    let m = match n {
        0 => " OK",
        1 => "FILES SCRATCHED",
        20..=24 | 27 => "READ ERROR",
        25 | 28 => "WRITE ERROR",
        26 => "WRITE PROTECT ON",
        29 => "DISK ID MISMATCH",
        30..=34 => "SYNTAX ERROR",
        39 | 62 => "FILE NOT FOUND",
        61 => "FILE NOT OPEN",
        63 => "FILE EXISTS",
        64 => "FILE TYPE MISMATCH",
        65 => "NO BLOCK",
        66 => "ILLEGAL TRACK OR SECTOR",
        70 => "NO CHANNEL",
        72 => "DISK FULL",
        73 => "MACVIC DISC DRIVE",
        _ => "DRIVE NOT READY",
    };
    format!("{n:02},{m},{t:02},{s:02}\r").into_bytes()
}

/// A name's parts: whether to replace, the name, and what follows its commas.
fn parse(n: &[u8]) -> (bool, Vec<u8>, Vec<u8>) {
    let (replace, n) = match n.first() {
        Some(b'@') => (true, &n[1..]),
        _ => (false, n),
    };
    let n = n.iter().position(|c| *c == b':').map_or(n, |i| &n[i + 1..]);
    let mut p = n.split(|c| *c == b',');
    let name = p.next().unwrap_or(&[]).iter().take(16).copied().collect();
    (replace, name, p.filter_map(|x| x.first().copied()).collect())
}

type Slot = Option<Arc<Disc>>;

impl Dos {
    fn say(&mut self, n: u8, t: u8, s: u8) {
        (self.status, self.status_at) = (message(n, t, s), 0);
    }
    /// What's gone wrong, if the light should be flashing.
    pub fn trouble(&self) -> bool {
        !matches!(self.status.get(..2), Some(b"00" | b"01" | b"73"))
    }
    pub fn status(&self) -> String {
        String::from_utf8_lossy(&self.status).trim().to_string()
    }
    /// Whether anything's open.
    pub fn busy(&self) -> bool {
        self.channels[..15].iter().any(|c| c.mode != 0)
    }
    pub fn writing(&self) -> bool {
        self.channels[..15].iter().any(|c| c.mode == 2)
    }
    pub fn swapped(&mut self) {
        self.channels = vec![Channel::default(); 16];
        self.say(0, 0, 0);
    }

    pub fn open(&mut self, disc: &mut Slot, ch: usize, name: &[u8]) {
        if ch == 15 {
            self.command = name.to_vec();
            return self.run(disc);
        }
        self.channels[ch] = Channel::default();
        self.say(0, 0, 0);
        let Some(d) = disc else { return self.say(74, 0, 0) };
        let mut c = Channel { mode: 1, ..Channel::default() };
        if name.first() == Some(&b'$') {
            let pattern = name.iter().position(|c| *c == b':').map_or(&name[1..], |i| &name[i + 1..]);
            let pattern = if pattern == b"0" { &[] } else { pattern };
            c.data = d.listing(pattern);
        } else if name.first() == Some(&b'#') {
            (c.mode, c.data) = (3, vec![0; 256]);
        } else {
            let (replace, n, how) = parse(name);
            let kind = how.iter().find_map(|h| b"DSPUL".iter().position(|k| k == h)).map(|k| k as u8);
            let append = how.contains(&b'A');
            let writing = ch == 1 || how.contains(&b'W') || append;
            let found = d.files().into_iter().find(|f| f.kind != 0 && matches(&n, &f.name) && kind.is_none_or(|k| k == f.kind || ch < 2));
            if n.is_empty() {
                return self.say(34, 0, 0);
            }
            match (writing, found) {
                (false, Some(f)) => {
                    if let Some(e) = d.error(f.start.0, f.start.1) {
                        return self.say(e, f.start.0, f.start.1);
                    }
                    c.data = d.read(&f);
                }
                (false, None) => return self.say(62, 0, 0),
                (true, _) if d.protected => return self.say(26, 0, 0),
                (true, Some(f)) if append => c = Channel { mode: 2, data: d.read(&f), at: 0, name: f.name, kind: f.kind },
                (true, Some(_)) if !replace => return self.say(63, 0, 0),
                (true, _) => c = Channel { mode: 2, name: n, kind: kind.unwrap_or(if ch < 2 { 2 } else { 1 }), ..c },
            }
        }
        self.channels[ch] = c;
    }

    pub fn close(&mut self, disc: &mut Slot, ch: usize) {
        if ch == 15 {
            // (Closing the command channel closes everything.)
            for i in 0..15 {
                self.close(disc, i);
            }
            return;
        }
        let c = std::mem::take(&mut self.channels[ch]);
        if let (2, Some(d)) = (c.mode, disc) {
            if Arc::make_mut(d).write(&c.name, c.kind, &c.data).is_err() {
                self.say(72, 0, 0);
            }
        }
    }

    pub fn write(&mut self, ch: usize, v: u8) {
        if ch == 15 {
            if self.command.len() < 512 {
                self.command.push(v);
            }
            return;
        }
        let c = &mut self.channels[ch];
        match c.mode {
            2 if c.data.len() < 1 << 20 => c.data.push(v),
            3 => {
                c.data[c.at & 255] = v;
                c.at = c.at + 1 & 255;
            }
            _ => {}
        }
    }
    /// It's been told that's all, for now.
    pub fn done(&mut self, disc: &mut Slot, ch: usize) {
        if ch == 15 && !self.command.is_empty() {
            self.run(disc);
        }
    }

    /// The next byte, and whether it's the last.
    pub fn read(&mut self, ch: usize) -> Option<(u8, bool)> {
        if ch == 15 {
            let v = *self.status.get(self.status_at)?;
            self.status_at += 1;
            let last = self.status_at == self.status.len();
            if last {
                self.say(0, 0, 0);
            }
            return Some((v, last));
        }
        let c = &mut self.channels[ch];
        if !matches!(c.mode, 1 | 3) {
            return None;
        }
        let v = *c.data.get(c.at)?;
        c.at += 1;
        Some((v, c.at >= c.data.len()))
    }

    // MARK: Commands

    fn run(&mut self, disc: &mut Slot) {
        let mut c = std::mem::take(&mut self.command);
        if c.last() == Some(&13) {
            c.pop();
        }
        if c.is_empty() {
            return;
        }
        // (The ones about its memory have bytes in, not text.)
        if c.starts_with(b"M-") && c.len() >= 5 {
            let at = u16::from_le_bytes([c[3], c[4]]) as usize;
            self.say(0, 0, 0);
            match c[2] {
                b'W' => {
                    for (i, v) in c.iter().skip(6).take(*c.get(5).unwrap_or(&0) as usize).enumerate() {
                        self.ram[at + i & 0x7FF] = *v;
                    }
                }
                b'R' => {
                    let n = c.get(5).copied().unwrap_or(1).max(1) as usize;
                    // (There's no ROM to read: it's as if nothing's there.)
                    self.status = (0..n).map(|i| if at + i < 0x800 { self.ram[at + i] } else { 0 }).collect();
                }
                _ => {}
            }
            return;
        }
        self.say(0, 0, 0);
        let numbers = |c: &[u8]| -> Vec<usize> { c.split(|b| !b.is_ascii_digit()).filter(|p| !p.is_empty()).map(|p| p.iter().fold(0usize, |v, b| (v * 10 + (b - b'0') as usize).min(99999))).collect() };
        let after = c.iter().position(|b| *b == b':').map(|i| c[i + 1..].to_vec());
        let Some(d) = disc else { return self.say(74, 0, 0) };
        let changing = matches!(c[0], b'N' | b'S' | b'R' | b'C' | b'V') || c.starts_with(b"U2") || c.starts_with(b"UB") || c.starts_with(b"B-W") || c.starts_with(b"B-A") || c.starts_with(b"B-F");
        if changing && d.protected {
            return self.say(26, 0, 0);
        }
        let place = |d: &Disc, t: usize, s: usize| (t <= 255 && s <= 255 && d.sector(t as u8, s as u8).is_some()).then_some((t as u8, s as u8));
        match c[0] {
            b'I' => {}
            b'V' => {
                Arc::make_mut(d).validate();
            }
            b'N' => {
                let Some(n) = after else { return self.say(34, 0, 0) };
                let mut p = n.split(|c| *c == b',');
                let name: Vec<u8> = p.next().unwrap_or(&[]).iter().take(16).copied().collect();
                let id = p.next().filter(|i| i.len() >= 2).map(|i| [i[0], i[1]]);
                let d = Arc::make_mut(d);
                d.format(&name, id);
            }
            b'S' => {
                let Some(n) = after else { return self.say(34, 0, 0) };
                let mut gone = 0;
                let d = Arc::make_mut(d);
                for p in n.split(|c| *c == b',') {
                    for f in d.files() {
                        if matches(p, &f.name) && !f.locked {
                            d.delete(&f);
                            gone += 1;
                        }
                    }
                }
                self.say(1, gone, 0);
            }
            b'R' | b'C' => {
                let Some(n) = after else { return self.say(34, 0, 0) };
                let Some(i) = n.iter().position(|c| *c == b'=') else { return self.say(30, 0, 0) };
                let (to, from) = (&n[..i], &n[i + 1..]);
                let to: Vec<u8> = to.iter().take(16).copied().collect();
                let strip = |x: &[u8]| x.iter().position(|c| *c == b':').map_or(x.to_vec(), |i| x[i + 1..].to_vec());
                if d.find(&to).is_some() {
                    return self.say(63, 0, 0);
                }
                let d = Arc::make_mut(d);
                if c[0] == b'R' {
                    let Some(f) = d.find(&strip(from)) else { return self.say(62, 0, 0) };
                    d.update(&crate::disc::File { name: to, ..f });
                } else {
                    let (mut all, mut kind) = (vec![], 2);
                    for x in from.split(|c| *c == b',') {
                        let Some(f) = d.find(&strip(x)) else { return self.say(62, 0, 0) };
                        kind = f.kind;
                        all.extend(d.read(&f));
                    }
                    if d.write(&to, kind, &all).is_err() {
                        self.say(72, 0, 0);
                    }
                }
            }
            b'U' => match (c.get(1), &numbers(&c[2.min(c.len())..])[..]) {
                (Some(b'1' | b'A'), &[ch, _, t, s]) => {
                    let Some((t, s)) = place(d, t, s) else { return self.say(66, t.min(99) as u8, s.min(99) as u8) };
                    if let Some(e) = d.error(t, s) {
                        return self.say(e, t, s);
                    }
                    let Some(x) = self.channels.get_mut(ch).filter(|x| x.mode == 3) else { return self.say(70, 0, 0) };
                    (x.data, x.at) = (d.sector(t, s).unwrap().to_vec(), 0);
                }
                (Some(b'2' | b'B'), &[ch, _, t, s]) => {
                    let Some((t, s)) = place(d, t, s) else { return self.say(66, t.min(99) as u8, s.min(99) as u8) };
                    let Some(x) = self.channels.get(ch).filter(|x| x.mode == 3) else { return self.say(70, 0, 0) };
                    let data = x.data.clone();
                    Arc::make_mut(d).put(t, s, &data);
                }
                (Some(b'9' | b'I' | b'J' | b':'), _) => self.swapped_reset(),
                _ => self.say(31, 0, 0),
            },
            b'B' if c.get(1) == Some(&b'-') => match (c.get(2), &numbers(&c[3.min(c.len())..])[..]) {
                (Some(b'P'), &[ch, at]) => match self.channels.get_mut(ch).filter(|x| x.mode == 3) {
                    Some(x) => x.at = at & 255,
                    None => self.say(70, 0, 0),
                },
                (Some(b'R'), &[ch, _, t, s]) => {
                    let Some((t, s)) = place(d, t, s) else { return self.say(66, t.min(99) as u8, s.min(99) as u8) };
                    let Some(x) = self.channels.get_mut(ch).filter(|x| x.mode == 3) else { return self.say(70, 0, 0) };
                    let b = d.sector(t, s).unwrap();
                    (x.data, x.at) = (b[..=b[0] as usize].to_vec(), 1);
                }
                (Some(b'W'), &[ch, _, t, s]) => {
                    let Some((t, s)) = place(d, t, s) else { return self.say(66, t.min(99) as u8, s.min(99) as u8) };
                    let Some(x) = self.channels.get(ch).filter(|x| x.mode == 3) else { return self.say(70, 0, 0) };
                    let mut data = x.data.clone();
                    data.resize(256, 0);
                    data[0] = x.at.wrapping_sub(1) as u8;
                    Arc::make_mut(d).put(t, s, &data);
                }
                (Some(k @ (b'A' | b'F')), &[_, t, s]) => {
                    let Some((t, s)) = place(d, t, s) else { return self.say(66, t.min(99) as u8, s.min(99) as u8) };
                    let used = *k == b'A';
                    let d = Arc::make_mut(d);
                    let free = d.free();
                    d.mark(t, s, used);
                    if used && d.free() == free {
                        self.say(65, t, s);
                    }
                }
                _ => self.say(31, 0, 0),
            },
            _ => self.say(31, 0, 0),
        }
    }
    fn swapped_reset(&mut self) {
        self.channels = vec![Channel::default(); 16];
        self.say(73, 0, 0);
    }
}
