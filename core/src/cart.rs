//! Cartridges. Most are plain ROM somewhere in the address space, from a CRT file or a raw image of each part.
//! The modern ones have flash memory, RAM of their own, and registers to move them about with.

use crate::state::{State, Sync};
use std::sync::Arc;

const HEAD: &[u8] = b"VIC20 CARTRIDGE ";
const MEGA: u16 = 1;
const BEHR: u16 = 2;
const PLUGIN: u16 = 3;
const ULTIMEM: u16 = 4;
const FINAL: u16 = 5;
pub const KINDS: [(u16, &str); 6] = [(0, "Plain"), (MEGA, "Mega-Cart"), (BEHR, "Behr Bonz"), (PLUGIN, "Vic Flash Plugin"), (ULTIMEM, "UltiMem"), (FINAL, "Final Expansion 3")];
/// What the KERNAL looks for at $A004 to start one by itself.
pub const SIGN: [u8; 5] = [0x41, 0x30, 0xC3, 0xC2, 0xCD];

/// How the UltiMem's registers start, and which bits of them there are.
const ULTIMEM_START: [u8; 17] = [6, 0, 64, 0x11, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 0, 0, 0];

#[derive(Clone)]
pub struct Cart {
    pub kind: u16,
    pub name: String,
    /// A plain one's is all 64K, with a bit in `pages` for each K it's really in.
    rom: Arc<Vec<u8>>,
    pages: u64,
    ram: Vec<u8>,
    regs: [u8; 17],
    /// The Mega-Cart's outputs are on, or the Final Expansion's registers are locked.
    flag: bool,
    /// It wants the processor to start again.
    pub reset_wanted: bool,
    pub bank: u16,
    /// Flash memory being programmed: how far through the commands.
    step: u8,
    flashed: bool,
    pub writes: u64,
}

impl Cart {
    fn blank(kind: u16, rom: Vec<u8>) -> Cart {
        let ram = match kind { MEGA => 0xA000, PLUGIN => 0x8000, ULTIMEM => 1 << 20, FINAL => 1 << 19, _ => 0 };
        let mut c = Cart { kind, name: String::new(), rom: Arc::new(rom), pages: 0, ram: vec![0; ram], regs: [0; 17], flag: false, reset_wanted: false, bank: 0, step: 0, flashed: false, writes: 0 };
        c.reset();
        c
    }
    pub fn is(d: &[u8]) -> bool {
        d.starts_with(HEAD) || Cart::raw_address(d).is_some()
    }
    /// Where a raw image says it goes, with a load address in front or without: only if it's sure to be a cartridge.
    pub fn raw_address(d: &[u8]) -> Option<(u16, usize)> {
        let sign = |at: usize| d.get(at..at + 5) == Some(&SIGN);
        match d.len() {
            n if n & 0x3FF == 2 && n <= 0x6002 => {
                let a = u16::from_le_bytes([d[0], d[1]]);
                (a == 0xA000 && sign(6) || a >= 0x2000 && a <= 0x8000 && a as usize + n - 2 == 0xC000).then_some((a, 2))
            }
            0x0800 | 0x1000 | 0x2000 if sign(4) => Some((0xA000, 0)),
            0x4000 if sign(0x2004) => Some((Cart::guess(&d[..0x2000], &d[0x2000..]), 0)),
            _ => None,
        }
    }
    /// The first 8K of a 16K one could be in any of three places. The one its code uses most is it.
    fn guess(low: &[u8], high: &[u8]) -> u16 {
        let mut n = [0; 4];
        for d in [low, high] {
            for w in d.windows(3).filter(|w| matches!(w[0], 0x20 | 0x4C | 0xBD | 0xAD | 0xB9)) {
                if let b @ 1..=3 = w[2] >> 5 {
                    n[b as usize] += 1;
                }
            }
        }
        (1..4u16).rev().max_by_key(|b| n[*b as usize]).unwrap() << 13
    }

    pub fn open(d: &[u8]) -> Result<Cart, String> {
        if !d.starts_with(HEAD) {
            // The modern ones' whole memories.
            match d.len() {
                0x8_0000 => return Ok(Cart::blank(FINAL, d.to_vec())),
                0x20_0000 => return Ok(Cart::blank(MEGA, d.to_vec())),
                0x40_0000 => return Ok(Cart::blank(PLUGIN, d.to_vec())),
                0x80_0000 => return Ok(Cart::blank(ULTIMEM, d.to_vec())),
                _ => {}
            }
            let (a, skip) = Cart::raw_address(d).ok_or("That isn’t a VIC-20 cartridge, or it doesn’t say where it goes.")?;
            let mut c = Cart::blank(0, vec![0xFF; 0x10000]);
            if d.len() == 0x4000 {
                c.add(a, &d[..0x2000])?;
                c.add(0xA000, &d[0x2000..])?;
            } else {
                c.add(a, &d[skip..])?;
            }
            return Ok(c);
        }
        let bad = "That cartridge’s file is damaged.";
        let be = |at: usize, n: usize| d.get(at..at + n).map(|b| b.iter().fold(0usize, |v, b| v << 8 | *b as usize)).ok_or(bad);
        let kind = be(0x16, 2)? as u16;
        if !KINDS.iter().any(|k| k.0 == kind) {
            return Err(format!("That cartridge is of a kind MacVic doesn’t know (number {kind})."));
        }
        let mut c = Cart::blank(kind, if kind == 0 { vec![0xFF; 0x10000] } else { vec![] });
        let mut at = be(0x10, 4)?.max(0x40);
        let mut all = vec![];
        while at + 16 <= d.len() && d[at..].starts_with(b"CHIP") {
            let (len, load, size) = (be(at + 4, 4)?, be(at + 12, 2)?, be(at + 14, 2)?);
            let data = d.get(at + 16..at + 16 + size).ok_or(bad)?;
            at = at.checked_add(len.max(16 + size)).ok_or(bad)?;
            if kind == 0 {
                c.add(load as u16, data)?;
            } else {
                all.extend(data);
                if all.len() > 16 << 20 {
                    return Err(bad.into());
                }
            }
        }
        if kind == 0 && c.pages == 0 || kind != 0 && all.is_empty() {
            return Err("There’s nothing in that cartridge.".into());
        }
        if kind != 0 {
            let full = match kind { MEGA => 0x20_0000, PLUGIN => 0x40_0000, FINAL => 0x8_0000, _ => 0x4000 };
            all.resize(all.len().next_power_of_two().max(full), 0xFF);
            c.rom = Arc::new(all);
        }
        c.name = String::from_utf8_lossy(d.get(0x20..0x40).ok_or(bad)?).trim_matches(['\0', ' ']).to_string();
        Ok(c)
    }

    /// One part of a plain one, at an address: 4K or less at $A000 is there twice.
    pub fn part(address: u16, d: &[u8]) -> Result<Cart, String> {
        let mut c = Cart::blank(0, vec![0xFF; 0x10000]);
        c.add(address, d)?;
        Ok(c)
    }
    pub fn add(&mut self, address: u16, d: &[u8]) -> Result<(), String> {
        let (a, end) = (address as usize, address as usize + d.len());
        let fits = a & 0x3FF == 0 && !d.is_empty() && (a >= 0x2000 && end <= 0x8000 || a >= 0xA000 && end <= 0xC000 || a >= 0x400 && end <= 0x1000 || a >= 0x9800 && end <= 0xA000 || a == 0x6000 && end == 0xA000);
        if self.kind != 0 || !fits {
            return Err(format!("A cartridge can’t have {} bytes at ${address:04X}.", d.len()));
        }
        let rom = Arc::make_mut(&mut self.rom);
        // (16K from $6000 is a block at $6000 and one at $A000, all in one file.)
        let parts: Vec<(usize, &[u8])> = if a == 0x6000 && end == 0xA000 { vec![(0x6000, &d[..0x2000]), (0xA000, &d[0x2000..])] } else { vec![(a, d)] };
        for (a, d) in parts {
            let mut copies = vec![a];
            if a == 0xA000 && d.len() <= 0x1000 {
                copies.push(0xB000);
            }
            for a in copies {
                rom[a..a + d.len()].copy_from_slice(d);
                for p in a >> 10..(a + d.len()).div_ceil(0x400) {
                    self.pages |= 1 << p;
                }
            }
        }
        Ok(())
    }
    /// The parts of a set, in one cartridge.
    pub fn merge(&mut self, o: &Cart) -> Result<(), String> {
        if self.kind != 0 || o.kind != 0 || self.pages & o.pages & !(0xF << 44) != 0 {
            return Err("Those aren’t parts of one cartridge.".into());
        }
        let rom = Arc::make_mut(&mut self.rom);
        for p in (0..64).filter(|p| o.pages >> p & 1 != 0) {
            rom[p << 10..(p + 1) << 10].copy_from_slice(&o.rom[p << 10..(p + 1) << 10]);
        }
        self.pages |= o.pages;
        Ok(())
    }

    pub fn kind_name(&self) -> &'static str {
        KINDS.iter().find(|k| k.0 == self.kind).map_or("Unknown", |k| k.1)
    }
    pub fn size(&self) -> usize {
        if self.kind == 0 { (self.pages.count_ones() as usize) << 10 } else { self.rom.len() }
    }
    pub fn banks(&self) -> usize {
        self.size().div_ceil(0x2000)
    }
    /// The addresses it's in, for people to read.
    pub fn places(&self) -> Vec<(u16, u16)> {
        let mut v: Vec<(u16, u16)> = vec![];
        for p in (0..64u32).filter(|p| self.claims(*p as usize)) {
            let (a, e) = ((p << 10) as u16, (p << 10 | 0x3FF) as u16);
            match v.last_mut() {
                Some(l) if l.1.wrapping_add(1) == a => l.1 = e,
                _ => v.push((a, e)),
            }
        }
        v
    }
    /// The KERNAL starts it by itself.
    pub fn starts(&self) -> bool {
        (0..5).all(|i| self.read(0xA004 + i) == Some(SIGN[i as usize]))
    }
    pub fn has_button(&self) -> bool {
        self.kind == MEGA
    }
    pub fn is_flash(&self) -> bool {
        self.kind >= PLUGIN
    }
    /// So a state can tell it's the same cartridge.
    pub fn mark(&self) -> u32 {
        self.rom.iter().fold(0x811C_9DC5u32, |h, b| (h ^ *b as u32).wrapping_mul(0x0100_0193))
    }

    /// Off and on again, or the reset button.
    pub fn reset(&mut self) {
        (self.regs, self.flag, self.step, self.reset_wanted) = ([0; 17], false, 0, false);
        match self.kind {
            BEHR | FINAL => self.flag = true,
            PLUGIN => self.regs[1] = 0x40,
            ULTIMEM => self.regs = ULTIMEM_START,
            _ => {}
        }
        self.note_bank();
    }
    /// The reset it asked for itself, which is how some of them start what's been chosen.
    pub fn after_reset(&mut self) {
        self.reset_wanted = false;
        if self.kind == MEGA {
            self.flag = !self.flag;
        }
    }
    fn note_bank(&mut self) {
        self.bank = match self.kind {
            MEGA if !self.flag => 0x7F,
            FINAL => self.regs[0] as u16 & 15,
            PLUGIN => self.regs[0] as u16 | (self.regs[1] as u16 & 1) << 8,
            ULTIMEM => self.regs[14] as u16,
            _ => self.regs[0] as u16,
        };
    }

    /// Whether it may answer in one of the address space's 64 pages of 1K.
    pub fn claims(&self, page: usize) -> bool {
        match self.kind {
            0 => self.pages >> page & 1 != 0,
            BEHR => matches!(page, 8..32 | 39..48),
            _ => matches!(page, 1..4 | 8..32 | 38..48),
        }
    }

    /// Where in its flash or RAM an address is, now: true for RAM, and whether it can be written to.
    fn place(&self, a: u16) -> Option<(bool, usize, bool)> {
        let (at, blk) = (a as usize & 0x1FFF, a >> 13);
        let r = &self.regs;
        match self.kind {
            BEHR => {
                let half = if blk == 1 || blk == 3 { 0x2000 } else { 0 };
                (a < 0x8000 || a >= 0xA000).then_some((false, r[0] as usize * 0x4000 + half + at, false))
            }
            MEGA => {
                let (low, high) = if self.flag { (r[0], r[1]) } else { (0x7F, 0x7F) };
                let both = low & high & 0x80 != 0;
                let write = both && high & 0x40 != 0;
                match a {
                    0..0x1000 => (r[2] != 0).then_some((true, 0x8000 + (at & 0xFFF), true)),
                    0x2000..0x8000 if low & 0x80 == 0 => Some((false, low as usize * 0x2000 + at, false)),
                    0x2000..0x8000 => both.then_some((true, a as usize, write)),
                    0x9800..0xA000 => (r[2] != 0).then_some((true, 0x8000 + at, true)),
                    _ if high & 0x80 == 0 => Some((false, 0x10_0000 + high as usize * 0x2000 + at, false)),
                    _ if low & 0x80 == 0 => Some((false, low as usize * 0x2000 + at, false)),
                    _ => Some((true, at, write)),
                }
            }
            PLUGIN => match (a, r[1] >> 3 & 3) {
                (0..0x1000, 1) => Some((true, 0x2000 + at, true)),
                (0..0x1000, _) => None,
                (0x2000..0x4000, 3) | (0x4000..0x8000, _) => Some((true, a as usize, true)),
                (0xA000.., _) if r[1] & 0x20 != 0 => Some((true, at, r[1] & 0x40 == 0)),
                (0xA000.., _) => Some((false, ((r[0] as usize | (r[1] as usize & 1) << 8) << 13) + at, r[1] & 0x40 == 0)),
                _ => None,
            },
            ULTIMEM => {
                let (how, bank) = match a {
                    0..0x1000 => (r[1] & 3, 4),
                    0x9800..0x9C00 => (r[1] >> 2 & 3, 6),
                    0x9C00..0xA000 => (r[1] >> 4 & 3, 6),
                    0xA000.. => (r[2] >> 6, 14),
                    _ => (r[2] >> (2 * (blk - 1)) & 3, 6 + 2 * blk as usize),
                };
                let to = ((r[bank + 1] as usize) << 21 | (r[bank] as usize) << 13) + at;
                (how != 0).then_some((how > 1, to, how != 2))
            }
            // (Reading and writing can be of different places, which `write` sorts out.)
            FINAL => self.expansion(a, false),
            _ => (self.pages >> (a >> 10) & 1 != 0).then_some((false, a as usize, false)),
        }
    }
    fn expansion(&self, a: u16, write: bool) -> Option<(bool, usize, bool)> {
        let (ra, rb) = (self.regs[0], self.regs[1]);
        let (mode, bank) = (ra >> 5, ra as usize & 15);
        let block = match a { 0..0x1000 => 0, 0xA000.. => 4, 0x2000..0x8000 => a as usize >> 13, _ => return None };
        if rb >> block & 1 != 0 {
            return None;
        }
        let on = ra >> block & 1 != 0;
        let turned = (a as usize & 0x1FFF | block.saturating_sub(1) << 13) ^ (rb as usize & 0x60) << 8;
        if block == 0 {
            return (mode >= 2 && mode < 7).then_some((true, turned, !on || mode == 2 || mode == 5));
        }
        let (ram, b) = match (mode, write) {
            (0, false) => if block == 4 { (false, 0) } else { return None },
            (0, true) => (true, 1),
            (1, _) => (false, bank),
            (2, false) => (false, bank),
            (2, true) => (true, 1),
            (3, false) => if on { (false, 0) } else { (true, 1) },
            (3 | 4, true) => (true, if on { 2 } else { 1 }),
            (4, false) => (true, 1),
            (5, _) => (true, bank),
            (6, false) => (true, if on { 2 } else { 1 }),
            (6, true) => (true, 1),
            _ => return None,
        };
        Some((ram, b << 15 | turned, true))
    }

    /// What's there, or nothing if it isn't answering.
    #[inline(always)]
    pub fn read(&self, a: u16) -> Option<u8> {
        if self.kind == 0 {
            return (self.pages >> (a >> 10) & 1 != 0).then(|| self.rom[a as usize]);
        }
        if (0x9800..0xA000).contains(&a) {
            if let Some(v) = self.register(a) {
                return Some(v);
            }
        }
        let (ram, at, _) = self.place(a)?;
        Some(if ram {
            self.ram[at & (self.ram.len().next_power_of_two() - 1)]
        } else if self.step == 7 {
            // (It's being asked what it is.)
            [1, 0xA4][at & 1]
        } else {
            self.rom[at & (self.rom.len() - 1)]
        })
    }
    fn register(&self, a: u16) -> Option<u8> {
        let r = &self.regs;
        match self.kind {
            PLUGIN if a < 0x9C00 && r[1] & 0x80 == 0 => Some(r[a as usize & 1]),
            FINAL if a >= 0x9C02 && a & 2 != 0 && !self.locked() => Some(r[a as usize & 1]),
            ULTIMEM if a >= 0x9FF0 && r[0] & 0x80 == 0 => Some(r[a as usize & 15]),
            _ => None,
        }
    }
    fn locked(&self) -> bool {
        self.regs[1] & 0x80 != 0 || self.regs[0] >> 5 == 0 && self.flag
    }
    /// Just being read moves some of them along.
    #[inline(always)]
    pub fn touched(&mut self, a: u16) {
        match self.kind {
            FINAL if a >= 0xA000 => self.flag = true,
            ULTIMEM if a >= 0x9F00 && a < 0xA000 && self.regs[0] & 0x80 != 0 => self.unlock(a),
            _ => {}
        }
    }
    /// Three particular addresses, one after another, bring the UltiMem's registers back.
    fn unlock(&mut self, a: u16) {
        self.regs[16] = match (a, self.regs[16]) {
            (0x9F55, 0) => 1,
            (0x9FAA, 1) => 2,
            (0x9F01, 2) => {
                self.regs[0] &= 0x7F;
                0
            }
            _ => 0,
        };
    }

    pub fn write(&mut self, a: u16, v: u8) {
        if self.kind == 0 {
            return;
        }
        if (0x9800..0xA000).contains(&a) && self.set_register(a, v) {
            self.note_bank();
            return;
        }
        if self.kind == FINAL && a >= 0xA000 {
            self.flag = false;
        }
        let to = if self.kind == FINAL { self.expansion(a, true) } else { self.place(a) };
        match to {
            Some((true, at, true)) => {
                let n = self.ram.len().next_power_of_two() - 1;
                self.ram[at & n] = v;
            }
            Some((false, at, true)) => self.program(at, v),
            _ => {}
        }
    }
    /// True if that's all there was to it.
    fn set_register(&mut self, a: u16, v: u8) -> bool {
        let r = &mut self.regs;
        match self.kind {
            BEHR if a >= 0x9C00 => {
                if std::mem::take(&mut self.flag) {
                    (r[0], self.reset_wanted) = (v & 0x7F, true);
                }
            }
            MEGA if a >= 0x9C00 => {
                if r[2] != 0 {
                    self.ram[0x8000 + (a as usize & 0x1FFF)] = v;
                }
                match a & 0x180 {
                    0x080 => r[1] = v,
                    0x100 => r[0] = v,
                    0x180 => (r[0], r[1], r[2]) = (v, v, (v & 1 == 0) as u8),
                    _ => {}
                }
                self.reset_wanted |= a & 0x200 != 0;
            }
            PLUGIN if a < 0x9C00 => {
                if r[1] & 0x80 == 0 {
                    r[a as usize & 1] = if a & 1 != 0 { v & 0xF9 } else { v };
                }
            }
            FINAL if a >= 0x9C00 => {
                if a & 2 != 0 && !self.locked() {
                    self.regs[a as usize & 1] = v;
                }
            }
            ULTIMEM if a >= 0x9F00 && r[0] & 0x80 != 0 => self.unlock(a),
            ULTIMEM if a >= 0x9FF0 => {
                let i = a as usize & 15;
                r[i] = v & match i { 0 => 0xC7, 1 => 0x3F, 3 => 0, i if i > 4 && i & 1 != 0 => 7, _ => 0xFF } | if i == 3 { 0x11 } else { 0 };
                self.reset_wanted |= i == 0 && v & 0x40 != 0;
            }
            _ => return false,
        }
        true
    }

    /// AMD's sort of flash: programming a byte, clearing a sector or the lot, and saying what it is.
    fn program(&mut self, at: usize, v: u8) {
        let n = self.rom.len() - 1;
        let (first, second) = (matches!(at & 0x7FF, 0x555 | 0x556), matches!(at & 0x7FF, 0x2AA | 0x2A9));
        self.step = match (self.step, v) {
            (_, 0xF0) => 0,
            (3, _) => {
                Arc::make_mut(&mut self.rom)[at & n] &= v;
                (self.flashed, self.writes) = (true, self.writes + 1);
                0
            }
            (0 | 4 | 7, 0xAA) if first => if self.step == 4 { 5 } else { 1 },
            (1 | 5, 0x55) if second => self.step + 1,
            (2, 0xA0) if first => 3,
            (2, 0x80) if first => 4,
            (2, 0x90) if first => 7,
            (6, 0x30) => {
                let from = at & n & !0xFFFF;
                let to = (from + 0x1_0000).min(n + 1);
                Arc::make_mut(&mut self.rom)[from..to].fill(0xFF);
                (self.flashed, self.writes) = (true, self.writes + 1);
                0
            }
            (6, 0x10) if first => {
                Arc::make_mut(&mut self.rom).fill(0xFF);
                (self.flashed, self.writes) = (true, self.writes + 1);
                0
            }
            _ => 0,
        };
    }

    /// The cartridge as a CRT, with what's been written to its flash memory.
    pub fn save(&self) -> Vec<u8> {
        let mut out = [HEAD, b"\0\0\0\x40\x02\0"].concat();
        out.extend(self.kind.to_be_bytes());
        out.resize(0x20, 0);
        out.extend(self.name.bytes().take(31));
        out.resize(0x40, 0);
        let mut chip = |bank: usize, load: u16, d: &[u8]| {
            out.extend(b"CHIP");
            out.extend((d.len() as u32 + 16).to_be_bytes());
            out.extend(if self.is_flash() { [0, 2] } else { [0, 0] });
            out.extend((bank as u16).to_be_bytes());
            out.extend(load.to_be_bytes());
            out.extend((d.len() as u16).to_be_bytes());
            out.extend(d);
        };
        if self.kind == 0 {
            for (from, to) in self.places() {
                for a in (from as usize..=to as usize).step_by(0x2000) {
                    chip(0, a as u16, &self.rom[a..(a + 0x2000).min(to as usize + 1)]);
                }
            }
        } else {
            for (i, d) in self.rom.chunks(0x2000).enumerate() {
                chip(i, 0xA000, d);
            }
        }
        out
    }
}

impl Sync for Cart {
    fn sync(&mut self, s: &mut State) {
        s.bytes(&mut self.regs);
        self.flag.sync(s);
        self.reset_wanted.sync(s);
        self.bank.sync(s);
        s.bytes(&mut self.ram);
        self.step.sync(s);
        self.flashed.sync(s);
        self.writes.sync(s);
        if self.flashed {
            s.bytes(&mut Arc::make_mut(&mut self.rom)[..]);
        }
    }
}
