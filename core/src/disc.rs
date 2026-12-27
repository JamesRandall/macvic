//! Discs: D64, D71, D81 and G64, and Commodore's way of keeping files on them.

use crate::{gcr, keys};

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Kind {
    D64,
    D71,
    D81,
    G64,
}

#[derive(Clone)]
pub struct Disc {
    pub kind: Kind,
    pub tracks: usize,
    /// Every sector, in order.
    image: Vec<u8>,
    /// A D64's list of what's wrong with each sector.
    errors: Vec<u8>,
    /// A G64's tracks and half tracks as they are on the disc, and how fast each is.
    raw: Vec<(Vec<u8>, u32)>,
    pub protected: bool,
    /// How many times it's been written to.
    pub writes: u64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct File {
    /// Its name in the Vic's own characters.
    pub name: Vec<u8>,
    pub kind: u8,
    pub locked: bool,
    /// Not finished being written.
    pub open: bool,
    pub blocks: u16,
    pub start: (u8, u8),
    /// Where its entry is.
    pub entry: (u8, u8, u8),
    pub record: u8,
}
pub const KINDS: [&str; 5] = ["del", "seq", "prg", "usr", "rel"];

impl File {
    pub fn text(&self) -> String {
        text(&self.name)
    }
}
/// A name as the screen shows it.
pub fn text(n: &[u8]) -> String {
    n.iter().map(|c| keys::printed(*c, false).filter(|c| *c != '\n').unwrap_or('?')).collect::<String>().trim_end().to_string()
}
/// A name typed on a Mac: either case is the plain letters.
pub fn petscii(n: &str) -> Vec<u8> {
    n.chars().map(|c| keys::petscii(c.to_ascii_lowercase()).or(keys::petscii(c)).unwrap_or(b' ')).take(16).collect()
}
/// `*` is anything from there, `?` is any one.
pub fn matches(pattern: &[u8], name: &[u8]) -> bool {
    for (i, p) in pattern.iter().enumerate() {
        match (p, name.get(i)) {
            (b'*', _) => return true,
            (_, None) => return false,
            (b'?', _) => {}
            (p, Some(n)) if p != n => return false,
            _ => {}
        }
    }
    pattern.len() == name.len()
}

impl Disc {
    pub fn is(d: &[u8]) -> bool {
        d.starts_with(b"GCR-1541") || matches!(d.len(), 174_848 | 175_531 | 196_608 | 197_376 | 205_312 | 206_114 | 349_696 | 351_062 | 819_200 | 822_400)
    }

    pub fn open(d: &[u8]) -> Result<Disc, String> {
        if d.starts_with(b"GCR-1541") {
            return Disc::from_gcr(d);
        }
        let (kind, tracks) = match d.len() {
            174_848 | 175_531 => (Kind::D64, 35),
            196_608 | 197_376 => (Kind::D64, 40),
            205_312 | 206_114 => (Kind::D64, 42),
            349_696 | 351_062 => (Kind::D71, 70),
            819_200 | 822_400 => (Kind::D81, 80),
            _ => return Err("That isn’t a disc: they’re D64, D71, D81 or G64.".into()),
        };
        let size = d.len() / 256 * 256;
        let n = [174_848, 196_608, 205_312, 349_696, 819_200].into_iter().filter(|n| *n <= size).max().unwrap();
        Ok(Disc { kind, tracks, image: d[..n].to_vec(), errors: d[n..].to_vec(), raw: vec![], protected: false, writes: 0 })
    }

    fn from_gcr(d: &[u8]) -> Result<Disc, String> {
        let bad = || String::from("That disc’s file is damaged.");
        let n = (*d.get(9).ok_or_else(bad)? as usize).min(84);
        let word = |at: usize| d.get(at..at + 4).map(|b| u32::from_le_bytes(b.try_into().unwrap()));
        let mut raw = vec![];
        for i in 0..n {
            let at = word(12 + i * 4).ok_or_else(bad)? as usize;
            let speed = word(12 + n * 4 + i * 4).ok_or_else(bad)?;
            let t = if at == 0 {
                vec![]
            } else {
                let len = d.get(at..at + 2).map(|b| u16::from_le_bytes([b[0], b[1]]) as usize).ok_or_else(bad)?;
                d.get(at + 2..at + 2 + len).ok_or_else(bad)?.to_vec()
            };
            raw.push((t, speed));
        }
        raw.resize(84, (vec![], 0));
        let mut x = Disc { kind: Kind::G64, tracks: 42, image: vec![0; 205_312], errors: vec![], raw, protected: false, writes: 0 };
        for t in 1..=42 {
            x.decode(t);
        }
        while x.tracks > 35 && x.raw[(x.tracks - 1) * 2].0.is_empty() {
            x.tracks -= 1;
        }
        Ok(x)
    }
    fn decode(&mut self, track: usize) {
        for (s, d, _) in gcr::sectors(&self.raw[(track - 1) * 2].0, track as u8) {
            if let Some(at) = self.offset(track as u8, s) {
                self.image[at..at + 256].copy_from_slice(&d);
            }
        }
    }

    pub fn save(&self) -> Vec<u8> {
        if self.kind != Kind::G64 {
            return [&self.image[..], &self.errors].concat();
        }
        let most = self.raw.iter().map(|t| t.0.len()).max().unwrap_or(0).max(7928);
        let mut out = b"GCR-1541\0".to_vec();
        out.push(84);
        out.extend((most as u16).to_le_bytes());
        let mut at = 12 + 84 * 8;
        for (t, _) in &self.raw {
            out.extend((if t.is_empty() { 0 } else { at as u32 }).to_le_bytes());
            at += if t.is_empty() { 0 } else { most + 2 };
        }
        for (_, s) in &self.raw {
            out.extend(s.to_le_bytes());
        }
        for (t, _) in self.raw.iter().filter(|t| !t.0.is_empty()) {
            out.extend((t.len() as u16).to_le_bytes());
            out.extend(t);
            out.extend(std::iter::repeat_n(0, most - t.len()));
        }
        out
    }

    /// Formatted, and empty.
    pub fn blank(kind: Kind, name: &str, id: &str) -> Disc {
        let (tracks, n) = match kind {
            Kind::D71 => (70, 349_696),
            Kind::D81 => (80, 819_200),
            _ => (35, 174_848),
        };
        let mut d = Disc { kind: if kind == Kind::G64 { Kind::D64 } else { kind }, tracks, image: vec![0; n], errors: vec![], raw: vec![], protected: false, writes: 0 };
        let mut id = petscii(id);
        id.resize(2, b'0');
        d.format(&petscii(name), Some([id[0], id[1]]));
        d.writes = 0;
        d
    }

    /// NEW: with an identity it's all wiped; without, only the directory.
    pub fn format(&mut self, name: &[u8], id: Option<[u8; 2]>) {
        let was = self.id();
        if id.is_some() {
            self.image.fill(0);
            self.errors.clear();
        }
        let id = id.unwrap_or(was);
        let mut title = [0xA0; 16];
        for (t, c) in title.iter_mut().zip(name) {
            *t = *c;
        }
        let dir = self.directory();
        let mut empty = [0u8; 256];
        empty[1] = 0xFF;
        self.put(dir.0, dir.1, &empty);
        let mut h = [0u8; 256];
        if self.kind == Kind::D81 {
            (h[0], h[1], h[2]) = (40, 3, b'D');
            h[4..0x1D].fill(0xA0);
            h[4..20].copy_from_slice(&title);
            (h[22], h[23], h[25], h[26]) = (id[0], id[1], b'3', b'D');
            self.put(40, 0, &h);
            for s in [1, 2] {
                let mut b = [0u8; 256];
                (b[0], b[1]) = if s == 1 { (40, 2) } else { (0, 0xFF) };
                (b[2], b[3], b[4], b[5], b[6]) = (b'D', !b'D', id[0], id[1], 0xC0);
                for t in 0..40 {
                    b[16 + t * 6] = 40;
                    b[17 + t * 6..22 + t * 6].fill(0xFF);
                }
                self.put(40, s, &b);
                
            }
            for s in 0..4 {
                self.mark(40, s, true);
            }
            return;
        }
        (h[0], h[1], h[2]) = (18, 1, b'A');
        for t in 1..=35 {
            let n = self.sectors(t);
            h[t * 4] = n as u8;
            for s in 0..n {
                h[t * 4 + 1 + s / 8] |= 1 << (s % 8);
            }
        }
        h[0x90..0xA0].copy_from_slice(&title);
        h[0xA0..0xAB].fill(0xA0);
        (h[0xA2], h[0xA3], h[0xA5], h[0xA6]) = (id[0], id[1], b'2', b'A');
        if self.kind == Kind::D71 {
            h[3] = 0x80;
            let mut b = [0u8; 256];
            for t in 36..=70 {
                let n = if t == 53 { 0 } else { self.sectors(t) };
                h[0xDD + t - 36] = n as u8;
                for s in 0..n {
                    b[(t - 36) * 3 + s / 8] |= 1 << (s % 8);
                }
            }
            self.put(53, 0, &b);
        }
        self.put(18, 0, &h);
        self.mark(18, 0, true);
        self.mark(18, 1, true);
    }

    // MARK: Sectors

    pub fn sectors(&self, track: usize) -> usize {
        if self.kind == Kind::D81 {
            return 40;
        }
        match if self.kind == Kind::D71 && track > 35 { track - 35 } else { track } {
            ..=17 => 21,
            18..=24 => 19,
            25..=30 => 18,
            _ => 17,
        }
    }
    fn offset(&self, track: u8, sector: u8) -> Option<usize> {
        let (t, s) = (track as usize, sector as usize);
        if t == 0 || t > self.tracks || s >= self.sectors(t) {
            return None;
        }
        let at = ((1..t).map(|t| self.sectors(t)).sum::<usize>() + s) * 256;
        (at + 256 <= self.image.len()).then_some(at)
    }
    pub fn sector(&self, track: u8, sector: u8) -> Option<&[u8]> {
        self.offset(track, sector).map(|at| &self.image[at..at + 256])
    }
    /// What the D64 says is wrong with one, as DOS's error number, if anything.
    pub fn error(&self, track: u8, sector: u8) -> Option<u8> {
        let e = *self.errors.get(self.offset(track, sector)? / 256)?;
        [20, 21, 22, 23, 24, 25, 26, 27, 28, 29].get((e as usize).wrapping_sub(2)).copied()
    }
    pub fn put(&mut self, track: u8, sector: u8, d: &[u8]) -> bool {
        let Some(at) = self.offset(track, sector) else { return false };
        self.image[at..at + 256].copy_from_slice(d);
        if let Some(e) = self.errors.get_mut(at / 256) {
            *e = 1;
        }
        if self.kind == Kind::G64 {
            let r = &mut self.raw[(track as usize - 1) * 2];
            if !gcr::write(&mut r.0, track, sector, d) {
                return false;
            }
        }
        self.writes += 1;
        true
    }

    /// A track as it goes past the head; `half` counts from track 1's 0 in half tracks. And its speed.
    pub fn gcr(&self, half: usize) -> (Vec<u8>, u8) {
        let t = half / 2 + 1;
        if self.kind == Kind::G64 {
            let r = &self.raw[half.min(83)];
            return (r.0.clone(), if r.1 < 4 { r.1 as u8 } else { gcr::zone(t) });
        }
        if half % 2 == 1 || t > self.tracks.min(42) || self.kind == Kind::D81 {
            return (vec![], gcr::zone(t));
        }
        let n = self.sectors(t);
        let l: Vec<(&[u8], u8)> = (0..n as u8).map(|s| (self.sector(t as u8, s).unwrap(), self.offset(t as u8, s).and_then(|o| self.errors.get(o / 256)).copied().unwrap_or(1))).collect();
        (gcr::track(t as u8, &l, self.id()), gcr::zone(t))
    }
    /// The same, written back.
    pub fn set_gcr(&mut self, half: usize, d: &[u8], speed: u8) {
        let t = half / 2 + 1;
        if self.kind == Kind::G64 {
            self.raw[half.min(83)] = (d.to_vec(), speed as u32);
            if half % 2 == 0 {
                self.decode(t);
            }
            self.writes += 1;
        } else if half % 2 == 0 {
            for (s, d, _) in gcr::sectors(d, t as u8) {
                if self.sector(t as u8, s).is_some_and(|was| was != d) {
                    self.put(t as u8, s, &d);
                }
            }
        }
    }

    // MARK: Files

    fn directory(&self) -> (u8, u8) {
        if self.kind == Kind::D81 { (40, 3) } else { (18, 1) }
    }
    pub fn id(&self) -> [u8; 2] {
        let (t, at) = if self.kind == Kind::D81 { (40, 22) } else { (18, 0xA2) };
        self.sector(t, 0).map_or([b'0'; 2], |b| [b[at], b[at + 1]])
    }
    /// Its name, and the five characters after it.
    pub fn title(&self) -> (Vec<u8>, Vec<u8>) {
        let (t, at) = if self.kind == Kind::D81 { (40, 4) } else { (18, 0x90) };
        self.sector(t, 0).map_or((vec![], vec![]), |b| (b[at..at + 16].to_vec(), b[at + 18..at + 23].to_vec()))
    }

    /// A chain of sectors, stopping if it goes round.
    fn chain(&self, mut at: (u8, u8)) -> Vec<(u8, u8)> {
        let mut out = vec![];
        while let Some(b) = self.sector(at.0, at.1) {
            if out.contains(&at) {
                break;
            }
            out.push(at);
            at = (b[0], b[1]);
        }
        out
    }

    pub fn files(&self) -> Vec<File> {
        let mut out = vec![];
        for (t, s) in self.chain(self.directory()) {
            let b = self.sector(t, s).unwrap();
            for i in 0..8 {
                let e = &b[i * 32..i * 32 + 32];
                if e[2] == 0 {
                    continue;
                }
                let name = e[5..21].iter().take_while(|c| **c != 0xA0).copied().collect();
                out.push(File { name, kind: (e[2] & 7).min(4), locked: e[2] & 0x40 != 0, open: e[2] & 0x80 == 0, blocks: u16::from_le_bytes([e[30], e[31]]), start: (e[3], e[4]), entry: (t, s, i as u8), record: e[23] });
            }
        }
        out
    }
    pub fn find(&self, pattern: &[u8]) -> Option<File> {
        self.files().into_iter().find(|f| f.kind != 0 && matches(pattern, &f.name))
    }

    pub fn read(&self, f: &File) -> Vec<u8> {
        let mut out = vec![];
        for (t, s) in self.chain(f.start) {
            let b = self.sector(t, s).unwrap();
            out.extend(if b[0] == 0 { &b[2..(b[1] as usize + 1).clamp(2, 256)] } else { &b[2..] });
        }
        out
    }

    /// Where a track's free sectors are noted: its sector, and where in it the count and the bits are.
    fn map(&self, t: usize) -> Option<((u8, u8), usize, (u8, u8), usize)> {
        Some(match self.kind {
            Kind::D81 => {
                let s = (40, 1 + (t > 40) as u8);
                let at = 16 + (t - 1) % 40 * 6;
                (s, at, s, at + 1)
            }
            Kind::D71 if t > 35 => ((18, 0), 0xDD + t - 36, (53, 0), (t - 36) * 3),
            _ if t <= 35 => ((18, 0), t * 4, (18, 0), t * 4 + 1),
            // (Beyond track 35 there's no agreed place.)
            _ => return None,
        })
    }
    fn is_free(&self, t: usize, s: usize) -> bool {
        self.map(t).is_some_and(|(_, _, b, at)| self.sector(b.0, b.1).is_some_and(|b| b[at + s / 8] >> (s % 8) & 1 != 0))
    }
    /// Marks a sector used, or free.
    pub fn mark(&mut self, t: u8, s: u8, used: bool) {
        if self.is_free(t as usize, s as usize) != used {
            return;
        }
        let Some((c, count, b, at)) = self.map(t as usize) else { return };
        let mut m = self.sector(b.0, b.1).unwrap().to_vec();
        m[at + s as usize / 8] ^= 1 << (s % 8);
        self.put(b.0, b.1, &m);
        let mut m = self.sector(c.0, c.1).unwrap().to_vec();
        m[count] = if used { m[count].wrapping_sub(1) } else { m[count].wrapping_add(1) };
        self.put(c.0, c.1, &m);
    }
    pub fn free(&self) -> usize {
        let dir = self.directory().0 as usize;
        (1..=self.tracks).filter(|t| *t != dir).filter_map(|t| self.map(t)).map(|(c, at, ..)| self.sector(c.0, c.1).map_or(0, |b| b[at] as usize)).sum()
    }

    /// The next free sector: near the one before, or if there isn't one near the directory.
    pub fn allocate(&mut self, after: Option<(u8, u8)>) -> Option<(u8, u8)> {
        let dir = self.directory().0 as usize;
        let skip = if self.kind == Kind::D81 { 1 } else { 10 };
        let first = after.map_or(dir, |a| a.0 as usize);
        // Outwards from the directory: on the same side first, then the other.
        let order: Vec<usize> = if after.is_some() && first != dir {
            let same: Vec<usize> = if first < dir { (1..=first).rev().collect() } else { (first..=self.tracks).collect() };
            let other: Vec<usize> = if first < dir { (dir + 1..=self.tracks).chain(first + 1..dir).collect() } else { (1..dir).rev().chain(dir + 1..first).collect() };
            [same, other].concat()
        } else {
            (1..self.tracks).flat_map(|d| [dir.wrapping_sub(d), dir + d]).filter(|t| (1..=self.tracks).contains(t)).collect()
        };
        for t in order {
            let n = self.sectors(t);
            let from = after.filter(|a| a.0 as usize == t).map_or(0, |a| a.1 as usize + skip);
            if let Some(s) = (0..n).map(|i| (from + i) % n).find(|s| self.is_free(t, *s)) {
                self.mark(t as u8, s as u8, true);
                return Some((t as u8, s as u8));
            }
        }
        None
    }

    /// A new entry in the directory.
    pub fn enter(&mut self, f: &File) -> Result<(u8, u8, u8), String> {
        let dir = self.chain(self.directory());
        let mut place = None;
        for (t, s) in &dir {
            let b = self.sector(*t, *s).unwrap();
            if let Some(i) = (0..8).find(|i| b[i * 32 + 2] == 0) {
                place = Some((*t, *s, i as u8));
                break;
            }
        }
        let (t, s, i) = match place {
            Some(p) => p,
            None => {
                let (t, last) = *dir.last().ok_or("The disc has no directory.")?;
                let n = self.sectors(t as usize);
                let s = (0..n).map(|i| (last as usize + 3 + i) % n).find(|s| self.is_free(t as usize, *s)).ok_or("The directory’s full.")? as u8;
                self.mark(t, s, true);
                let mut b = self.sector(t, last).unwrap().to_vec();
                (b[0], b[1]) = (t, s);
                self.put(t, last, &b);
                let mut b = [0u8; 256];
                b[1] = 0xFF;
                self.put(t, s, &b);
                (t, s, 0)
            }
        };
        self.update(&File { entry: (t, s, i), ..f.clone() });
        Ok((t, s, i))
    }
    /// Writes an entry again.
    pub fn update(&mut self, f: &File) {
        let (t, s, i) = f.entry;
        let Some(b) = self.sector(t, s) else { return };
        let mut b = b.to_vec();
        let e = &mut b[i as usize * 32..][..32];
        e[2..].fill(0);
        e[2] = f.kind | if f.open { 0 } else { 0x80 } | if f.locked { 0x40 } else { 0 };
        (e[3], e[4], e[23]) = (f.start.0, f.start.1, f.record);
        e[5..21].fill(0xA0);
        for (to, c) in e[5..21].iter_mut().zip(&f.name) {
            *to = *c;
        }
        e[30..32].copy_from_slice(&f.blocks.to_le_bytes());
        self.put(t, s, &b);
    }

    pub fn delete(&mut self, f: &File) {
        for (t, s) in self.chain(f.start) {
            self.mark(t, s, false);
        }
        let (t, s, i) = f.entry;
        let mut b = self.sector(t, s).unwrap().to_vec();
        b[i as usize * 32 + 2] = 0;
        self.put(t, s, &b);
    }

    /// Marks every sector a file uses, and no others. Files that were never finished go.
    pub fn validate(&mut self) {
        for f in self.files() {
            if f.open {
                self.delete(&f);
            }
        }
        let dir = self.directory();
        let mut used: Vec<(u8, u8)> = self.chain(dir);
        used.extend((0..if self.kind == Kind::D81 { 3 } else { 1 }).map(|s| (dir.0, s)));
        for f in self.files() {
            used.extend(self.chain(f.start));
        }
        for t in 1..=self.tracks {
            for s in 0..self.sectors(t) {
                let taken = self.kind == Kind::D71 && t == 53 || used.contains(&(t as u8, s as u8));
                self.mark(t as u8, s as u8, taken);
            }
        }
    }

    /// Writes a file whole, in place of any with its name.
    pub fn write(&mut self, name: &[u8], kind: u8, d: &[u8]) -> Result<(), String> {
        if name.is_empty() {
            return Err("It needs a name.".into());
        }
        let old = self.files().into_iter().find(|f| f.kind != 0 && f.name == name);
        let need = d.len().div_ceil(254).max(1);
        if need > self.free() + old.as_ref().map_or(0, |f| f.blocks as usize) {
            return Err("There isn’t room on the disc.".into());
        }
        if let Some(f) = old {
            self.delete(&f);
        }
        let first = self.allocate(None).ok_or("There isn’t room on the disc.")?;
        let (mut at, mut n) = (first, 0);
        let mut chunks = d.chunks(254).peekable();
        loop {
            let c = chunks.next().unwrap_or(&[]);
            let mut b = [0u8; 256];
            b[2..2 + c.len()].copy_from_slice(c);
            n += 1;
            if chunks.peek().is_none() {
                (b[0], b[1]) = (0, (c.len() + 1) as u8);
                self.put(at.0, at.1, &b);
                break;
            }
            let next = self.allocate(Some(at)).ok_or("There isn’t room on the disc.")?;
            (b[0], b[1]) = next;
            self.put(at.0, at.1, &b);
            at = next;
        }
        self.enter(&File { name: name.to_vec(), kind, locked: false, open: false, blocks: n, start: first, entry: (0, 0, 0), record: 0 })?;
        Ok(())
    }

    /// What LOAD"$" gives: the directory as a BASIC program.
    pub fn listing(&self, pattern: &[u8]) -> Vec<u8> {
        let mut out = vec![1, 4];
        let mut line = |n: u16, t: &[u8]| {
            out.extend([1, 1]);
            out.extend(n.to_le_bytes());
            out.extend(t);
            out.push(0);
        };
        let (name, id) = self.title();
        let clean = |v: &[u8]| v.iter().map(|c| if *c == 0xA0 { b' ' } else { *c }).collect::<Vec<u8>>();
        line(0, &[b"\x12\"", &clean(&name)[..], b"\" ", &clean(&id)].concat());
        for f in self.files() {
            if !pattern.is_empty() && !matches(pattern, &f.name) {
                continue;
            }
            let mut t = vec![b' '; if f.blocks < 10 { 3 } else if f.blocks < 100 { 2 } else { 1 }];
            t.push(b'"');
            t.extend(&f.name);
            t.push(b'"');
            t.extend(vec![b' '; 16usize.saturating_sub(f.name.len())]);
            t.push(if f.open { b'*' } else { b' ' });
            t.extend(KINDS[f.kind as usize].to_uppercase().bytes());
            t.push(if f.locked { b'<' } else { b' ' });
            t.resize(27.max(t.len()), b' ');
            line(f.blocks, &t);
        }
        line(self.free().min(65535) as u16, b"BLOCKS FREE.             ");
        out.extend([0, 0]);
        out
    }
}

/// A file from another emulator that keeps a file's own name with it: the name, kind and bytes.
pub fn from_p00(d: &[u8]) -> Option<(Vec<u8>, &[u8])> {
    (d.len() > 26 && d.starts_with(b"C64File\0")).then(|| (d[8..24].iter().take_while(|c| **c != 0).copied().collect(), &d[26..]))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn keeps_files() {
        for kind in [Kind::D64, Kind::D71, Kind::D81] {
            let mut d = Disc::blank(kind, "test disc", "ab");
            let free = d.free();
            assert_eq!(free, match kind { Kind::D64 => 664, Kind::D71 => 1328, _ => 3160 });
            let big: Vec<u8> = (0..100_000).map(|i| (i * 13 >> 3) as u8).collect();
            d.write(b"BIG", 2, &big).unwrap();
            for i in 0..20 {
                d.write(format!("F{i}").as_bytes(), 1, &vec![i; i as usize * 100]).unwrap();
            }
            let e = Disc::open(&d.save()).unwrap();
            assert_eq!(e.files().len(), 21);
            assert_eq!(e.read(&e.find(b"BI*").unwrap()), big);
            assert_eq!(e.read(&e.find(b"F?9").unwrap()), vec![19; 1900]);
            for f in e.files() {
                d.delete(&f);
            }
            assert_eq!(d.free(), free);
        }
    }
    #[test]
    fn a_g64_is_the_same_disc() {
        let mut d = Disc::blank(Kind::D64, "test disc", "ab");
        d.write(b"HELLO", 2, &[7; 5000]).unwrap();
        let raw = (0..84).map(|h| { let (t, s) = d.gcr(h); (t, s as u32) }).collect();
        let mut g = Disc { kind: Kind::G64, raw, ..d.clone() };
        g.write(b"MORE", 2, &[9; 700]).unwrap();
        let g = Disc::open(&g.save()).unwrap();
        assert_eq!((g.kind, g.tracks), (Kind::G64, 35));
        assert_eq!((g.read(&g.find(b"HELLO").unwrap()), g.read(&g.find(b"MORE").unwrap())), (vec![7; 5000], vec![9; 700]));
    }
}
