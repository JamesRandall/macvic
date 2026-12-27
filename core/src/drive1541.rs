//! A whole 1541: its own 6502, two 6522s, and the head over the disc, for when there's a ROM for it.

use crate::cpu::{self, Cpu};
use crate::disc::Disc;
use crate::iec::Lines;
use crate::state::{State, Sync};
use crate::via::Via;
use std::sync::Arc;

pub struct Board {
    pub rom: Arc<Vec<u8>>,
    pub ram: Vec<u8>,
    pub via: [Via; 2],
    /// Its own cycles.
    pub now: u64,
    device: u8,
    /// What the rest of the bus is doing, and what it does to it: now, and from a moment that hasn't quite come.
    lines: Lines,
    out: Lines,
    out_next: Lines,
    out_at: u64,
    history: u32,
    so: bool,
    // The disc.
    pub half: u8,
    track: Vec<u8>,
    speed: u8,
    place: u32,
    quarter: u8,
    shift: u16,
    bits: u8,
    read_byte: u8,
    write_byte: u8,
    was_writing: bool,
    dirty: bool,
    protected: bool,
    present: bool,
    /// The disc's being changed: how long till it's in.
    changing: u32,
    pub steps: u32,
}

impl Board {
    fn motor(&self) -> bool {
        self.via[1].orb & self.via[1].ddrb & 4 != 0
    }
    fn led(&self) -> bool {
        self.via[1].orb & self.via[1].ddrb & 8 != 0
    }
    fn syncing(&self) -> bool {
        self.shift & 0x3FF == 0x3FF && !self.writing()
    }
    fn writing(&self) -> bool {
        self.via[1].pcr & 0xE0 == 0xC0
    }
    fn pins(&self) -> [(u8, u8); 2] {
        let l = self.lines;
        let o = self.outputs();
        let serial = (l.data | o.data) as u8 | ((l.clk | o.clk) as u8) << 2 | self.device << 5 | (l.atn as u8) << 7;
        let shut = self.changing > 0 || self.protected;
        let [one, two] = &self.via;
        [(one.port_a(), serial), (self.read_byte & !two.ddra | two.ora & two.ddra, 0x6F | (!shut as u8) << 4 | (!self.syncing() as u8) << 7)]
    }
    /// What its latches say it's pulling.
    fn outputs(&self) -> Lines {
        let v = self.via[0].orb & self.via[0].ddrb;
        let ack = v & 16 != 0;
        Lines { atn: false, clk: v & 8 != 0, data: v & 2 != 0 || ack != self.lines.atn }
    }
    fn update(&mut self) {
        let o = self.outputs();
        if o != self.out_next {
            // (One change in an instruction, so the last must be due.)
            (self.out, self.out_next, self.out_at) = (self.out_next, o, self.now);
        }
    }

    #[inline(always)]
    fn tick(&mut self) {
        self.now += 1;
        self.via[0].tick();
        self.via[1].tick();
        if self.changing > 0 {
            self.changing -= 1;
        }
        if self.via[1].orb & 4 != 0 {
            self.spin();
        }
        self.history = self.history << 1 | (self.via[0].irq() || self.via[1].irq()) as u32;
    }

    /// The disc turns: a quarter of a microsecond four times.
    fn spin(&mut self) {
        self.quarter += 4;
        let bit = 16 - (self.via[1].orb >> 5 & 3);
        if self.quarter < bit {
            return;
        }
        self.quarter -= bit;
        let n = self.track.len() as u32 * 8;
        let writing = self.writing();
        if self.was_writing && !writing {
            self.dirty = true;
        }
        self.was_writing = writing;
        if n > 0 {
            self.place = (self.place + 1) % n;
        }
        let (at, mask) = (self.place as usize / 8, 0x80u8 >> (self.place % 8));
        if writing {
            if n > 0 && !self.protected {
                let on = self.write_byte >> (7 - self.bits) & 1 != 0;
                self.track[at] = self.track[at] & !mask | if on { mask } else { 0 };
            }
            self.shift = 0;
        } else {
            let on = n > 0 && self.present && self.changing == 0 && self.track[at] & mask != 0;
            self.shift = self.shift << 1 | on as u16;
            if self.shift & 0x3FF == 0x3FF {
                self.bits = 0;
                return;
            }
        }
        self.bits += 1;
        if self.bits == 8 {
            self.bits = 0;
            self.read_byte = self.shift as u8;
            self.write_byte = self.via[1].ora;
            // Byte ready: the processor's V flag, if it's asked for.
            if self.via[1].pcr & 0xE != 0xC {
                self.so = true;
                let b = self.read_byte;
                self.via[1].set_ca1(false, b);
                self.via[1].set_ca1(true, b);
            }
        }
    }

    fn peek(&self, a: u16) -> u8 {
        if a & 0x8000 != 0 {
            return self.rom[a as usize & 0x3FFF];
        }
        let p = self.pins();
        match a & 0x1C00 {
            0x1800 => self.via[0].peek(a, p[0].0, p[0].1),
            0x1C00 => self.via[1].peek(a, p[1].0, p[1].1),
            0x0000 | 0x0400 => self.ram[a as usize & 0x7FF],
            _ => (a >> 8) as u8,
        }
    }
}

impl cpu::Bus for Board {
    fn read(&mut self, a: u16) -> u8 {
        self.tick();
        if a & 0x9800 == 0x1800 {
            let n = (a >> 10 & 1) as usize;
            let p = self.pins()[n];
            return self.via[n].read(a, p.0, p.1);
        }
        self.peek(a)
    }
    fn write(&mut self, a: u16, v: u8) {
        self.tick();
        match a & 0x9C00 {
            0x1800 => {
                self.via[0].write(a, v);
                self.update();
            }
            0x1C00 => {
                let was = self.via[1].orb & 3;
                self.via[1].write(a, v);
                let now = self.via[1].orb & 3;
                if now != was {
                    self.head(was, now);
                }
            }
            0x0000 | 0x0400 => self.ram[a as usize & 0x7FF] = v,
            _ => {}
        }
    }
    fn waiting(&self, ago: u32) -> (bool, bool) {
        (self.history >> ago & 1 != 0, false)
    }
    fn take_nmi(&mut self) {}
}
impl Board {
    fn head(&mut self, was: u8, now: u8) {
        let half = match now.wrapping_sub(was) & 3 {
            1 => (self.half + 1).min(83),
            3 => self.half.saturating_sub(1),
            _ => return,
        };
        self.steps = self.steps.wrapping_add(1);
        if half != self.half {
            // (Marks it for whoever has the disc to change the track.)
            self.half = half;
        }
    }
}

pub struct Drive {
    pub cpu: Cpu,
    pub board: Board,
    /// The half track that's in the buffer.
    loaded: u8,
    part: u32,
}

impl Drive {
    pub fn new(rom: Arc<Vec<u8>>, device: u8) -> Drive {
        let board = Board {
            rom, ram: vec![0; 2048], via: Default::default(), now: 0, device: device & 3, lines: Lines::default(), out: Lines::default(), out_next: Lines::default(), out_at: 0, history: 0, so: false,
            half: 34, track: vec![], speed: 0, place: 0, quarter: 0, shift: 0, bits: 0, read_byte: 0, write_byte: 0, was_writing: false, dirty: false, protected: false, present: false, changing: 0, steps: 0,
        };
        let mut d = Drive { cpu: Cpu::default(), board, loaded: 255, part: 0 };
        d.cpu.reset();
        d
    }
    pub fn reset(&mut self) {
        self.cpu.reset();
        self.board.via.iter_mut().for_each(|v| v.reset());
        self.board.update();
    }
    pub fn insert(&mut self, disc: &Option<Arc<Disc>>) {
        (self.loaded, self.board.dirty) = (255, false);
        self.board.changing = if disc.is_some() { 400_000 } else { 0 };
        self.fetch(disc);
    }
    fn fetch(&mut self, disc: &Option<Arc<Disc>>) {
        let b = &mut self.board;
        self.loaded = b.half;
        let was = b.track.len() as u64;
        (b.track, b.speed) = disc.as_ref().map_or((vec![], 0), |d| d.gcr(b.half as usize));
        b.place = if was > 0 { (b.place as u64 * b.track.len() as u64 / was) as u32 } else { 0 };
        (b.protected, b.present) = (disc.as_ref().is_some_and(|d| d.protected), disc.is_some());
    }
    /// What's been written goes to the disc.
    fn flush(&mut self, disc: &mut Option<Arc<Disc>>) {
        if std::mem::take(&mut self.board.dirty) {
            if let Some(d) = disc {
                let speed = self.board.via[1].orb >> 5 & 3;
                Arc::make_mut(d).set_gcr(self.loaded as usize, &self.board.track, speed);
            }
        }
    }

    /// What it's pulling, as of now.
    #[inline(always)]
    pub fn lines(&self, now: u64) -> Lines {
        let b = &self.board;
        if now >= b.out_at { b.out_next } else { b.out }
    }
    /// Its own time, for one of the Vic's.
    #[inline(always)]
    pub fn now(&self) -> u64 {
        self.board.now
    }

    /// One of the Vic's cycles goes by. (Its clock's a round million.)
    #[inline(always)]
    pub fn tick(&mut self, target: &mut u64, hz: u32, l: Lines, disc: &mut Option<Arc<Disc>>) {
        self.part += 1_000_000;
        while self.part >= hz {
            self.part -= hz;
            *target += 1;
        }
        if self.board.lines != l {
            let atn = self.board.lines.atn != l.atn;
            self.board.lines = l;
            if atn {
                self.board.via[0].set_ca1(l.atn, 0xFF);
                self.board.update();
            }
        }
        while self.board.now < *target {
            self.cpu.step(&mut self.board);
            if std::mem::take(&mut self.board.so) {
                self.cpu.p |= cpu::V;
            }
            if self.board.dirty {
                self.flush(disc);
            }
            if self.loaded != self.board.half {
                if self.board.was_writing {
                    self.board.dirty = true;
                    self.board.was_writing = false;
                    self.flush(disc);
                }
                self.fetch(disc);
            }
        }
    }

    pub fn led(&self) -> bool {
        self.board.led()
    }
    pub fn motor(&self) -> bool {
        self.board.motor()
    }
    pub fn writing(&self) -> bool {
        self.motor() && self.board.writing()
    }
    /// The track the head's over, as people count them.
    pub fn track(&self) -> f32 {
        1.0 + self.board.half as f32 / 2.0
    }
}

impl Sync for Drive {
    fn sync(&mut self, s: &mut State) {
        self.cpu.sync(s);
        self.loaded.sync(s);
        self.part.sync(s);
        let b = &mut self.board;
        s.bytes(&mut b.ram);
        b.via.sync(s);
        for x in [&mut b.now, &mut b.out_at] {
            x.sync(s);
        }
        for x in [&mut b.lines, &mut b.out, &mut b.out_next] {
            x.sync(s);
        }
        for x in [&mut b.device, &mut b.half, &mut b.speed, &mut b.quarter, &mut b.bits, &mut b.read_byte, &mut b.write_byte] {
            x.sync(s);
        }
        for x in [&mut b.so, &mut b.was_writing, &mut b.dirty, &mut b.protected, &mut b.present] {
            x.sync(s);
        }
        for x in [&mut b.history, &mut b.place, &mut b.changing, &mut b.steps] {
            x.sync(s);
        }
        b.shift.sync(s);
        s.vec(&mut b.track, 1 << 16);
        if s.loading() {
            b.place = b.place.checked_rem(b.track.len() as u32 * 8).unwrap_or(0);
            b.half = b.half.min(83);
            b.bits &= 7;
        }
    }
}
