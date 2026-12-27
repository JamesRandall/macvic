//! The 6522 VIA: two ports, two timers and a shift register. The Vic has two of them, and each 1541 another two.
//!
//! It's ticked at the start of each cycle, before whatever the processor does in it. What takes how many cycles
//! is as VICE's authors measured it on real chips.

use crate::sync_fields;

const T1: u8 = 0x40;
const T2: u8 = 0x20;
const CB1: u8 = 0x10;
const CB2: u8 = 0x08;
const SR: u8 = 0x04;
const CA1: u8 = 0x02;
const CA2: u8 = 0x01;
/// The shift register's done its eight bits: each is two steps.
const DONE: u8 = 16;

#[derive(Clone)]
pub struct Via {
    pub ora: u8,
    pub orb: u8,
    pub ddra: u8,
    pub ddrb: u8,
    pub t1: u16,
    pub latch1: u16,
    pub t2: u16,
    pub latch2: u8,
    pub acr: u8,
    pub pcr: u8,
    pub ifr: u8,
    pub ier: u8,
    pub sr: u8,
    /// Whether each timer's still to raise its flag.
    live1: bool,
    live2: bool,
    /// Timer 1 starts again from its latch next cycle, and what it's put on PB7.
    reload: bool,
    pb7: bool,
    /// Timer 2 stays as it is for a cycle, it's just been through nought, and it was counting cycles, not pulses.
    hold: bool,
    under: bool,
    counting: bool,
    pb6: bool,
    /// How far the shift register's got, and the cycles until it can move.
    shifts: u8,
    wait: u8,
    shift: bool,
    // The four pins.
    ca1: bool,
    cb1: bool,
    cb2_in: bool,
    ca2_out: bool,
    cb2_out: bool,
    held_a: u8,
    held_b: u8,
}
sync_fields!(Via { ora, orb, ddra, ddrb, t1, latch1, t2, latch2, acr, pcr, ifr, ier, sr, live1, live2, reload, pb7, hold, under, counting, pb6, shifts, wait, shift, ca1, cb1, cb2_in, ca2_out, cb2_out, held_a, held_b });

impl Default for Via {
    fn default() -> Via {
        Via {
            ora: 0, orb: 0, ddra: 0, ddrb: 0, t1: 0xFFFF, latch1: 0xFFFF, t2: 0xFFFF, latch2: 0xFF, acr: 0, pcr: 0, ifr: 0, ier: 0, sr: 0, live1: false, live2: false, reload: false, pb7: true, hold: false, under: false,
            counting: true, pb6: true, shifts: DONE, wait: 0, shift: false, ca1: true, cb1: true, cb2_in: true, ca2_out: true, cb2_out: true, held_a: 0xFF, held_b: 0xFF,
        }
    }
}

impl Via {
    /// Its RESET pin: the timers, their latches and the shift register go on as they are.
    pub fn reset(&mut self) {
        let was = self.clone();
        *self = Via { t1: was.t1, latch1: was.latch1, t2: was.t2, latch2: was.latch2, sr: was.sr, ca1: was.ca1, cb1: was.cb1, cb2_in: was.cb2_in, pb6: was.pb6, ..Via::default() };
    }

    #[inline(always)]
    pub fn irq(&self) -> bool {
        self.ifr & self.ier & 0x7F != 0
    }
    fn mode(&self) -> u8 {
        self.acr >> 2 & 7
    }
    /// The shift register goes at timer 2's speed.
    fn by_t2(&self) -> bool {
        matches!(self.mode(), 1 | 4 | 5)
    }

    #[inline(always)]
    pub fn tick(&mut self) {
        if self.reload {
            (self.t1, self.reload) = (self.latch1, false);
        } else {
            self.t1 = self.t1.wrapping_sub(1);
            if self.t1 == 0xFFFF {
                self.reload = true;
                if self.live1 {
                    self.ifr |= T1;
                    self.pb7 = !self.pb7;
                    self.live1 = self.acr & 0x40 != 0;
                }
            }
        }
        if self.shift {
            self.shift = false;
            self.step();
        }
        if self.hold {
            self.hold = false;
        } else if self.counting {
            if self.under && self.by_t2() {
                self.t2 = self.t2 & 0xFF00 | self.latch2 as u16;
                (self.under, self.shift) = (false, true);
            } else {
                self.under = self.t2 & 0xFF == 0;
                self.count();
            }
        }
        self.counting = self.acr & T2 == 0;
        if !self.counting {
            self.pulses();
        }
        if self.acr & 0x0C == 0x08 {
            if self.wait > 0 { self.wait -= 1 } else { self.step() }
        }
    }
    #[inline(always)]
    fn count(&mut self) {
        self.t2 = self.t2.wrapping_sub(1);
        if self.t2 & 0xFF == 0xFF && self.t2 >> 8 == 0xFF && self.live2 {
            self.ifr |= T2;
            self.live2 = false;
        }
    }
    /// Counting what goes by on PB6, which may be one of its own outputs.
    fn pulses(&mut self) {
        let now = (self.orb | !self.ddrb) & 0x40 != 0;
        if self.pb6 && !now {
            self.count();
        }
        self.pb6 = now;
    }

    /// Half a bit through the shift register: out as the clock falls, in as it rises.
    fn step(&mut self) {
        if self.shifts >= DONE {
            return;
        }
        let out = self.acr & 0x10 != 0;
        if self.shifts & 1 == 0 {
            if out {
                self.sr = self.sr.rotate_left(1);
                self.cb2_out = self.sr & 1 != 0;
            }
        } else if !out {
            self.sr = self.sr << 1 | self.cb2_in as u8;
        }
        self.shifts += 1;
        if self.shifts == DONE {
            if self.mode() == 4 { self.shifts = 0 } else { self.ifr |= SR }
        }
    }
    /// The shift register's been read or written, which sets it going.
    fn start(&mut self) {
        match self.mode() {
            0 => {}
            4 => self.shifts &= 15,
            m => {
                if self.shifts == DONE {
                    self.shifts = 0;
                    if m & 3 == 2 {
                        self.wait = 1;
                    }
                }
            }
        }
    }

    // MARK: Pins

    /// `pa` is what's on the port when it happens.
    pub fn set_ca1(&mut self, on: bool, pa: u8) {
        if on != self.ca1 && on == (self.pcr & 1 != 0) {
            self.ifr |= CA1;
            self.held_a = pa;
            if self.pcr & 0xE == 8 {
                self.ca2_out = true;
            }
        }
        self.ca1 = on;
    }
    pub fn set_cb1(&mut self, on: bool, pb: u8) {
        if on != self.cb1 {
            if self.mode() & 3 == 3 || self.mode() == 0 {
                if on && self.acr & 0x10 == 0 {
                    self.sr = self.sr << 1 | self.cb2_in as u8;
                } else if !on && self.mode() == 7 {
                    self.sr = self.sr.rotate_left(1);
                    self.cb2_out = self.sr & 1 != 0;
                }
                if self.mode() != 0 {
                    self.shifts = if self.shifts >= DONE { 1 } else { self.shifts + 1 };
                    if self.shifts == DONE {
                        self.ifr |= SR;
                    }
                }
            }
            if on == (self.pcr & 0x10 != 0) {
                self.ifr |= CB1;
                self.held_b = pb;
                if self.pcr & 0xE0 == 0x80 {
                    self.cb2_out = true;
                }
            }
        }
        self.cb1 = on;
    }
    pub fn set_cb2(&mut self, on: bool) {
        if on != self.cb2_in && self.pcr & 0x80 == 0 && on == (self.pcr & 0x40 != 0) {
            self.ifr |= CB2;
        }
        self.cb2_in = on;
    }
    #[inline(always)]
    pub fn ca2(&self) -> bool {
        self.ca2_out
    }
    #[inline(always)]
    pub fn cb2(&self) -> bool {
        self.cb2_out
    }
    /// What it's putting on its ports: high where they're inputs.
    #[inline(always)]
    pub fn port_a(&self) -> u8 {
        self.ora | !self.ddra
    }
    #[inline(always)]
    pub fn port_b(&self) -> u8 {
        let v = self.orb | !self.ddrb;
        if self.acr & 0x80 != 0 { v & 0x7F | (self.pb7 as u8) << 7 } else { v }
    }

    // MARK: Registers

    /// `pa` and `pb` are what's on its pins: for port A that's what's read, whatever it's putting out.
    pub fn peek(&self, r: u16, pa: u8, pb: u8) -> u8 {
        match r & 15 {
            0 => {
                let pb = if self.acr & 2 != 0 && self.ifr & CB1 != 0 { self.held_b } else { pb };
                let v = self.orb & self.ddrb | pb & !self.ddrb;
                if self.acr & 0x80 != 0 { v & 0x7F | (self.pb7 as u8) << 7 } else { v }
            }
            1 | 15 => if self.acr & 1 != 0 && self.ifr & CA1 != 0 { self.held_a } else { pa },
            2 => self.ddrb,
            3 => self.ddra,
            4 => self.t1 as u8,
            5 => (self.t1 >> 8) as u8,
            6 => self.latch1 as u8,
            7 => (self.latch1 >> 8) as u8,
            8 => self.t2 as u8,
            9 => (self.t2 >> 8) as u8,
            10 => self.sr,
            11 => self.acr,
            12 => self.pcr,
            13 => self.ifr & 0x7F | (self.irq() as u8) << 7,
            _ => self.ier | 0x80,
        }
    }
    pub fn read(&mut self, r: u16, pa: u8, pb: u8) -> u8 {
        let v = self.peek(r, pa, pb);
        match r & 15 {
            0 => self.touch_b(),
            1 => self.touch_a(),
            4 => self.ifr &= !T1,
            8 => self.ifr &= !T2,
            10 => {
                self.start();
                self.ifr &= !SR;
            }
            _ => {}
        }
        v
    }
    /// Using a port answers its interrupts, and tells whoever's at the other end.
    fn touch_a(&mut self) {
        self.ifr &= !(CA1 | if self.pcr & 0xA != 2 { CA2 } else { 0 });
        if self.pcr & 0xE == 8 {
            self.ca2_out = false;
        }
    }
    fn touch_b(&mut self) {
        self.ifr &= !(CB1 | if self.pcr & 0xA0 != 0x20 { CB2 } else { 0 });
    }

    pub fn write(&mut self, r: u16, v: u8) {
        match r & 15 {
            0 => {
                self.orb = v;
                self.touch_b();
                if self.pcr & 0xE0 == 0x80 {
                    self.cb2_out = false;
                }
            }
            1 => {
                self.ora = v;
                self.touch_a();
            }
            2 => self.ddrb = v,
            3 => self.ddra = v,
            4 | 6 => self.latch1 = self.latch1 & 0xFF00 | v as u16,
            5 | 7 => {
                self.latch1 = self.latch1 & 0xFF | (v as u16) << 8;
                self.ifr &= !T1;
                if r & 15 == 5 {
                    (self.reload, self.live1, self.pb7) = (true, true, false);
                }
            }
            8 => self.latch2 = v,
            9 => {
                self.t2 = u16::from_le_bytes([self.latch2, v]);
                (self.hold, self.under) = (true, false);
                self.ifr &= !T2;
                self.live2 = true;
            }
            10 => {
                self.sr = v;
                self.start();
                self.ifr &= !SR;
            }
            11 => {
                if v & 0x80 != 0 && self.acr & 0x80 == 0 {
                    self.pb7 = true;
                }
                if v & 0x0C == 0x08 && self.acr & 0x0C != 0x08 {
                    self.wait = 3;
                }
                self.acr = v;
                if self.mode() == 0 {
                    self.ifr &= !SR;
                    self.set_outputs();
                }
            }
            12 => {
                self.pcr = v;
                self.set_outputs();
            }
            13 => self.ifr &= !v,
            14 => self.ier = if v & 0x80 != 0 { self.ier | v & 0x7F } else { self.ier & !v },
            _ => self.ora = v,
        }
    }
    fn set_outputs(&mut self) {
        self.ca2_out = self.pcr & 0xE != 0xC;
        if self.mode() == 0 {
            self.cb2_out = self.pcr & 0xE0 != 0xC0;
        }
    }
}
