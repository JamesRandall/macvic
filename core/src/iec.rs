//! The serial bus, and what's on it that isn't a whole computer of its own: drives without their ROM, and
//! the printer. It takes part a signal at a time, so any KERNAL's routines work with it.

use crate::state::{State, Sync};
use crate::sync_fields;

/// What the devices do with what they're told.
pub trait Devices {
    fn present(&self, device: u8) -> bool;
    fn open(&mut self, device: u8, channel: usize, name: &[u8]);
    fn close(&mut self, device: u8, channel: usize);
    fn write(&mut self, device: u8, channel: usize, v: u8);
    /// The computer's stopped talking to it.
    fn done(&mut self, device: u8, channel: usize);
    fn read(&mut self, device: u8, channel: usize) -> Option<(u8, bool)>;
}

#[derive(Clone, Copy, Default, PartialEq, Debug)]
#[repr(u8)]
enum Step {
    #[default]
    Idle,
    // Listening.
    Called,
    WaitReady,
    Ready,
    Last,
    BitLow,
    BitHigh,
    // Talking.
    Turn,
    Think,
    Offer,
    LastHeard,
    LastDone,
    Begin,
    Low,
    High,
    Taken,
    End,
}
const STEPS: [Step; 17] = [Step::Idle, Step::Called, Step::WaitReady, Step::Ready, Step::Last, Step::BitLow, Step::BitHigh, Step::Turn, Step::Think, Step::Offer, Step::LastHeard, Step::LastDone, Step::Begin, Step::Low, Step::High, Step::Taken, Step::End];
impl Sync for Step {
    fn sync(&mut self, s: &mut State) {
        let mut b = *self as u8;
        b.sync(s);
        *self = STEPS[b as usize % STEPS.len()];
    }
}

/// The lines: true is pulled low, by anyone.
#[derive(Clone, Copy, Default, PartialEq, Debug)]
pub struct Lines {
    pub atn: bool,
    pub clk: bool,
    pub data: bool,
}

#[derive(Default, Debug)]
pub struct Virtual {
    step: Step,
    t: u32,
    /// What it's pulling.
    pub clk: bool,
    pub data: bool,
    atn: bool,
    listener: u8,
    talker: u8,
    channel: u8,
    /// A name's coming.
    opening: bool,
    name: Vec<u8>,
    byte: u8,
    bit: u8,
    eoi: bool,
    /// Counts bytes either way, for the lights.
    pub moved: u32,
}
impl Sync for Virtual {
    fn sync(&mut self, s: &mut State) {
        self.step.sync(s);
        self.t.sync(s);
        self.moved.sync(s);
        for x in [&mut self.clk, &mut self.data, &mut self.atn, &mut self.opening, &mut self.eoi] {
            x.sync(s);
        }
        for x in [&mut self.listener, &mut self.talker, &mut self.channel, &mut self.byte, &mut self.bit] {
            x.sync(s);
        }
        s.vec(&mut self.name, 256);
    }
}
sync_fields!(Lines { atn, clk, data });

impl Virtual {
    fn go(&mut self, s: Step) {
        (self.step, self.t) = (s, 0);
    }
    pub fn reset(&mut self) {
        *self = Virtual { moved: self.moved, ..Virtual::default() };
    }

    /// A cycle. `l` is what everyone else is doing to the bus.
    #[inline(always)]
    pub fn tick(&mut self, l: Lines, any: bool, d: &mut impl Devices) {
        if self.step == Step::Idle && l.atn == self.atn {
            return;
        }
        self.run(l, any, d);
    }
    fn run(&mut self, l: Lines, any: bool, d: &mut impl Devices) {
        self.t += 1;
        if l.atn != self.atn {
            self.atn = l.atn;
            if l.atn {
                if !any {
                    return;
                }
                // Attention: whatever was going on, everyone listens.
                (self.clk, self.data, self.eoi) = (false, true, false);
                self.go(Step::Called);
            } else if self.talker != 0 {
                self.go(Step::Turn);
            } else if self.listener != 0 {
                self.data = true;
                self.go(Step::WaitReady);
            } else {
                (self.clk, self.data) = (false, false);
                self.go(Step::Idle);
            }
            return;
        }
        match self.step {
            Step::Idle | Step::End => {}
            Step::Called => {
                if l.clk {
                    self.go(Step::WaitReady);
                }
            }
            Step::WaitReady => {
                if !l.clk && self.t > 20 {
                    self.data = false;
                    self.go(Step::Ready);
                }
            }
            Step::Ready => {
                if l.clk {
                    (self.bit, self.byte) = (0, 0);
                    self.go(Step::BitLow);
                } else if self.t > 220 && !self.atn && !self.eoi {
                    // It's taking its time, which says that this is the last one.
                    (self.data, self.eoi) = (true, true);
                    self.go(Step::Last);
                }
            }
            Step::Last => {
                if self.t > 60 {
                    self.data = false;
                    self.go(Step::Ready);
                }
            }
            Step::BitLow => {
                if !l.clk {
                    self.byte = self.byte >> 1 | (!l.data as u8) << 7;
                    self.go(Step::BitHigh);
                }
            }
            Step::BitHigh => {
                if l.clk {
                    self.bit += 1;
                    if self.bit < 8 {
                        self.go(Step::BitLow);
                    } else {
                        self.data = true;
                        self.moved += 1;
                        if self.atn { self.told(self.byte, d) } else { self.heard(self.byte, d) }
                        self.eoi = false;
                        self.go(Step::WaitReady);
                    }
                }
            }

            Step::Turn => {
                if !l.clk {
                    (self.clk, self.data) = (true, false);
                    self.go(Step::Think);
                }
            }
            Step::Think => {
                if self.t > 100 {
                    self.clk = false;
                    match d.read(self.talker, self.channel as usize) {
                        Some((v, last)) => {
                            (self.byte, self.eoi, self.bit) = (v, last, 0);
                            self.go(Step::Offer);
                        }
                        // (Nothing to say: it finds out by waiting.)
                        None => self.go(Step::End),
                    }
                }
            }
            Step::Offer => {
                if !l.data && self.t > 10 {
                    self.go(if self.eoi { Step::LastHeard } else { Step::Begin });
                }
            }
            Step::LastHeard => {
                if l.data {
                    self.go(Step::LastDone);
                }
            }
            Step::LastDone => {
                if !l.data {
                    self.go(Step::Begin);
                }
            }
            Step::Begin => {
                // (The computer must have time to see DATA let go.)
                if self.t > 50 {
                    self.clk = true;
                    self.go(Step::Low);
                }
            }
            Step::Low => {
                if self.t == 45 {
                    self.data = self.byte >> self.bit & 1 == 0;
                } else if self.t > 80 {
                    self.clk = false;
                    self.go(Step::High);
                }
            }
            Step::High => {
                if self.t > 80 {
                    self.clk = true;
                    self.bit += 1;
                    if self.bit < 8 {
                        self.go(Step::Low);
                    } else {
                        self.data = false;
                        self.moved += 1;
                        self.go(Step::Taken);
                    }
                }
            }
            Step::Taken => {
                if l.data && self.t > 5 {
                    if self.eoi {
                        self.clk = false;
                        self.go(Step::End);
                    } else {
                        self.go(Step::Think);
                    }
                }
            }
        }
    }

    /// A byte under attention: who's to do what.
    fn told(&mut self, v: u8, d: &mut impl Devices) {
        let n = v & 31;
        match v {
            0x3F => {
                self.finish(d);
                self.listener = 0;
            }
            0x5F => self.talker = 0,
            0x20..=0x3E => {
                self.finish(d);
                self.listener = if d.present(n) { n } else { 0 };
                self.channel = 0;
            }
            0x40..=0x5E => {
                self.finish(d);
                (self.talker, self.listener, self.channel) = (if d.present(n) { n } else { 0 }, 0, 0);
            }
            0x60..=0x7F => self.channel = v & 15,
            0xE0..=0xEF if self.listener != 0 => d.close(self.listener, v as usize & 15),
            // (With a file that has no second address, the KERNAL says this and goes straight on to what's to be printed.)
            0xF0..=0xFF if self.listener == 4 => self.channel = v & 15,
            0xF0..=0xFF if self.listener != 0 => {
                (self.channel, self.opening) = (v & 15, true);
                self.name.clear();
            }
            _ => {}
        }
    }
    fn heard(&mut self, v: u8, d: &mut impl Devices) {
        if self.opening {
            if self.name.len() < 250 {
                self.name.push(v);
            }
        } else {
            d.write(self.listener, self.channel as usize, v);
        }
    }
    fn finish(&mut self, d: &mut impl Devices) {
        if self.listener == 0 {
            return;
        }
        if std::mem::take(&mut self.opening) {
            d.open(self.listener, self.channel as usize, &std::mem::take(&mut self.name));
        } else {
            d.done(self.listener, self.channel as usize);
        }
    }
}
