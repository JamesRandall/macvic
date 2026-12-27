//! A VIC-20: the 6502 and everything round it, a cycle at a time.

use crate::cart::Cart;
use crate::cpu::{self, Cpu};
use crate::disc::Disc;
use crate::dos::Dos;
use crate::drive1541::Drive as Real;
use crate::iec::{Devices, Lines, Virtual};
use crate::keys::{self, Keys, NO_KEYS};
use crate::roms::Roms;
use crate::sound::Sound;
use crate::state::{State, Sync};
use crate::tape::{Deck, Tape};
use crate::via::Via;
use crate::video::{self, Memory, Video, PALETTE};
use std::collections::VecDeque;
use std::sync::Arc;

pub const PAL_HZ: u32 = 1_108_405;
pub const NTSC_HZ: u32 = 1_022_727;

/// Where extra memory can go, a bit for each block as Commodore numbered them: 3K at $0400, and 8K at $2000, $4000,
/// $6000 and $A000. (Block 4 is the VIC-I's, the VIAs' and the ROMs'.)
pub const BLOCKS: u8 = 0b10_1111;

/// What it is, and what's plugged into it.
#[derive(Clone, PartialEq)]
pub struct Hardware {
    pub ntsc: bool,
    /// Which blocks of extra memory it has.
    pub blocks: u8,
    /// Whether drives 8 and 9 are there.
    pub drives: [bool; 2],
    /// Use the 1541's own ROM, if there is one.
    pub true_drive: bool,
    pub printer: bool,
}
impl Default for Hardware {
    fn default() -> Self {
        Hardware { ntsc: false, blocks: 0, drives: [true, false], true_drive: true, printer: true }
    }
}
impl Hardware {
    /// K of extra memory.
    pub fn extra(&self) -> u32 {
        (self.blocks & 1) as u32 * 3 + (self.blocks & BLOCKS & !1).count_ones() * 8
    }
}

/// Something watched happened.
#[derive(Clone, Copy, Debug)]
pub struct Access {
    pub address: u16,
    pub value: u8,
    pub was: u8,
    pub write: bool,
}
pub const WATCH_READ: u8 = 1;
pub const WATCH_WRITE: u8 = 2;

#[derive(Default)]
pub struct Watch {
    pub marks: Vec<u8>,
    pub hits: Vec<Access>,
}

/// What answers in each 1K of the address space.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Place {
    Ram,
    Characters,
    /// The VIC-I and the VIAs.
    Chips,
    Colour,
    Basic,
    Kernal,
    Cart,
    Nothing,
}
/// The addresses that share the VIC-I's half of the data bus.
#[inline(always)]
fn shared(a: u16) -> bool {
    a & 0x6000 == 0
}

pub struct Drive {
    pub disc: Option<Arc<Disc>>,
    pub dos: Dos,
    pub real: Option<Box<Real>>,
}

impl Drive {
    /// Call after changing what's on its disc from outside.
    pub fn refresh(&mut self) {
        if let Some(r) = &mut self.real {
            r.insert(&self.disc);
        }
    }
}

pub struct Bus {
    pub now: u64,
    pub ram: Vec<u8>,
    pub colour: Vec<u8>,
    pub roms: Roms,
    /// Which bundled ones it falls back on.
    pub own: Roms,
    pub hardware: Hardware,
    map: [Place; 64],
    /// The last thing on the processor's half of the data bus.
    pub last: u8,
    pub video: Video,
    pub sound: Sound,
    sound_at: u64,
    pub via: [Via; 2],
    pub cart: Option<Cart>,
    /// The cartridge wants to start the processor again.
    restart: bool,
    pub tape: Deck,
    pub drives: [Drive; 2],
    /// The drives' own time.
    drive_now: u64,
    pub serial: Virtual,
    printer: Vec<u8>,
    /// What the host says is held, and what's being typed.
    pub keys: Keys,
    typed: [u8; 8],
    typing: VecDeque<u32>,
    type_wait: u8,
    type_key: u8,
    type_after: u16,
    /// A bit for each cycle just gone: whether an interrupt was asked for.
    irqs: u32,
    nmis: u32,
    nmi_line: bool,
    nmi_wait: bool,
    frame_seen: u32,
    /// What's been printed, and how much ever was.
    pub printed: Vec<u8>,
    pub printed_total: u64,
    pub watch: Option<Box<Watch>>,
    pub tape_sound: bool,
    steps: u32,
    click: f32,
    /// When something last went over the serial bus.
    pub busy_until: u64,
    moved: u32,
}

/// What the virtual devices can reach.
struct Outside<'a> {
    drives: &'a mut [Drive; 2],
    on: [bool; 2],
    printer: bool,
    printed: &'a mut Vec<u8>,
}
impl Outside<'_> {
    fn drive(&mut self, d: u8) -> Option<(&mut Dos, &mut Option<Arc<Disc>>)> {
        let i = (d as usize).wrapping_sub(8);
        (i < 2).then(|| { let d = &mut self.drives[i]; (&mut d.dos, &mut d.disc) })
    }
}
impl Devices for Outside<'_> {
    fn present(&self, d: u8) -> bool {
        d == 4 && self.printer || matches!(d, 8 | 9) && self.on[d as usize - 8]
    }
    fn open(&mut self, d: u8, ch: usize, name: &[u8]) {
        if let Some((dos, disc)) = self.drive(d) {
            dos.open(disc, ch, name);
        }
    }
    fn close(&mut self, d: u8, ch: usize) {
        if let Some((dos, disc)) = self.drive(d) {
            dos.close(disc, ch);
        }
    }
    fn write(&mut self, d: u8, ch: usize, v: u8) {
        match self.drive(d) {
            Some((dos, _)) => dos.write(ch, v),
            None => self.printed.extend([ch as u8, v]),
        }
    }
    fn done(&mut self, d: u8, ch: usize) {
        if let Some((dos, disc)) = self.drive(d) {
            dos.done(disc, ch);
        }
    }
    fn read(&mut self, d: u8, ch: usize) -> Option<(u8, bool)> {
        self.drive(d)?.0.read(ch)
    }
}

impl Bus {
    fn new(roms: Roms) -> Bus {
        let drive = || Drive { disc: None, dos: Dos::default(), real: None };
        Bus {
            now: 0, ram: vec![0; 0x10000], colour: vec![0; 0x400], own: roms.clone(), roms, hardware: Hardware::default(), map: [Place::Nothing; 64], last: 0xFF,
            video: Video::new(false), sound: Sound::new(PAL_HZ), sound_at: 0, via: Default::default(), cart: None, restart: false, tape: Deck::default(), drives: [drive(), drive()], drive_now: 0, serial: Virtual::default(), printer: vec![],
            keys: NO_KEYS, typed: [0; 8], typing: VecDeque::new(), type_wait: 0, type_key: 0, type_after: 0, irqs: 0, nmis: 0, nmi_line: false, nmi_wait: false, frame_seen: 0,
            printed: vec![], printed_total: 0, watch: None, tape_sound: true, steps: 0, click: 0.0, busy_until: 0, moved: 0,
        }
    }

    pub fn hz(&self) -> u32 {
        if self.hardware.ntsc { NTSC_HZ } else { PAL_HZ }
    }

    /// Its reset button, which the VIC-I hasn't got a wire to.
    fn reset(&mut self) {
        self.catch_up();
        self.via.iter_mut().for_each(|v| v.reset());
        if let Some(c) = &mut self.cart {
            c.reset();
        }
        self.restart = false;
        self.serial.reset();
        for d in &mut self.drives {
            d.dos.swapped();
            if let Some(r) = &mut d.real {
                r.reset();
            }
        }
        (self.irqs, self.nmis, self.nmi_line, self.nmi_wait) = (0, 0, false, false);
        self.set_motor();
        self.stop_typing();
        self.remap();
    }

    // MARK: Time

    /// Everything but the processor, for a cycle.
    #[inline(always)]
    fn tick(&mut self) {
        self.now += 1;
        self.video.cycle(&Memory { ram: &self.ram, characters: &self.roms.characters, colour: &self.colour });
        self.via[0].tick();
        self.via[1].tick();
        if self.tape.tick() {
            self.via[1].set_ca1(false, 0xFF);
            self.via[1].set_ca1(true, 0xFF);
        }
        self.serial_tick();
        if self.now & 511 == 0 {
            self.slow();
        }
        self.irqs = self.irqs << 1 | self.via[1].irq() as u32;
        let nmi = self.via[0].irq();
        // (It's the change that counts.)
        self.nmi_wait |= nmi && !self.nmi_line;
        self.nmi_line = nmi;
        self.nmis = self.nmis << 1 | self.nmi_wait as u32;
    }

    /// The sound's made in batches: this brings it up to now.
    pub fn catch_up(&mut self) {
        let n = (self.now - self.sound_at) as u32;
        self.sound_at = self.now;
        if n > 0 {
            self.sound.run(n);
        }
    }

    /// What only needs doing every 512 cycles.
    #[inline(never)]
    fn slow(&mut self) {
        self.catch_up();
        // The paddles take as long to measure.
        self.video.regs[8..10].copy_from_slice(&self.keys[12..14]);
        let mut extra = 0.0;
        if self.tape_sound {
            let steps = self.drives.iter().filter_map(|d| d.real.as_ref()).map(|r| r.board.steps).fold(0u32, u32::wrapping_add);
            if steps != self.steps {
                self.click = 0.1;
            }
            self.steps = steps;
            if self.click > 0.002 {
                self.click *= -0.6;
                extra += self.click;
            }
            if self.tape.motor && self.tape.playing && self.tape.level() {
                extra += 0.03;
            }
        }
        self.sound.extra = extra;
        if self.serial.moved != self.moved {
            self.moved = self.serial.moved;
            self.busy_until = self.now + self.hz() as u64 / 2;
        }
        if self.video.frames != self.frame_seen {
            self.frame_seen = self.video.frames;
            self.type_next();
        }
    }

    // MARK: The serial bus

    /// What the Vic's pulling.
    fn serial_out(&self) -> Lines {
        let [one, two] = &self.via;
        Lines { atn: one.ora & one.ddra & 0x80 != 0, clk: two.pcr & 8 != 0 && two.ca2(), data: two.pcr & 0x80 != 0 && two.cb2() }
    }
    /// The whole bus. `without` leaves out what the virtual devices do to it.
    #[inline(always)]
    fn serial_lines(&self, without: bool) -> Lines {
        let mut l = self.serial_out();
        if !without {
            (l.clk, l.data) = (l.clk | self.serial.clk, l.data | self.serial.data);
        }
        for d in &self.drives {
            if let Some(r) = &d.real {
                let o = r.lines(self.drive_now);
                (l.clk, l.data) = (l.clk | o.clk, l.data | o.data);
            }
        }
        l
    }
    #[inline(always)]
    fn serial_tick(&mut self) {
        let l = self.serial_lines(true);
        let on = [0, 1].map(|i| self.hardware.drives[i] && self.drives[i].real.is_none());
        let mut out = Outside { drives: &mut self.drives, on, printer: self.hardware.printer, printed: &mut self.printer };
        self.serial.tick(l, out.printer || on[0] || on[1], &mut out);
        if !self.printer.is_empty() {
            self.print();
        }
        if self.drives[0].real.is_some() || self.drives[1].real.is_some() {
            let l = self.serial_lines(false);
            let hz = self.hz();
            let was = self.drive_now;
            for d in &mut self.drives {
                if let Some(r) = &mut d.real {
                    let mut target = was;
                    r.tick(&mut target, hz, l, &mut d.disc);
                    self.drive_now = self.drive_now.max(target);
                }
            }
        }
    }
    #[inline(never)]
    fn print(&mut self) {
        // (Its second address says which characters it's to use.)
        for p in std::mem::take(&mut self.printer).chunks(2) {
            if let &[ch, v] = p {
                let small = ch == 7;
                let c = keys::printed(v, small);
                if let Some(c) = c {
                    let mut b = [0; 4];
                    self.printed.extend(c.encode_utf8(&mut b).bytes());
                    self.printed_total += c.len_utf8() as u64;
                }
            }
        }
        if self.printed.len() > 1 << 20 {
            self.printed.drain(..1 << 19);
        }
    }

    // MARK: Typing

    /// Types text as if at the keyboard. A \u{1} waits half a second, and a \u{2} presses PLAY on the tape.
    pub fn type_text(&mut self, t: &str) {
        for c in t.chars() {
            // (Either sort of letter's a key by itself: SHIFT makes graphics to begin with.)
            let c = if c.is_ascii_uppercase() && !self.small() { c.to_ascii_lowercase() } else { c };
            if matches!(c, '\u{1}' | '\u{2}') || c != '\r' && keys::for_character(c).is_some() {
                self.typing.push_back(c as u32);
            }
        }
    }
    /// Showing capitals and small letters, not capitals and graphics.
    pub fn small(&self) -> bool {
        self.video.regs[5] & 15 == 2
    }
    pub fn is_typing(&self) -> bool {
        !self.typing.is_empty() || self.typed != [0; 8] || self.type_wait > 0
    }
    pub fn stop_typing(&mut self) {
        self.typing.clear();
        (self.type_wait, self.type_key, self.type_after) = (0, 0xFF, 0);
        self.typed = [0; 8];
    }
    /// SHIFT goes down before its key and up after it, or the KERNAL could look in between.
    fn type_next(&mut self) {
        if self.type_wait > 0 {
            self.type_wait -= 1;
            let k = self.type_key;
            match self.type_wait {
                5 if k != 0xFF => self.typed[k as usize >> 4] |= 1 << (k & 7),
                2 => self.typed = [0; 8],
                _ => {}
            }
            return;
        }
        // (Nobody's listening while it loads.)
        if self.now < self.busy_until || self.tape.motor && self.tape.playing && self.ram[0xCC] != 0 {
            return;
        }
        // (What follows PLAY's for when it's loaded. If that starts by itself it's not wanted.)
        if self.type_after > 0 {
            if self.tape.motor {
                self.type_after = 1;
                return;
            }
            if self.ram[0xCC] != 0 {
                self.type_after += 1;
                if self.type_after > 500 {
                    self.stop_typing();
                }
                return;
            }
            self.type_after = 0;
        }
        let Some(c) = self.typing.pop_front().and_then(char::from_u32) else { return };
        if c == '\u{2}' {
            self.tape.playing = self.tape.tape.is_some();
            self.type_after = 1;
            return;
        }
        if c == '\u{1}' {
            (self.type_wait, self.type_key) = (25, 0xFF);
            return;
        }
        let Some((key, shift)) = keys::for_character(c) else { return };
        (self.type_key, self.type_wait) = (key, 6);
        match shift {
            Some(s) => self.typed[s as usize >> 4] |= 1 << (s & 7),
            None => {
                self.type_wait = 5;
                self.typed[key as usize >> 4] |= 1 << (key & 7);
            }
        }
    }

    // MARK: Memory

    pub fn remap(&mut self) {
        for (i, p) in self.map.iter_mut().enumerate() {
            let block = |b: u8| if self.hardware.blocks >> b & 1 != 0 { Place::Ram } else { Place::Nothing };
            *p = if self.cart.as_ref().is_some_and(|c| c.claims(i)) {
                Place::Cart
            } else {
                match i {
                    0 | 4..8 => Place::Ram,
                    1..4 => block(0),
                    8..32 => block(i as u8 >> 3),
                    32..36 => Place::Characters,
                    36 => Place::Chips,
                    37 => Place::Colour,
                    40..48 => block(5),
                    48..56 => Place::Basic,
                    56.. => Place::Kernal,
                    _ => Place::Nothing,
                }
            };
        }
    }
    pub fn place(&self, a: u16) -> Place {
        self.map[a as usize >> 10]
    }

    fn set_motor(&mut self) {
        // (Off is high, and so is nobody saying.)
        let on = !self.via[0].ca2();
        if on && !self.tape.motor {
            self.busy_until = self.now;
        }
        self.tape.motor = on;
    }

    /// The keyboard as VIA 2's ports B and A see it, with the joystick's fourth direction on B.
    pub fn keyboard(&self) -> (u8, u8) {
        let (mut b, mut a) = (self.via[1].port_b(), self.via[1].port_a());
        if self.keys[8] & 8 != 0 {
            b &= 0x7F;
        }
        // (Through keys that are down, either pulls the other low.)
        for _ in 0..2 {
            for i in 0..8 {
                let k = self.keys[i] | self.typed[i];
                if k != 0 {
                    if b >> i & 1 == 0 {
                        a &= !k;
                    }
                    if !a & k != 0 {
                        b &= !(1 << i);
                    }
                }
            }
        }
        (b, a)
    }
    /// VIA 1's port A: the serial bus, the rest of the joystick, and whether a key's down on the tape deck.
    fn port_a(&self) -> u8 {
        let (l, j) = (self.serial_lines(false), self.keys[8]);
        let low = l.clk as u8 | (l.data as u8) << 1 | (j & 7) << 2 | (j & 16) << 1 | (self.tape.playing as u8) << 6;
        self.via[0].port_a() & !low
    }
    pub fn set_keys(&mut self, k: Keys) {
        self.keys = k;
        self.video.light_pen(self.port_a() & 32 == 0);
        self.via[0].set_ca1(k[10] & 1 == 0, 0xFF);
    }

    /// The VIC-I and the two VIAs share a K, and aren't fussy about which addresses in it.
    fn chips_peek(&self, a: u16) -> u8 {
        if a & 0x300 == 0 {
            return self.video.peek(a);
        }
        let mut v = 0xFF;
        if a & 0x30 == 0 {
            return self.video.bus;
        }
        if a & 0x10 != 0 {
            v &= self.via[0].peek(a, self.port_a(), 0xFF);
        }
        if a & 0x20 != 0 {
            let (pb, pa) = self.keyboard();
            v &= self.via[1].peek(a, pa, pb);
        }
        v
    }
    fn chips_read(&mut self, a: u16) -> u8 {
        let v = self.chips_peek(a);
        if a & 0x300 != 0 {
            if a & 0x10 != 0 {
                self.via[0].read(a, 0xFF, 0xFF);
            }
            if a & 0x20 != 0 {
                self.via[1].read(a, 0xFF, 0xFF);
            }
        }
        v
    }
    fn chips_write(&mut self, a: u16, v: u8) {
        if a & 0x300 == 0 {
            if (10..15).contains(&(a & 15)) {
                self.catch_up();
                self.sound.write(a, v);
            }
            self.video.write(a, v);
            return;
        }
        if a & 0x10 != 0 {
            self.via[0].write(a, v);
            self.video.light_pen(self.port_a() & 32 == 0);
            self.set_motor();
        }
        if a & 0x20 != 0 {
            self.via[1].write(a, v);
            self.tape.write(self.via[1].port_b() & 8 != 0);
        }
    }

    /// What the processor sees.
    #[inline(always)]
    pub fn peek(&self, a: u16) -> u8 {
        let at = a as usize;
        match self.map[at >> 10] {
            Place::Ram => self.ram[at],
            Place::Characters => self.roms.characters[at & 0xFFF],
            Place::Basic => self.roms.basic[at & 0x1FFF],
            Place::Kernal => self.roms.kernal[at & 0x1FFF],
            Place::Chips => self.chips_peek(a),
            Place::Colour => self.colour[at & 0x3FF] & 15 | self.video.bus & 0xF0,
            Place::Cart => self.cart.as_ref().and_then(|c| c.read(a)).unwrap_or(self.nothing(a)),
            Place::Nothing => self.nothing(a),
        }
    }
    /// Reading where there's nothing gives whatever was last on that half of the bus.
    fn nothing(&self, a: u16) -> u8 {
        if shared(a) && a < 0x9800 { self.video.bus } else { self.last }
    }
    #[inline(always)]
    fn look(&mut self, a: u16) -> u8 {
        let v = match self.map[a as usize >> 10] {
            Place::Chips => self.chips_read(a),
            Place::Cart => {
                let v = self.peek(a);
                if let Some(c) = &mut self.cart {
                    c.touched(a);
                }
                v
            }
            _ => self.peek(a),
        };
        self.on_bus(a, v);
        v
    }
    #[inline(always)]
    fn on_bus(&mut self, a: u16, v: u8) {
        self.last = v;
        if shared(a) {
            (self.video.bus, self.video.high) = (v, self.colour[a as usize & 0x3FF] & 15);
        }
    }
    #[inline(always)]
    fn put(&mut self, a: u16, v: u8) {
        self.on_bus(a, v);
        match self.map[a as usize >> 10] {
            Place::Ram => self.ram[a as usize] = v,
            Place::Chips => self.chips_write(a, v),
            Place::Colour => self.colour[a as usize & 0x3FF] = v & 15,
            Place::Cart => {
                if let Some(c) = &mut self.cart {
                    c.write(a, v);
                    self.restart |= c.reset_wanted;
                }
            }
            _ => {}
        }
    }

    /// Changes memory, and the chips where they're to be seen.
    pub fn poke(&mut self, a: u16, v: u8) {
        self.put(a, v);
    }

    /// Any memory there is: 0 to $FFFF as the processor sees it, $10000 up all the RAM, $20000 colour,
    /// $21000 the characters, $22000 BASIC, $24000 the KERNAL, and $30000 each drive's memory.
    pub fn peek_any(&self, a: u32) -> u8 {
        let i = a as usize;
        match a {
            0..=0xFFFF => self.peek(a as u16),
            0x1_0000..=0x1_FFFF => self.ram[i & 0xFFFF],
            0x2_0000..=0x2_03FF => self.colour[i & 0x3FF],
            0x2_1000..=0x2_1FFF => self.roms.characters[i & 0xFFF],
            0x2_2000..=0x2_3FFF => self.roms.basic[i & 0x1FFF],
            0x2_4000..=0x2_5FFF => self.roms.kernal[i & 0x1FFF],
            0x3_0000..=0x3_0FFF => self.drives[i >> 11 & 1].real.as_ref().map_or(0xFF, |r| r.board.ram[i & 0x7FF]),
            _ => 0xFF,
        }
    }
    pub fn poke_any(&mut self, a: u32, v: u8) -> bool {
        let i = a as usize;
        match a {
            0..=0xFFFF => self.poke(a as u16, v),
            0x1_0000..=0x1_FFFF => self.ram[i & 0xFFFF] = v,
            0x2_0000..=0x2_03FF => self.colour[i & 0x3FF] = v & 15,
            0x3_0000..=0x3_0FFF => match &mut self.drives[i >> 11 & 1].real {
                Some(r) => r.board.ram[i & 0x7FF] = v,
                None => return false,
            },
            _ => return false,
        }
        true
    }

    #[inline(never)]
    fn note(&mut self, address: u16, value: u8, was: u8, write: bool) {
        if let Some(w) = &mut self.watch {
            if w.marks[address as usize] & if write { WATCH_WRITE } else { WATCH_READ } != 0 {
                w.hits.push(Access { address, value, was, write });
            }
        }
    }
}

impl cpu::Bus for Bus {
    #[inline(always)]
    fn fetch(&mut self, a: u16) -> u8 {
        self.tick();
        self.look(a)
    }
    #[inline(always)]
    fn read(&mut self, a: u16) -> u8 {
        self.tick();
        let v = self.look(a);
        if self.watch.is_some() {
            self.note(a, v, v, false);
        }
        v
    }
    #[inline(always)]
    fn idle(&mut self, a: u16) {
        self.tick();
        self.look(a);
    }
    #[inline(always)]
    fn write(&mut self, a: u16, v: u8) {
        self.tick();
        if self.watch.is_some() {
            self.note(a, v, self.peek(a), true);
        }
        self.put(a, v);
    }
    #[inline(always)]
    fn waiting(&self, ago: u32) -> (bool, bool) {
        (self.irqs >> ago & 1 != 0, self.nmis >> ago & 1 != 0)
    }
    fn take_nmi(&mut self) {
        (self.nmi_wait, self.nmis) = (false, 0);
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Stop {
    /// It ran for as long as it was asked.
    Done,
    Frame,
    Debugger,
}

pub struct Vic {
    pub cpu: Cpu,
    pub bus: Bus,
}

const MAGIC: &[u8; 8] = b"MACVIC\x00\x01";

impl Vic {
    /// `roms` is BASIC, the KERNAL and the characters: 20K.
    pub fn new(roms: &[u8]) -> Result<Vic, String> {
        let mut c = Vic { cpu: Cpu::default(), bus: Bus::new(Roms::bundled(roms)?) };
        c.power_cycle();
        Ok(c)
    }

    /// Off and on again: memory's forgotten, and comes back in the chips' usual stripes.
    pub fn power_cycle(&mut self) {
        let b = &mut self.bus;
        b.catch_up();
        for (i, v) in b.ram.iter_mut().enumerate() {
            *v = if (i ^ i >> 8) & 1 != 0 { 0 } else { 0xFF };
        }
        b.colour.fill(0);
        let (palette, frames, muted) = (b.video.palette, b.video.frames, b.sound.muted);
        b.video = Video::new(b.hardware.ntsc);
        (b.video.palette, b.video.frames) = (palette, frames);
        let output = std::mem::take(&mut b.sound.output);
        b.sound = Sound::new(b.hz());
        (b.sound.output, b.sound.muted) = (output, muted);
        b.via = Default::default();
        b.last = 0xFF;
        for i in 0..2 {
            let real = b.hardware.drives[i] && b.hardware.true_drive;
            b.drives[i].real = b.roms.drive.clone().filter(|_| real).map(|r| Box::new(Real::new(r, i as u8)));
            b.drives[i].dos = Dos::default();
            let d = &mut b.drives[i];
            if let Some(r) = &mut d.real {
                r.insert(&d.disc);
            }
        }
        b.drive_now = 0;
        self.cpu = Cpu::default();
        self.reset();
    }
    pub fn reset(&mut self) {
        self.bus.reset();
        self.cpu.reset();
    }
    /// A cartridge has pulled the reset line itself.
    #[cold]
    fn restart(&mut self) {
        let cart = self.bus.cart.take();
        self.reset();
        self.bus.cart = cart;
        if let Some(c) = &mut self.bus.cart {
            c.after_reset();
        }
        self.bus.remap();
    }

    pub fn set_hardware(&mut self, h: Hardware, roms: Roms) {
        (self.bus.hardware, self.bus.roms) = (h, roms);
        self.power_cycle();
    }

    #[inline(always)]
    pub fn step(&mut self) {
        self.cpu.step(&mut self.bus);
        if self.bus.restart {
            self.restart();
        }
    }

    /// Runs until a time, or until a frame ends if asked.
    pub fn run(&mut self, target: u64, frame: bool) -> Stop {
        while self.bus.now < target {
            self.step();
            if self.bus.video.frame_ready {
                self.bus.video.frame_ready = false;
                if frame {
                    return Stop::Frame;
                }
            }
        }
        Stop::Done
    }

    pub fn seconds(&self) -> f64 {
        self.bus.now as f64 / self.bus.hz() as f64
    }
    /// Waiting on something slow that nobody would mind hurrying: a tape, a disc, or typing.
    pub fn is_loading(&self) -> bool {
        let b = &self.bus;
        b.tape.running() || b.is_typing() || b.now < b.busy_until
    }

    // MARK: Tapes, discs and cartridges

    pub fn insert_tape(&mut self, t: Option<Arc<Tape>>) {
        self.bus.tape.insert(t);
    }
    pub fn insert_disc(&mut self, drive: usize, d: Option<Arc<Disc>>) {
        let x = &mut self.bus.drives[drive & 1];
        x.disc = d;
        x.dos.swapped();
        if let Some(r) = &mut x.real {
            r.insert(&x.disc);
        }
    }
    /// Plugging one in means turning it off and on.
    pub fn insert_cart(&mut self, c: Option<Cart>) {
        self.bus.cart = c;
        self.power_cycle();
    }

    // MARK: States

    fn sync(&mut self, s: &mut State) {
        self.cpu.sync(s);
        let b = &mut self.bus;
        b.now.sync(s);
        b.sound_at = b.now;
        s.bytes(&mut b.ram);
        s.bytes(&mut b.colour);
        b.last.sync(s);
        b.restart.sync(s);
        b.video.sync(s);
        b.sound.sync(s);
        b.via.sync(s);
        if let Some(c) = &mut b.cart {
            c.sync(s);
        }
        b.tape.sync(s);
        for d in &mut b.drives {
            d.dos.sync(s);
            if let Some(r) = &mut d.real {
                r.sync(s);
            }
        }
        b.drive_now.sync(s);
        b.serial.sync(s);
        b.keys.sync(s);
        b.typed.sync(s);
        s.deque(&mut b.typing, 1 << 20);
        b.type_after.sync(s);
        for x in [&mut b.type_wait, &mut b.type_key] {
            x.sync(s);
        }
        for x in [&mut b.irqs, &mut b.nmis, &mut b.frame_seen, &mut b.moved] {
            x.sync(s);
        }
        for x in [&mut b.nmi_line, &mut b.nmi_wait] {
            x.sync(s);
        }
        b.busy_until.sync(s);
    }

    /// What the machine is, ahead of what it's doing: a state only fits the same one.
    fn sync_kind(h: &mut Hardware, marks: &mut [u32; 4], cart: &mut u32, s: &mut State) {
        h.ntsc.sync(s);
        h.blocks.sync(s);
        h.drives.sync(s);
        h.true_drive.sync(s);
        h.printer.sync(s);
        marks.sync(s);
        cart.sync(s);
    }

    pub fn save_state(&mut self) -> Vec<u8> {
        let mut s = State::saver();
        self.bus.catch_up();
        s.bytes(&mut MAGIC.clone());
        let mut cart = self.bus.cart.as_ref().map_or(0, |c| c.mark());
        Vic::sync_kind(&mut self.bus.hardware.clone(), &mut self.bus.roms.marks(), &mut cart, &mut s);
        self.sync(&mut s);
        let mut frame: Vec<u8> = self.bus.video.frame.iter().map(|p| PALETTE.iter().chain(&video::green()).position(|c| c == p).unwrap_or(0) as u8 & 15).collect();
        s.bytes(&mut frame);
        s.finish()
    }

    pub fn load_state(&mut self, d: &[u8]) -> Result<(), String> {
        if !d.starts_with(MAGIC) {
            return Err(if d.starts_with(b"MACVIC") { "That state’s from another version of MacVic." } else { "That isn’t a MacVic state." }.into());
        }
        // A damaged one shouldn't leave the machine half changed.
        let before = self.save_state();
        if let Err(e) = self.restore(&d[8..]) {
            let _ = self.restore(&before[8..]);
            return Err(e);
        }
        Ok(())
    }
    fn restore(&mut self, d: &[u8]) -> Result<(), String> {
        let bad = || String::from("That state’s damaged.");
        let mut s = State::loader(d);
        let (mut h, mut marks, mut cart) = (Hardware::default(), [0; 4], 0);
        Vic::sync_kind(&mut h, &mut marks, &mut cart, &mut s);
        if h.blocks & !BLOCKS != 0 {
            return Err(bad());
        }
        let b = &mut self.bus;
        let ours = b.roms.marks();
        if marks != ours {
            // The bundled ones are always to hand.
            let own = b.own.marks();
            if (0..3).all(|i| marks[i] == ours[i] || marks[i] == own[i]) && (marks[3] == ours[3] || marks[3] == 0 || !h.true_drive) {
                let pick = |i: usize, a: &Arc<Vec<u8>>, o: &Arc<Vec<u8>>| if marks[i] == ours[i] { a.clone() } else { o.clone() };
                b.roms = Roms { basic: pick(0, &b.roms.basic, &b.own.basic), kernal: pick(1, &b.roms.kernal, &b.own.kernal), characters: pick(2, &b.roms.characters, &b.own.characters), drive: b.roms.drive.clone().filter(|_| marks[3] != 0) };
            } else {
                let i = (0..4).find(|i| marks[*i] != ours[*i] && (*i == 3 || marks[*i] != own[*i])).unwrap_or(1);
                return Err(format!("It was saved with a different {}: choose the same one in the ROMs window.", ["BASIC ROM", "KERNAL ROM", "character ROM", "1541 ROM"][i]));
            }
        }
        // (Flash memory that's been written to since is put right by the state itself.)
        match &b.cart {
            _ if cart == 0 => b.cart = None,
            Some(c) if c.mark() == cart || c.is_flash() => {}
            _ => return Err("It was saved with a cartridge that isn’t plugged in.".into()),
        }
        let (now, keep) = (b.now, std::mem::take(&mut b.sound.output));
        if h != b.hardware || b.video.ntsc != h.ntsc || b.drives.iter().enumerate().any(|(i, d)| d.real.is_some() != (h.drives[i] && h.true_drive && b.roms.drive.is_some())) {
            b.hardware = h;
            self.power_cycle();
        }
        (self.bus.now, self.bus.sound_at) = (now, now);
        self.bus.sound.output = keep;
        self.sync(&mut s);
        let mut frame = vec![0u8; video::WIDTH * video::HEIGHT];
        s.bytes(&mut frame);
        let b = &mut self.bus;
        let palette = b.video.palette;
        for (p, c) in b.video.frame.iter_mut().zip(&frame) {
            *p = palette[*c as usize & 15];
        }
        b.video.ntsc = b.hardware.ntsc;
        b.video.frame_ready = false;
        let ok = s.complete() && b.video.sound();
        if !ok {
            b.video = Video::new(b.hardware.ntsc);
            b.video.palette = palette;
            return Err(bad());
        }
        b.set_motor();
        b.remap();
        Ok(())
    }
}
