//! Tapes: TAP, T64 and WAV, as the falling edges the Datassette gives VIA 2; and what's saved to one, as a TAP.

use crate::{basic, keys};
use crate::state::{State, Sync};
use std::sync::Arc;

/// A VIC-20's TAP counts a PAL one's cycles. (The files' sort was named after the C64, whatever they're for.)
pub const HZ: u64 = 1_108_405;
/// The KERNAL's three lengths of pulse.
const SHORT: u32 = 0x31 * 8;
const MEDIUM: u32 = 0x47 * 8;
const LONG: u32 = 0x5D * 8;

#[derive(Clone, Debug)]
pub struct Block {
    pub at: u64,
    pub name: String,
    /// What's in it, if it's bytes the KERNAL would read.
    pub data: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct File {
    pub name: String,
    pub kind: u8,
    pub load: u16,
    pub end: u16,
    pub at: u64,
    pub data: Vec<u8>,
}
impl File {
    pub fn kind_name(&self) -> &'static str {
        match self.kind {
            1 => "Program",
            3 => "Program, at its own address",
            4 => "Data",
            _ => "Unknown",
        }
    }
}

#[derive(Default)]
pub struct Tape {
    /// How long before each falling edge, in cycles.
    pub pulses: Vec<u32>,
    pub blocks: Vec<Block>,
    /// The programs in a T64, which come as they are.
    pub programs: Vec<File>,
    /// When each 4096th pulse starts, to find a time quickly.
    index: Vec<u64>,
    pub length: u64,
}

impl Tape {
    pub fn is(d: &[u8]) -> bool {
        d.starts_with(b"C64-TAPE-RAW") || is_t64(d) || d.starts_with(b"RIFF") && d.get(8..12) == Some(b"WAVE")
    }

    pub fn open(d: &[u8]) -> Result<Tape, String> {
        let mut t = Tape::default();
        if d.starts_with(b"C64-TAPE-RAW") {
            t.pulses = tap(d)?;
        } else if is_t64(d) {
            t.programs = t64(d)?;
            for f in &t.programs {
                save(&mut t.pulses, f);
            }
        } else if d.starts_with(b"RIFF") {
            t.pulses = wav(d)?;
        } else {
            return Err("That isn’t a tape: they’re TAP, T64 or WAV.".into());
        }
        if t.pulses.is_empty() {
            return Err("There’s nothing on that tape.".into());
        }
        Ok(t.indexed())
    }

    fn indexed(mut self) -> Tape {
        let mut at = 0;
        for (i, p) in self.pulses.iter().enumerate() {
            if i % 4096 == 0 {
                self.index.push(at);
            }
            at += *p as u64;
        }
        self.length = at;
        self.blocks = blocks(&self.pulses);
        self
    }

    /// The pulse playing at a time, and when it started.
    fn find(&self, t: u64) -> (usize, u64) {
        let k = self.index.partition_point(|x| *x <= t).saturating_sub(1);
        let (mut i, mut at) = (k * 4096, self.index.get(k).copied().unwrap_or(0));
        while let Some(&p) = self.pulses.get(i) {
            if at + p as u64 > t {
                break;
            }
            at += p as u64;
            i += 1;
        }
        (i, at)
    }

    /// The files on it that the KERNAL would find.
    pub fn files(&self) -> Vec<File> {
        let mut out: Vec<File> = vec![];
        let mut b = self.blocks.iter().peekable();
        while let Some(x) = b.next() {
            if x.data.len() != 192 || !matches!(x.data[0], 1 | 3 | 4) {
                continue;
            }
            let word = |i: usize| u16::from_le_bytes([x.data[i], x.data[i + 1]]);
            let data = b.next_if(|n| !n.data.is_empty() && x.data[0] != 4).map(|n| n.data.clone()).unwrap_or_default();
            out.push(File { name: text(&x.data[5..21]), kind: x.data[0], load: word(1), end: word(3), at: x.at, data });
        }
        out
    }
}

fn is_t64(d: &[u8]) -> bool {
    d.len() > 96 && (d.starts_with(b"C64 tape") || d.starts_with(b"C64S tape") || d.starts_with(b"C64\0"))
}

/// A name as it'd be seen on the screen.
fn text(n: &[u8]) -> String {
    n.iter().filter_map(|c| keys::printed(*c, false)).collect::<String>().trim().to_string()
}

fn tap(d: &[u8]) -> Result<Vec<u32>, String> {
    let version = *d.get(12).ok_or("The tape’s file ends too soon.")?;
    let body = d.get(20..).ok_or("The tape’s file ends too soon.")?;
    let mut out = Vec::with_capacity(body.len());
    let mut i = 0;
    while i < body.len() {
        let t = match body[i] {
            0 if version == 0 => 256 * 8,
            0 => {
                let b = body.get(i + 1..i + 4).unwrap_or(&[0, 8, 0]);
                i += 3;
                (b[0] as u32 | (b[1] as u32) << 8 | (b[2] as u32) << 16).max(8)
            }
            n => n as u32 * 8,
        };
        out.push(t);
        i += 1;
    }
    // (Version 2, a C16's, has each half of a wave.)
    Ok(if version == 2 { out.chunks(2).map(|p| p.iter().sum()).collect() } else { out })
}

/// The programs in a T64. (Many say they end somewhere they don't, so it goes by where the next one starts.)
fn t64(d: &[u8]) -> Result<Vec<File>, String> {
    let word = |i: usize| u16::from_le_bytes([d[i], d[i + 1]]);
    let most = word(0x22).max(1) as usize;
    let mut l: Vec<(usize, u16, u16, String)> = vec![];
    for i in 0..most {
        let at = 0x40 + i * 32;
        if at + 32 > d.len() {
            break;
        }
        let e = &d[at..at + 32];
        let from = u32::from_le_bytes([e[8], e[9], e[10], e[11]]) as usize;
        if e[0] != 0 && from >= 0x40 && from < d.len() {
            l.push((from, word(at + 2), word(at + 4), text(&e[16..32])));
        }
    }
    let starts: Vec<usize> = l.iter().map(|x| x.0).collect();
    let v: Vec<File> = l
        .into_iter()
        .map(|(from, load, end, name)| {
            let there = starts.iter().filter(|s| **s > from).min().copied().unwrap_or(d.len()) - from;
            let said = end.wrapping_sub(load) as usize;
            let n = if end == 0xC3C6 || said == 0 || said > there { there } else { said }.min(0x10000 - load as usize);
            File { name, kind: if basic::STARTS.contains(&load) { 1 } else { 3 }, load, end: (load as usize + n).min(0xFFFF) as u16, at: 0, data: d[from..from + n].to_vec() }
        })
        .collect();
    if v.is_empty() { Err("There’s nothing on that tape.".into()) } else { Ok(v) }
}

fn wav(d: &[u8]) -> Result<Vec<u32>, String> {
    let (mut at, mut format, mut data) = (12, None, None);
    while at + 8 <= d.len() {
        let n = u32::from_le_bytes(d[at + 4..at + 8].try_into().unwrap()) as usize;
        let body = &d[at + 8..(at + 8).saturating_add(n).min(d.len())];
        match &d[at..at + 4] {
            b"fmt " if body.len() >= 16 => format = Some(body),
            b"data" => data = Some(body),
            _ => {}
        }
        at = (at + 8).saturating_add(n + (n & 1));
    }
    let (Some(f), Some(data)) = (format, data) else { return Err("That WAV has no sound in it.".into()) };
    let word = |i: usize| u16::from_le_bytes([f[i], f[i + 1]]) as usize;
    let (kind, channels, rate, bits) = (word(0), word(2).max(1), u32::from_le_bytes([f[4], f[5], f[6], f[7]]).max(1) as f64, word(14));
    if !matches!(kind, 1 | 0xFFFE) || !matches!(bits, 8 | 16) {
        return Err("That WAV’s of a kind MacVic doesn’t know: it should be plain 8 or 16 bit.".into());
    }
    let size = bits / 8 * channels;
    let s: Vec<f64> = data.chunks_exact(size).map(|c| if bits == 8 { c[0] as f64 - 128.0 } else { i16::from_le_bytes([c[0], c[1]]) as f64 / 256.0 }).collect();
    // Falling through the middle, placed between samples, and only once it's been properly above it.
    let (mut out, mut last, mut armed, mut middle) = (vec![], 0.0, false, 0.0);
    for i in 1..s.len() {
        middle += (s[i] - middle) * 0.001;
        let (a, b) = (s[i - 1] - middle, s[i] - middle);
        armed |= b > 4.0;
        if armed && a >= 0.0 && b < 0.0 {
            let t = i as f64 - 1.0 + a / (a - b);
            out.push(((t - last) * HZ as f64 / rate).max(8.0) as u32);
            (last, armed) = (t, false);
        }
    }
    Ok(out)
}

/// Writes bytes as the KERNAL does: both copies, with their countdowns and checksum.
fn record(p: &mut Vec<u32>, d: &[u8], leader: usize) {
    fn byte(p: &mut Vec<u32>, b: u8) {
        p.extend([LONG, MEDIUM]);
        let mut odd = 1;
        for i in 0..8 {
            let bit = b >> i & 1;
            odd ^= bit;
            p.extend(if bit != 0 { [MEDIUM, SHORT] } else { [SHORT, MEDIUM] });
        }
        p.extend(if odd != 0 { [MEDIUM, SHORT] } else { [SHORT, MEDIUM] });
    }
    p.extend(std::iter::repeat_n(SHORT, leader));
    for copy in [0x80, 0] {
        for n in (1..=9).rev() {
            byte(p, copy | n);
        }
        for b in d {
            byte(p, *b);
        }
        byte(p, d.iter().fold(0, |a, b| a ^ b));
        p.extend([LONG, SHORT]);
        p.extend(std::iter::repeat_n(SHORT, 0x4F));
    }
    p.push(HZ as u32 / 3);
}
pub fn save(p: &mut Vec<u32>, f: &File) {
    let mut h = vec![0x20; 192];
    h[0] = f.kind;
    h[1..3].copy_from_slice(&f.load.to_le_bytes());
    h[3..5].copy_from_slice(&f.end.to_le_bytes());
    for (to, c) in h[5..21].iter_mut().zip(f.name.chars()) {
        *to = keys::petscii(c.to_ascii_lowercase()).unwrap_or(b' ');
    }
    record(p, &h, 0x1A00);
    record(p, &f.data, 0x1500);
}

/// Finds what's in the pulses: the KERNAL's own blocks, and stretches of anything else between silences.
fn blocks(p: &[u32]) -> Vec<Block> {
    let mut out: Vec<Block> = vec![];
    let (mut i, mut at) = (0, 0u64);
    let kind = |t: u32| match t {
        256..=479 => 0,
        480..=655 => 1,
        656..=1064 => 2,
        _ => 9,
    };
    let mut start: Option<(u64, usize)> = None;
    let mut second = false;
    let other = |out: &mut Vec<Block>, start: Option<(u64, usize)>, i: usize| {
        if let Some((s, k)) = start.filter(|s| i - s.1 > 200) {
            out.push(Block { at: s, name: format!("Turbo or other data, about {} bytes", (i - k) / 8), data: vec![] });
        }
    };
    while i < p.len() {
        if p[i] > 20_000 {
            other(&mut out, start.take(), i);
            second = false;
        } else if start.is_none() {
            start = Some((at, i));
        }
        if i + 1 < p.len() && kind(p[i]) == 2 && kind(p[i + 1]) == 1 {
            let (mut bytes, mut k, mut t) = (vec![], i, at);
            while k + 20 <= p.len() && kind(p[k]) == 2 && kind(p[k + 1]) == 1 {
                let bits = (0..8).fold(0, |v, b| v | ((kind(p[k + 2 + b * 2]) == 1) as u8) << b);
                bytes.push(bits);
                t += p[k..k + 20].iter().map(|x| *x as u64).sum::<u64>();
                k += 20;
            }
            if bytes.len() > 10 && bytes[..9].iter().enumerate().all(|(i, b)| *b & 0x7F == 9 - i as u8) {
                let first = bytes[0] & 0x80 != 0;
                let data = bytes[9..bytes.len() - 1].to_vec();
                if first || !second {
                    let name = if data.len() == 192 && matches!(data[0], 1 | 3 | 4) { format!("“{}”", text(&data[5..21])) } else if data.len() == 192 && data[0] == 5 { "End of the tape".into() } else { format!("Data, {} bytes", data.len()) };
                    out.push(Block { at: start.map_or(at, |s| s.0), name, data });
                }
                second = first;
                start = None;
                (i, at) = (k, t);
                continue;
            }
        }
        at += p[i] as u64;
        i += 1;
    }
    other(&mut out, start, i);
    out
}

pub fn to_tap(p: &[u32]) -> Vec<u8> {
    let mut body = Vec::with_capacity(p.len());
    for &t in p {
        match (t + 4) / 8 {
            n @ 1..=255 => body.push(n as u8),
            _ => {
                body.push(0);
                body.extend(&t.clamp(8, 0xFF_FFFF).to_le_bytes()[..3]);
            }
        }
    }
    let mut out = b"C64-TAPE-RAW\x01\x01\0\0".to_vec();
    out.extend((body.len() as u32).to_le_bytes());
    out.extend(body);
    out
}

/// The Datassette.
#[derive(Default)]
pub struct Deck {
    pub tape: Option<Arc<Tape>>,
    pub motor: bool,
    /// Its PLAY key (or PLAY and RECORD) is down.
    pub playing: bool,
    pub recording: bool,
    pulse: usize,
    left: u32,
    pub at: u64,
    /// What's being saved: how long between edges.
    recorded: Vec<u32>,
    since: u32,
    out: bool,
}

impl Sync for Deck {
    fn sync(&mut self, s: &mut State) {
        self.motor.sync(s);
        self.playing.sync(s);
        self.recording.sync(s);
        self.pulse.sync(s);
        self.left.sync(s);
        self.at.sync(s);
        self.since.sync(s);
        self.out.sync(s);
        // (It's as long as it was then; what's come since goes.)
        let mut n = self.recorded.len();
        n.sync(s);
        if s.loading() {
            self.recorded.truncate(n);
        }
    }
}

impl Deck {
    pub fn insert(&mut self, t: Option<Arc<Tape>>) {
        self.playing = false;
        self.recording = false;
        self.tape = t;
        self.seek(0);
    }

    /// Winds it to a time.
    pub fn seek(&mut self, t: u64) {
        let Some(tape) = &self.tape else {
            (self.pulse, self.left, self.at) = (0, 0, 0);
            return;
        };
        let (i, start) = tape.find(t);
        self.pulse = i;
        self.at = t.min(tape.length);
        self.left = tape.pulses.get(i).map_or(0, |p| *p - ((self.at - start) as u32).min(*p - 1));
    }

    #[inline(always)]
    pub fn running(&self) -> bool {
        self.motor && self.playing && !self.recording && self.tape.is_some()
    }

    /// A cycle: true if there's a falling edge.
    #[inline(always)]
    pub fn tick(&mut self) -> bool {
        if !self.motor || !self.playing {
            return false;
        }
        self.turn()
    }
    fn turn(&mut self) -> bool {
        if self.recording {
            self.since = self.since.saturating_add(1);
            return false;
        }
        let Some(tape) = &self.tape else { return false };
        self.at += 1;
        if self.left > 1 {
            self.left -= 1;
            return false;
        }
        self.pulse += 1;
        match tape.pulses.get(self.pulse) {
            Some(p) => self.left = *p,
            None => (self.left, self.playing) = (0, false),
        }
        true
    }
    /// Which half of a pulse it's in, to be heard.
    pub fn level(&self) -> bool {
        match &self.tape {
            Some(t) if !self.recording => t.pulses.get(self.pulse).is_some_and(|p| self.left > p / 2),
            _ => self.out,
        }
    }

    /// The signal for saving, from VIA 2.
    pub fn write(&mut self, level: bool) {
        // (It's turned over on its way to the head.)
        if level && !self.out && self.motor && self.recording && self.playing {
            self.recorded.push(self.since.max(8));
            self.since = 0;
        }
        self.out = level;
    }

    pub fn record(&mut self) {
        (self.tape, self.playing, self.recording, self.since, self.at) = (None, true, true, 0, 0);
        self.recorded.clear();
    }
    pub fn recorded_time(&self) -> u64 {
        self.recorded.iter().map(|p| *p as u64).sum()
    }
    /// What's been saved, as a TAP.
    pub fn finish_recording(&mut self) -> Option<Vec<u8>> {
        (self.recording, self.playing) = (false, false);
        let p = std::mem::take(&mut self.recorded);
        (p.len() > 100).then(|| to_tap(&p))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reads_what_it_writes() {
        let f = File { name: "HELLO".into(), kind: 1, load: 0x1001, end: 0x100A, at: 0, data: vec![1, 2, 3, 4, 0x80, 0xFF, 0, 7, 9] };
        let mut p = vec![];
        save(&mut p, &f);
        let t = Tape::open(&to_tap(&p)).unwrap();
        assert_eq!(t.pulses, p);
        assert_eq!(t.files(), [f]);
        assert_eq!(t.blocks.len(), 2);
    }
}
