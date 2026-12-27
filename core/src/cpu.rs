//! The 6502, a cycle at a time: every read and write it makes, the pointless ones included, goes to the bus
//! in order, and each takes a cycle there.

use crate::sync_fields;

pub trait Bus {
    /// Each of these takes a cycle.
    fn read(&mut self, a: u16) -> u8;
    fn write(&mut self, a: u16, v: u8);
    /// An instruction's own bytes.
    fn fetch(&mut self, a: u16) -> u8 {
        self.read(a)
    }
    /// A read whose answer it doesn't want.
    fn idle(&mut self, a: u16) {
        self.read(a);
    }
    /// Whether an IRQ and an NMI were waiting as of so many cycles ago: 0 is the one just gone.
    fn waiting(&self, ago: u32) -> (bool, bool);
    fn take_nmi(&mut self);
}

pub const C: u8 = 1;
pub const Z: u8 = 2;
pub const I: u8 = 4;
pub const D: u8 = 8;
pub const B: u8 = 16;
pub const U: u8 = 32;
pub const V: u8 = 64;
pub const N: u8 = 128;

/// What the chip's own analogue noise adds to A in ANE and LXA.
const MAGIC: u8 = 0xEE;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Cpu {
    pub a: u8,
    pub x: u8,
    pub y: u8,
    pub s: u8,
    pub p: u8,
    pub pc: u16,
    /// It met an instruction that stops it dead.
    pub jammed: bool,
    /// What it does before the next instruction.
    pub next: Next,
    /// Set by an interrupt's arrival, for the debugger: 1 an IRQ, 2 an NMI, 3 a BRK.
    pub entered: u8,
}
sync_fields!(Cpu { a, x, y, s, p, pc, jammed, next, entered });

#[derive(Clone, Copy, Debug, Default, PartialEq)]
#[repr(u8)]
pub enum Next {
    #[default]
    Instruction,
    Interrupt,
    Reset,
}
impl crate::state::Sync for Next {
    fn sync(&mut self, s: &mut crate::state::State) {
        let mut b = *self as u8;
        crate::state::Sync::sync(&mut b, s);
        *self = [Next::Instruction, Next::Interrupt, Next::Reset][b.min(2) as usize];
    }
}

impl Cpu {
    pub fn reset(&mut self) {
        *self = Cpu { next: Next::Reset, a: self.a, x: self.x, y: self.y, p: self.p | U, s: self.s, ..Cpu::default() };
    }

    #[inline(always)]
    fn fetch(&mut self, b: &mut impl Bus) -> u8 {
        let v = b.fetch(self.pc);
        self.pc = self.pc.wrapping_add(1);
        v
    }
    #[inline(always)]
    fn fetch16(&mut self, b: &mut impl Bus) -> u16 {
        let lo = self.fetch(b) as u16;
        lo | (self.fetch(b) as u16) << 8
    }
    fn push(&mut self, b: &mut impl Bus, v: u8) {
        b.write(0x100 | self.s as u16, v);
        self.s = self.s.wrapping_sub(1);
    }
    fn pull(&mut self, b: &mut impl Bus) -> u8 {
        self.s = self.s.wrapping_add(1);
        b.read(0x100 | self.s as u16)
    }

    #[inline(always)]
    fn nz(&mut self, v: u8) {
        self.p = self.p & !(N | Z) | v & N | if v == 0 { Z } else { 0 };
    }
    fn set(&mut self, f: u8, on: bool) {
        self.p = if on { self.p | f } else { self.p & !f };
    }

    // Where the operand is.
    fn zp(&mut self, b: &mut impl Bus) -> u16 {
        self.fetch(b) as u16
    }
    fn zpi(&mut self, b: &mut impl Bus, i: u8) -> u16 {
        let a = self.fetch(b);
        b.idle(a as u16);
        a.wrapping_add(i) as u16
    }
    /// Indexed: always with the extra cycle when it writes, and only on crossing a page otherwise.
    #[inline(always)]
    fn index(&mut self, b: &mut impl Bus, base: u16, i: u8, writes: bool) -> u16 {
        let a = base.wrapping_add(i as u16);
        if writes || (a ^ base) & 0xFF00 != 0 {
            b.idle(base & 0xFF00 | a & 0xFF);
        }
        a
    }
    fn absi(&mut self, b: &mut impl Bus, i: u8, writes: bool) -> u16 {
        let base = self.fetch16(b);
        self.index(b, base, i, writes)
    }
    fn indx(&mut self, b: &mut impl Bus) -> u16 {
        let z = self.zpi(b, self.x) as u8;
        let lo = b.read(z as u16) as u16;
        lo | (b.read(z.wrapping_add(1) as u16) as u16) << 8
    }
    fn pointer(&mut self, b: &mut impl Bus) -> u16 {
        let z = self.fetch(b);
        let lo = b.read(z as u16) as u16;
        lo | (b.read(z.wrapping_add(1) as u16) as u16) << 8
    }
    fn indy(&mut self, b: &mut impl Bus, writes: bool) -> u16 {
        let base = self.pointer(b);
        self.index(b, base, self.y, writes)
    }

    /// The address for the eight regular modes, by the opcode's middle bits.
    #[inline(always)]
    fn address(&mut self, b: &mut impl Bus, op: u8, writes: bool) -> u16 {
        match op & 0x1C {
            0x00 => self.indx(b),
            0x04 => self.zp(b),
            0x0C => self.fetch16(b),
            0x10 => self.indy(b, writes),
            // (STX, LDX and their relations use Y here.)
            0x14 => self.zpi(b, if op & 0xC2 == 0x82 { self.y } else { self.x }),
            0x18 => self.absi(b, self.y, writes),
            _ => self.absi(b, if op & 0xC2 == 0x82 { self.y } else { self.x }, writes),
        }
    }
    /// The value for a reading instruction, immediate ones included.
    #[inline(always)]
    fn value(&mut self, b: &mut impl Bus, op: u8) -> u8 {
        if op & 0x1C == 0x08 || op & 0x9D == 0x80 {
            return self.fetch(b);
        }
        let a = self.address(b, op, false);
        b.read(a)
    }

    fn adc(&mut self, v: u8) {
        let (a, c) = (self.a as i32, (self.p & C) as i32);
        let r = a + v as i32 + c;
        if self.p & D == 0 {
            self.set(V, !(a ^ v as i32) & (a ^ r) & 0x80 != 0);
            self.set(C, r > 255);
            self.a = r as u8;
            self.nz(self.a);
        } else {
            let mut lo = (a & 15) + (v & 15) as i32 + c;
            if lo > 9 {
                lo = ((lo + 6) & 15) + 16;
            }
            let mut t = (a & 0xF0) + (v & 0xF0) as i32 + lo;
            // (Z comes from the binary sum, N and V from half way.)
            self.set(Z, r & 255 == 0);
            self.set(N, t & 0x80 != 0);
            self.set(V, !(a ^ v as i32) & (a ^ t) & 0x80 != 0);
            if t > 0x9F {
                t += 0x60;
            }
            self.set(C, t > 255);
            self.a = t as u8;
        }
    }
    fn sbc(&mut self, v: u8) {
        let (a, c) = (self.a as i32, (self.p & C) as i32);
        let r = a - v as i32 - 1 + c;
        let mut out = r as u8;
        if self.p & D != 0 {
            let mut lo = (a & 15) - (v & 15) as i32 - 1 + c;
            if lo < 0 {
                lo = ((lo - 6) & 15) - 16;
            }
            let mut t = (a & 0xF0) - (v & 0xF0) as i32 + lo;
            if t < 0 {
                t -= 0x60;
            }
            out = t as u8;
        }
        self.set(V, (a ^ v as i32) & (a ^ r) & 0x80 != 0);
        self.set(C, r >= 0);
        self.nz(r as u8);
        self.a = out;
    }
    fn compare(&mut self, r: u8, v: u8) {
        self.set(C, r >= v);
        self.nz(r.wrapping_sub(v));
    }
    /// The eight that change a value where it is, by the opcode's top bits.
    fn modify(&mut self, op: u8, v: u8) -> u8 {
        let c = self.p & C;
        let r = match op >> 5 {
            0 => v << 1,
            1 => v << 1 | c,
            2 => v >> 1,
            3 => v >> 1 | c << 7,
            6 => v.wrapping_sub(1),
            _ => v.wrapping_add(1),
        };
        match op >> 5 {
            0 | 1 => self.set(C, v & 0x80 != 0),
            2 | 3 => self.set(C, v & 1 != 0),
            _ => {}
        }
        self.nz(r);
        r
    }
    /// ORA, AND, EOR, ADC, (STA), LDA, CMP, SBC.
    #[inline(always)]
    fn arithmetic(&mut self, op: u8, v: u8) {
        match op >> 5 {
            0 => self.a |= v,
            1 => self.a &= v,
            2 => self.a ^= v,
            3 => return self.adc(v),
            5 => self.a = v,
            6 => return self.compare(self.a, v),
            _ => return self.sbc(v),
        }
        self.nz(self.a);
    }

    /// SHA, SHX, SHY and TAS: the value is spoilt by the address's high byte, and the address by the value on crossing a page.
    fn spoilt(&mut self, b: &mut impl Bus, base: u16, i: u8, v: u8) {
        let a = base.wrapping_add(i as u16);
        b.idle(base & 0xFF00 | a & 0xFF);
        let high = (base >> 8) as u8;
        let r = v & high.wrapping_add(1);
        let a = if (a ^ base) & 0xFF00 != 0 { a & 0xFF | ((v & high.wrapping_add(1)) as u16) << 8 } else { a };
        b.write(a, r);
    }

    fn interrupt(&mut self, b: &mut impl Bus, brk: bool) {
        if brk {
            self.fetch(b);
        } else {
            b.idle(self.pc);
            b.idle(self.pc);
        }
        self.push(b, (self.pc >> 8) as u8);
        self.push(b, self.pc as u8);
        // (An NMI that comes by now takes over, whatever this began as.)
        let nmi = b.waiting(0).1;
        self.push(b, self.p & !B | U | if brk { B } else { 0 });
        if nmi {
            b.take_nmi();
        }
        self.entered = if nmi { 2 } else if brk { 3 } else { 1 };
        self.p |= I;
        let v = if nmi { 0xFFFA } else { 0xFFFE };
        let lo = b.read(v) as u16;
        self.pc = lo | (b.read(v + 1) as u16) << 8;
    }

    /// One instruction, or going to an interrupt's handler.
    pub fn step(&mut self, b: &mut impl Bus) {
        if self.jammed {
            b.idle(0xFFFF);
            return;
        }
        match std::mem::take(&mut self.next) {
            Next::Instruction => {}
            Next::Interrupt => return self.interrupt(b, false),
            Next::Reset => {
                b.idle(self.pc);
                b.idle(self.pc);
                for _ in 0..3 {
                    b.idle(0x100 | self.s as u16);
                    self.s = self.s.wrapping_sub(1);
                }
                self.p |= I | U;
                let lo = b.read(0xFFFC) as u16;
                self.pc = lo | (b.read(0xFFFD) as u16) << 8;
                return;
            }
        }
        let masked = self.p & I != 0;
        let op = self.fetch(b);
        // (Which cycle's interrupts count, and with which I.)
        let mut ago = 1;
        let mut masked_then = None;
        match op {
            0x00 => return self.interrupt(b, true),
            0x20 => {
                let lo = self.fetch(b) as u16;
                b.idle(0x100 | self.s as u16);
                self.push(b, (self.pc >> 8) as u8);
                self.push(b, self.pc as u8);
                self.pc = lo | (b.fetch(self.pc) as u16) << 8;
            }
            0x40 => {
                b.idle(self.pc);
                b.idle(0x100 | self.s as u16);
                self.p = self.pull(b) & !B | U;
                let lo = self.pull(b) as u16;
                self.pc = lo | (self.pull(b) as u16) << 8;
            }
            0x60 => {
                b.idle(self.pc);
                b.idle(0x100 | self.s as u16);
                let lo = self.pull(b) as u16;
                self.pc = lo | (self.pull(b) as u16) << 8;
                b.idle(self.pc);
                self.pc = self.pc.wrapping_add(1);
            }
            0x4C => self.pc = self.fetch16(b),
            0x6C => {
                let a = self.fetch16(b);
                let lo = b.read(a) as u16;
                self.pc = lo | (b.read(a & 0xFF00 | a.wrapping_add(1) & 0xFF) as u16) << 8;
            }
            0x08 | 0x48 => {
                b.idle(self.pc);
                let v = if op == 0x08 { self.p | B | U } else { self.a };
                self.push(b, v);
            }
            0x28 | 0x68 => {
                b.idle(self.pc);
                b.idle(0x100 | self.s as u16);
                let v = self.pull(b);
                if op == 0x28 {
                    self.p = v & !B | U;
                    masked_then = Some(masked);
                } else {
                    self.a = v;
                    self.nz(v);
                }
            }
            // Branches.
            _ if op & 0x1F == 0x10 => {
                let d = self.fetch(b) as i8;
                let f = [N, V, C, Z][op as usize >> 6];
                if (self.p & f != 0) == (op & 0x20 != 0) {
                    b.idle(self.pc);
                    let to = self.pc.wrapping_add(d as u16);
                    if (to ^ self.pc) & 0xFF00 != 0 {
                        b.idle(self.pc & 0xFF00 | to & 0xFF);
                    } else {
                        // (It doesn't look again for this extra cycle.)
                        ago = 2;
                    }
                    self.pc = to;
                }
            }
            // The one-byte ones.
            0x0A | 0x2A | 0x4A | 0x6A => {
                b.idle(self.pc);
                self.a = self.modify(op, self.a);
            }
            0x18 | 0x38 | 0x58 | 0x78 | 0xB8 | 0xD8 | 0xF8 | 0x88 | 0xC8 | 0xCA | 0xE8 | 0x8A | 0x98 | 0x9A | 0xA8 | 0xAA | 0xBA | 0xEA | 0x1A | 0x3A | 0x5A | 0x7A | 0xDA | 0xFA => {
                b.idle(self.pc);
                match op {
                    0x18 | 0x38 => self.set(C, op & 0x20 != 0),
                    0x58 | 0x78 => {
                        self.set(I, op & 0x20 != 0);
                        masked_then = Some(masked);
                    }
                    0xB8 => self.set(V, false),
                    0xD8 | 0xF8 => self.set(D, op & 0x20 != 0),
                    0x88 | 0xC8 => {
                        self.y = if op == 0xC8 { self.y.wrapping_add(1) } else { self.y.wrapping_sub(1) };
                        self.nz(self.y);
                    }
                    0xCA | 0xE8 => {
                        self.x = if op == 0xE8 { self.x.wrapping_add(1) } else { self.x.wrapping_sub(1) };
                        self.nz(self.x);
                    }
                    0x8A | 0x98 => {
                        self.a = if op == 0x8A { self.x } else { self.y };
                        self.nz(self.a);
                    }
                    0x9A => self.s = self.x,
                    0xA8 => {
                        self.y = self.a;
                        self.nz(self.y);
                    }
                    0xAA | 0xBA => {
                        self.x = if op == 0xAA { self.a } else { self.s };
                        self.nz(self.x);
                    }
                    _ => {}
                }
            }
            0x02 | 0x12 | 0x22 | 0x32 | 0x42 | 0x52 | 0x62 | 0x72 | 0x92 | 0xB2 | 0xD2 | 0xF2 => {
                b.idle(self.pc);
                self.jammed = true;
                return;
            }
            // Undocumented immediates.
            0x0B | 0x2B => {
                self.a &= self.fetch(b);
                self.nz(self.a);
                self.set(C, self.a & 0x80 != 0);
            }
            0x4B => {
                self.a &= self.fetch(b);
                self.a = self.modify(op, self.a);
            }
            0x6B => {
                let v = self.a & self.fetch(b);
                let c = self.p & C;
                let r = v >> 1 | c << 7;
                self.nz(r);
                self.set(V, (r ^ r << 1) & 0x40 != 0);
                self.a = r;
                if self.p & D != 0 {
                    self.set(N, c != 0);
                    if (v & 15) + (v & 1) > 5 {
                        self.a = self.a & 0xF0 | self.a.wrapping_add(6) & 15;
                    }
                    let carry = (v & 0xF0) as u16 + (v & 0x10) as u16 > 0x50;
                    if carry {
                        self.a = self.a.wrapping_add(0x60);
                    }
                    self.set(C, carry);
                } else {
                    self.set(C, r & 0x40 != 0);
                }
            }
            0x8B => {
                self.a = (self.a | MAGIC) & self.x & self.fetch(b);
                self.nz(self.a);
            }
            0xAB => {
                self.a = (self.a | MAGIC) & self.fetch(b);
                self.x = self.a;
                self.nz(self.a);
            }
            0xCB => {
                let v = self.fetch(b);
                let r = self.a & self.x;
                self.set(C, r >= v);
                self.x = r.wrapping_sub(v);
                self.nz(self.x);
            }
            0xEB => {
                let v = self.fetch(b);
                self.sbc(v);
            }
            0x93 => {
                let base = self.pointer(b);
                self.spoilt(b, base, self.y, self.a & self.x);
            }
            0x9B | 0x9C | 0x9E | 0x9F => {
                let base = self.fetch16(b);
                if op == 0x9B {
                    self.s = self.a & self.x;
                }
                let (i, v) = match op {
                    0x9C => (self.x, self.y),
                    0x9E => (self.y, self.x),
                    _ => (self.y, self.a & self.x),
                };
                self.spoilt(b, base, i, v);
            }
            0xBB => {
                let a = self.absi(b, self.y, false);
                let v = b.read(a) & self.s;
                (self.a, self.x, self.s) = (v, v, v);
                self.nz(v);
            }
            // BIT.
            0x24 | 0x2C => {
                let a = self.address(b, op, false);
                let v = b.read(a);
                self.p = self.p & !(N | V | Z) | v & (N | V) | if v & self.a == 0 { Z } else { 0 };
            }
            // Stores.
            0x81 | 0x85 | 0x8D | 0x91 | 0x95 | 0x99 | 0x9D | 0x84 | 0x8C | 0x94 | 0x86 | 0x8E | 0x96 | 0x83 | 0x87 | 0x8F | 0x97 => {
                let a = self.address(b, op, true);
                b.write(a, [self.y, self.a, self.x, self.a & self.x][op as usize & 3]);
            }
            // Loads and compares of X and Y.
            0xA0 | 0xA4 | 0xAC | 0xB4 | 0xBC => {
                self.y = self.value(b, op);
                self.nz(self.y);
            }
            0xA2 | 0xA6 | 0xAE | 0xB6 | 0xBE => {
                self.x = self.value(b, op);
                self.nz(self.x);
            }
            0xC0 | 0xC4 | 0xCC => {
                let v = self.value(b, op);
                self.compare(self.y, v);
            }
            0xE0 | 0xE4 | 0xEC => {
                let v = self.value(b, op);
                self.compare(self.x, v);
            }
            // LAX.
            0xA3 | 0xA7 | 0xAF | 0xB3 | 0xB7 | 0xBF => {
                self.a = self.value(b, op);
                self.x = self.a;
                self.nz(self.a);
            }
            // NOPs that read.
            _ if op & 3 == 0 || matches!(op, 0x82 | 0x89 | 0xC2 | 0xE2) => {
                self.value(b, op);
            }
            _ if op & 3 == 1 => {
                let v = self.value(b, op);
                self.arithmetic(op, v);
            }
            // Those that change memory, and the undocumented ones that go on to use it.
            _ => {
                let a = self.address(b, op, true);
                let v = b.read(a);
                b.write(a, v);
                let r = self.modify(op, v);
                b.write(a, r);
                if op & 1 != 0 {
                    self.arithmetic(op, r);
                }
            }
        }
        let (irq, nmi) = b.waiting(ago);
        if nmi || irq && !masked_then.unwrap_or(self.p & I != 0) {
            self.next = Next::Interrupt;
        }
    }
}
