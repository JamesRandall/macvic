//! The VIC-I's sound: three square waves, a noise, and a volume that's a voice of its own if it's changed quickly.
//!
//! Each square is really eight bits going round, which is how changing a register at the right moment makes
//! other waves of it, and the noise is a longer register that feeds one.

use crate::state::{State, Sync};
use crate::sync_fields;

pub const RATE: u32 = 44_100;

#[derive(Clone, Copy, Default)]
pub struct Voice {
    pub reg: u8,
    count: u16,
    bits: u8,
}
sync_fields!(Voice { reg, count, bits });

pub struct Sound {
    pub voices: [Voice; 4],
    pub volume: u8,
    noise: u16,
    hz: u32,
    /// Added up so far for the next sample, and how far there is to go, in 44100ths of a cycle.
    total: f32,
    cycles: u32,
    due: u32,
    low: [f32; 2],
    high: f32,
    /// The tape and the drives' noises.
    pub extra: f32,
    pub output: Vec<i16>,
    pub muted: [bool; 4],
    pub peaks: [f32; 4],
}

impl Sound {
    pub fn new(hz: u32) -> Sound {
        Sound { voices: [Voice { count: 1, ..Voice::default() }; 4], volume: 0, noise: 0, hz, total: 0.0, cycles: 0, due: hz, low: [0.0; 2], high: 0.0, extra: 0.0, output: vec![], muted: [false; 4], peaks: [0.0; 4] }
    }

    /// A voice's note, in hertz.
    pub fn hertz(&self, i: usize) -> f64 {
        self.hz as f64 / Sound::period(self.voices[i].reg, i) as f64 / 16.0
    }
    /// Cycles between one bit and the next.
    fn period(reg: u8, i: usize) -> u16 {
        let n = !reg as u16 & 127;
        (if n == 0 { 128 } else { n }) << (4 - i)
    }

    pub fn write(&mut self, r: u16, v: u8) {
        match r & 15 {
            n @ 10..=13 => self.voices[n as usize - 10].reg = v,
            14 => self.volume = v & 15,
            _ => {}
        }
    }

    fn step(&mut self, i: usize) {
        let v = &mut self.voices[i];
        v.count = Sound::period(v.reg, i);
        let on = v.reg >> 7;
        if i == 3 {
            // The long register moves each time, and the short one when a one comes out of it.
            let n = self.noise;
            let bit = |b: u16| n >> b & 1;
            let next = bit(3) ^ bit(12) ^ bit(14) ^ bit(15) ^ 1;
            self.noise = n << 1 | (1 ^ (next & on as u16));
            if n & 1 != 0 || self.noise & 1 == 0 {
                return;
            }
        }
        v.bits = v.bits << 1 | (!v.bits >> 7 & on);
    }

    /// What it's putting out now. Louder isn't quite in proportion, with several at once.
    fn level(&self) -> f32 {
        let mut n = 0.0;
        for (i, v) in self.voices.iter().enumerate() {
            if v.bits & 1 != 0 && !self.muted[i] && (i < 3 || v.reg & 0x80 != 0) {
                n += 1.0;
            }
        }
        // (Even with nothing on there's something for the volume to turn up.)
        let x = (0.55 + n) * self.volume as f32 / 15.0;
        x / (1.0 + 0.09 * x)
    }

    pub fn run(&mut self, mut cycles: u32) {
        for (i, v) in self.voices.iter().enumerate() {
            if v.reg & 0x80 != 0 {
                self.peaks[i] = self.peaks[i].max(self.volume as f32 / 15.0);
            }
        }
        let mut level = self.level();
        while cycles > 0 {
            let sample = self.due.div_ceil(RATE);
            let n = self.voices.iter().map(|v| v.count as u32).min().unwrap().min(cycles).min(sample);
            cycles -= n;
            self.total += level * n as f32;
            self.cycles += n;
            let mut changed = false;
            for i in 0..4 {
                self.voices[i].count -= n as u16;
                if self.voices[i].count == 0 {
                    self.step(i);
                    changed = true;
                }
            }
            if changed {
                level = self.level();
            }
            if n == sample {
                self.due = self.due + self.hz - n * RATE;
                self.sample();
            } else {
                self.due -= n * RATE;
            }
        }
    }
    fn sample(&mut self) {
        let x = self.total / self.cycles as f32;
        (self.total, self.cycles) = (0.0, 0);
        // The rounding off of a wire to the television, and what holds back the parts too low to hear.
        self.low[0] += (x - self.low[0]) * 0.62;
        self.low[1] += (self.low[0] - self.low[1]) * 0.72;
        self.high += (self.low[1] - self.high) * 0.0035;
        if self.output.len() < RATE as usize * 4 {
            self.output.push(((self.low[1] - self.high + self.extra) * 9_000.0).clamp(-32_767.0, 32_767.0) as i16);
        }
    }
}

impl Sync for Sound {
    fn sync(&mut self, s: &mut State) {
        self.voices.sync(s);
        self.volume.sync(s);
        self.noise.sync(s);
        self.hz.sync(s);
        self.cycles.sync(s);
        self.due.sync(s);
        let [low, lower] = &mut self.low;
        for x in [&mut self.total, low, lower, &mut self.high, &mut self.extra] {
            let mut b = x.to_bits();
            b.sync(s);
            *x = f32::from_bits(b);
        }
        if s.loading() {
            for (i, v) in self.voices.iter_mut().enumerate() {
                v.count = v.count.clamp(1, 128 << (4 - i));
            }
            (self.hz, self.due) = (self.hz.clamp(1_000_000, 1_200_000), self.due.clamp(1, 1_300_000));
            if !self.total.is_finite() || self.low.iter().any(|x| !x.is_finite()) || !self.high.is_finite() || !self.extra.is_finite() {
                (self.total, self.low, self.high, self.extra) = (0.0, [0.0; 2], 0.0, 0.0);
            }
        }
    }
}
