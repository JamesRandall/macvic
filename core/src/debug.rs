//! The debugger: breakpoints of every sort, stepping, tracing and profiling.
//! None of it changes what the machine does, only when it stops.

use crate::expr::{self, Scope};
use crate::video::Video;
use crate::machine::{Access, Bus, Stop, Watch, Vic, WATCH_READ, WATCH_WRITE};
use crate::symbols::Symbols;
use crate::{basic, disasm};
use std::collections::VecDeque;

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Kind {
    Execute,
    Read,
    Write,
    Access,
    /// The processor takes an interrupt: 0 for either, 1 an IRQ, 2 an NMI.
    Interrupt,
    /// It runs into something that isn't a program: an instruction that jams it, or a BRK.
    Crash,
    /// The beam gets to a line.
    Scanline,
    /// BASIC gets to a line; `address` is its number.
    Basic,
}
pub const KINDS: [(&str, Kind); 8] = [
    ("execute", Kind::Execute), ("read", Kind::Read), ("write", Kind::Write), ("access", Kind::Access),
    ("interrupt", Kind::Interrupt), ("crash", Kind::Crash), ("scanline", Kind::Scanline), ("basic", Kind::Basic),
];
pub const SOURCES: [&str; 3] = ["any", "irq", "nmi"];

#[derive(Clone, Debug)]
pub struct Breakpoint {
    pub id: u32,
    pub kind: Kind,
    pub address: u32,
    pub length: u32,
    /// Only when this is true (if it isn't empty).
    pub condition: String,
    /// Write this to the log, and carry on.
    pub log: String,
    /// Let it pass this many times first.
    pub ignore: u32,
    pub hits: u32,
    pub enabled: bool,
}

/// What a step is waiting for.
#[derive(Clone, PartialEq, Debug)]
pub enum Goal {
    Instructions(u64),
    /// An address, with the stack at least this high (so not in a deeper call).
    At { pc: u16, sp: u8 },
    /// The stack above this: the call's returned.
    Out(u8),
    Frame(u64),
    /// A line of the picture, after a time.
    Scanline(u16, u64),
    Interrupt,
    /// Another source line: `over` stays out of calls; `away` is where a call being stepped over returns to.
    Line { file: String, line: u32, over: bool, away: Option<(u16, u8)> },
    /// Another line of BASIC, or the same again, or that it's finished. The line, and the statement in it.
    Basic { line: u16, at: u16 },
}

#[derive(Clone, Debug, Default)]
pub struct Reason {
    /// "breakpoint" or "step".
    pub kind: String,
    pub text: String,
    pub breakpoint: Option<u32>,
}

#[derive(Clone, Copy)]
pub struct Traced {
    pub pc: u16,
    pub op: [u8; 3],
    pub at: u64,
    /// The registers after it.
    pub a: u8,
    pub x: u8,
    pub y: u8,
    pub p: u8,
    pub s: u8,
}

pub struct LogLine {
    pub number: u64,
    pub at: u64,
    pub text: String,
}

pub struct Debugger {
    pub breakpoints: Vec<Breakpoint>,
    next_id: u32,
    /// Addresses with an execution breakpoint.
    marked: Vec<u64>,
    any_execute: bool,
    any_interrupt: bool,
    any_basic: bool,
    any_crash: bool,
    any_scanline: bool,
    line: u16,
    pub goal: Option<Goal>,
    pub reason: Option<Reason>,
    /// Don't stop at the instruction execution's resuming from (the time it was at).
    pub pass: u64,
    pub trace_on: bool,
    pub trace: VecDeque<Traced>,
    pub trace_size: usize,
    /// Cycles spent on, and times through, each address.
    pub profile_on: bool,
    pub cycles: Vec<u64>,
    pub counts: Vec<u32>,
    pub log: VecDeque<LogLine>,
    pub log_total: u64,
}

impl Default for Debugger {
    fn default() -> Self {
        Debugger {
            breakpoints: vec![], next_id: 1, marked: vec![0; 1024], any_execute: false, any_interrupt: false, any_basic: false, any_crash: false, any_scanline: false, line: 0, goal: None, reason: None,
            pass: u64::MAX, trace_on: false, trace: VecDeque::new(), trace_size: 1 << 16, profile_on: false, cycles: vec![], counts: vec![], log: VecDeque::new(), log_total: 0,
        }
    }
}

/// Registers, symbols and memory, for expressions.
pub struct View<'a> {
    pub c: &'a Vic,
    pub symbols: &'a Symbols,
}
impl Scope for View<'_> {
    fn name(&self, n: &str) -> Option<i64> {
        register(self.c, n).map(i64::from).or_else(|| self.symbols.address(n).map(i64::from))
    }
    fn read(&self, a: u32, bytes: u32) -> u32 {
        (0..bytes).fold(0, |v, i| v | (self.c.bus.peek_any(a.wrapping_add(i)) as u32) << (8 * i))
    }
}

const FLAGS: [(&str, u8); 6] = [("negative", 0x80), ("overflow", 0x40), ("decimal", 8), ("masked", 4), ("zero", 2), ("carry", 1)];

/// A register's value, or something else about the machine.
pub fn register(c: &Vic, n: &str) -> Option<u32> {
    let l = n.to_lowercase();
    let z = &c.cpu;
    Some(match l.as_str() {
        "a" => z.a as u32,
        "x" => z.x as u32,
        "y" => z.y as u32,
        "sp" | "s" => z.s as u32,
        "p" => z.p as u32,
        "pc" | "*" => z.pc as u32,
        "frame" => c.bus.video.frames,
        "scanline" => c.bus.video.line as u32,
        "cycle" => c.bus.video.cycle as u32,
        "cycles" => c.bus.now as u32,
        "bank" => c.bus.cart.as_ref().map_or(0, |c| c.bank as u32),
        "screen" => Video::address(c.bus.video.screen()) as u32,
        "basicline" => basic_line(c) as u32,
        l => return FLAGS.iter().find(|f| f.0 == l).map(|f| (z.p & f.1 != 0) as u32),
    })
}

pub fn set_register(c: &mut Vic, n: &str, v: u32) -> bool {
    let z = &mut c.cpu;
    match n.to_lowercase().as_str() {
        "a" => z.a = v as u8,
        "x" => z.x = v as u8,
        "y" => z.y = v as u8,
        "sp" | "s" => z.s = v as u8,
        "p" => z.p = v as u8 | 0x20,
        "pc" => (z.pc, z.jammed) = (v as u16, false),
        l => match FLAGS.iter().find(|f| f.0 == l) {
            Some(f) => z.p = if v != 0 { z.p | f.1 } else { z.p & !f.1 },
            None => return false,
        },
    }
    true
}

fn word(c: &Vic, a: u16) -> u16 {
    u16::from_le_bytes([c.bus.ram[a as usize], c.bus.ram[a.wrapping_add(1) as usize]])
}

/// The line BASIC's running, or 0.
pub fn basic_line(c: &Vic) -> u16 {
    // (Its high byte's 255 when something typed is running, and at READY it's the last there was: but then the
    // KERNAL's been told that it can say what it's doing.)
    match word(c, basic::CURRENT) {
        n if n >= 0xFA00 || c.bus.ram[0x9D] & 0x80 != 0 => 0,
        n => n,
    }
}

/// If BASIC's about to run a statement: its line, and where it is.
#[inline(always)]
pub fn statement(c: &Vic) -> Option<(u16, u16)> {
    if c.cpu.pc != word(c, basic::STATEMENT) || c.cpu.pc < 0x100 {
        return None;
    }
    Some((basic_line(c), word(c, basic::TEXT))).filter(|s| s.0 > 0)
}
/// If it's the first in its line, which. (It points at what's before it, which there is the line's number.)
fn starting(c: &Vic) -> Option<u16> {
    let (l, at) = statement(c)?;
    (at > 4 && word(c, at - 1) == l && c.bus.ram[at as usize - 4] == 0).then_some(l)
}

pub struct CallFrame {
    pub pc: u16,
    /// How high the stack is under the return address.
    pub sp: u8,
    /// What was called: 0 if it can't be told.
    pub function: u16,
}

/// The calls that led here: words on the stack that come just after a JSR, or from an interrupt.
pub fn call_stack(c: &Vic) -> Vec<CallFrame> {
    let peek = |a: u16| c.bus.peek(a);
    let pair = |a: u16| u16::from_le_bytes([peek(a), peek(a.wrapping_add(1))]);
    let mut out = vec![CallFrame { pc: c.cpu.pc, sp: c.cpu.s, function: 0 }];
    let mut sp = c.cpu.s as u16;
    while sp < 0xFE && out.len() < 40 {
        // (It's the address of the last byte of the JSR.)
        let last = pair(0x101 + sp);
        if last > 2 && peek(last.wrapping_sub(2)) == 0x20 {
            out.last_mut().unwrap().function = pair(last.wrapping_sub(1));
            out.push(CallFrame { pc: last.wrapping_sub(2), sp: sp as u8, function: 0 });
            sp += 2;
        } else {
            sp += 1;
        }
    }
    out
}

impl Debugger {
    pub fn add(&mut self, kind: Kind, address: u32, length: u32) -> &mut Breakpoint {
        let id = self.next_id;
        self.next_id += 1;
        self.breakpoints.push(Breakpoint { id, kind, address, length: length.max(1), condition: String::new(), log: String::new(), ignore: 0, hits: 0, enabled: true });
        self.breakpoints.last_mut().unwrap()
    }

    /// Call after changing the breakpoints.
    pub fn refresh(&mut self, bus: &mut Bus) {
        self.marked.fill(0);
        (self.any_execute, self.any_interrupt, self.any_basic, self.any_crash, self.any_scanline) = (false, false, false, false, false);
        let mut w = Watch { marks: vec![0; 0x10000], hits: vec![] };
        let mut any = false;
        for b in self.breakpoints.iter().filter(|b| b.enabled) {
            let bits = match b.kind {
                Kind::Execute => {
                    self.any_execute = true;
                    for a in b.address..b.address.saturating_add(b.length).min(0x10000) {
                        self.marked[a as usize / 64] |= 1 << (a % 64);
                    }
                    continue;
                }
                Kind::Interrupt => {
                    self.any_interrupt = true;
                    continue;
                }
                Kind::Basic => {
                    self.any_basic = true;
                    continue;
                }
                Kind::Crash => {
                    self.any_crash = true;
                    continue;
                }
                Kind::Scanline => {
                    self.any_scanline = true;
                    continue;
                }
                Kind::Read => WATCH_READ,
                Kind::Write => WATCH_WRITE,
                Kind::Access => WATCH_READ | WATCH_WRITE,
            };
            any = true;
            for a in b.address..b.address.saturating_add(b.length).min(0x10000) {
                w.marks[a as usize] |= bits;
            }
        }
        bus.watch = any.then(|| Box::new(w));
    }

    pub fn active(&self, bus: &Bus) -> bool {
        self.any_execute || self.any_interrupt || self.any_basic || self.any_crash || self.any_scanline || bus.watch.is_some() || self.goal.is_some() || self.trace_on || self.profile_on
    }

    pub fn set_profile(&mut self, on: bool) {
        self.profile_on = on;
        if on && self.cycles.is_empty() {
            self.clear_profile();
        }
    }
    pub fn clear_profile(&mut self) {
        self.cycles = vec![0; 0x10000];
        self.counts = vec![0; 0x10000];
    }

    pub fn write_log(&mut self, at: u64, text: String) {
        self.log_total += 1;
        self.log.push_back(LogLine { number: self.log_total, at, text });
        if self.log.len() > 10_000 {
            self.log.pop_front();
        }
    }

    /// `Vic::run`, watching.
    pub fn run(&mut self, c: &mut Vic, target: u64, frame: bool, symbols: &Symbols) -> Stop {
        self.reason = None;
        self.line = c.bus.video.line;
        while c.bus.now < target {
            if c.bus.now != self.pass {
                if let Some(r) = self.before(c, symbols) {
                    self.reason = Some(r);
                    self.goal = None;
                    return Stop::Debugger;
                }
            }
            if self.step(c, symbols) {
                self.goal = None;
                return Stop::Debugger;
            }
            if c.bus.video.frame_ready {
                c.bus.video.frame_ready = false;
                if matches!(self.goal, Some(Goal::Frame(n)) if c.bus.video.frames as u64 >= n) {
                    return self.reached("a frame");
                }
                if frame {
                    return Stop::Frame;
                }
            }
            if matches!(self.goal, Some(Goal::Scanline(line, after)) if c.bus.now > after && c.bus.video.line == line) {
                return self.reached("a scanline");
            }
        }
        Stop::Done
    }

    fn reached(&mut self, what: &str) -> Stop {
        self.goal = None;
        self.reason = Some(stepped(&format!("Stepped to {what}.")));
        Stop::Debugger
    }

    /// One instruction, recorded. True if something in it should stop the machine.
    fn step(&mut self, c: &mut Vic, symbols: &Symbols) -> bool {
        let (pc, at, sp, jammed) = (c.cpu.pc, c.bus.now, c.cpu.s, c.cpu.jammed);
        c.cpu.entered = 0;
        let op = [0u16, 1, 2].map(|i| c.bus.peek(pc.wrapping_add(i)));
        c.step();
        let entered = c.cpu.entered;
        let ran = !matches!(entered, 1 | 2) && !jammed;
        if self.profile_on && ran {
            self.cycles[pc as usize] += c.bus.now - at;
            self.counts[pc as usize] = self.counts[pc as usize].saturating_add(1);
        }
        if self.trace_on && ran {
            if self.trace.len() >= self.trace_size {
                self.trace.pop_front();
            }
            let z = &c.cpu;
            self.trace.push_back(Traced { pc, op, at, a: z.a, x: z.x, y: z.y, p: z.p, s: z.s });
        }
        if c.bus.watch.as_ref().is_some_and(|w| !w.hits.is_empty()) {
            let hits = std::mem::take(&mut c.bus.watch.as_mut().unwrap().hits);
            for h in hits {
                if let Some(r) = self.watched(c, symbols, pc, &h) {
                    self.reason = Some(r);
                    return true;
                }
            }
        }
        let crashed = c.cpu.jammed && !jammed || entered == 3;
        if self.any_interrupt && matches!(entered, 1 | 2) || self.any_crash && crashed {
            let (kind, text) = match entered {
                1 | 2 => (Kind::Interrupt, format!("{} interrupted {}", ["An IRQ", "An NMI"][entered as usize - 1], symbols.name(pc))),
                3 => (Kind::Crash, format!("Ran into a BRK at {}", symbols.name(pc))),
                _ => (Kind::Crash, format!("Jammed by ${:02X}, which isn’t an instruction, at {}", op[0], symbols.name(pc))),
            };
            for n in 0..self.breakpoints.len() {
                let b = &self.breakpoints[n];
                if b.enabled && b.kind == kind && (kind == Kind::Crash || b.address == 0 || b.address == entered as u32) {
                    if let Some(r) = self.hit(n, c, symbols, &text) {
                        self.reason = Some(r);
                        return true;
                    }
                }
            }
        }
        match &mut self.goal {
            Some(Goal::Instructions(n)) => {
                *n = n.saturating_sub(1);
                if *n == 0 {
                    self.reason = Some(stepped("Stepped."));
                    return true;
                }
            }
            Some(Goal::Out(slot)) if ran && c.cpu.s > *slot => {
                self.reason = Some(stepped("Stepped out."));
                return true;
            }
            Some(Goal::Interrupt) if !ran && !jammed => {
                self.reason = Some(stepped("Stepped to an interrupt."));
                return true;
            }
            Some(Goal::Line { over: true, away: away @ None, .. }) if ran => {
                let i = disasm::disassemble(0, &|a| op[a as usize % 3], &|_| None);
                if i.is_call && c.cpu.pc != pc.wrapping_add(i.bytes.len() as u16) {
                    *away = Some((pc.wrapping_add(i.bytes.len() as u16), sp));
                }
            }
            _ => {}
        }
        false
    }

    /// Whether to stop before the instruction at PC.
    #[inline(always)]
    fn before(&mut self, c: &mut Vic, symbols: &Symbols) -> Option<Reason> {
        let pc = c.cpu.pc;
        match &mut self.goal {
            Some(Goal::At { pc: to, sp }) if pc == *to && c.cpu.s >= *sp => return Some(stepped("Stepped.")),
            Some(Goal::Line { file, line, away, .. }) => {
                if away.is_some_and(|(to, sp)| pc == to && c.cpu.s >= sp) {
                    *away = None;
                }
                if away.is_none() && symbols.line(pc).is_some_and(|(f, l)| l != *line || f != file) {
                    return Some(stepped("Stepped."));
                }
            }
            Some(Goal::Basic { line, at }) => {
                if basic_line(c) == 0 {
                    return Some(stepped("BASIC finished."));
                }
                if let Some((l, hl)) = statement(c) {
                    if l != *line || hl <= *at {
                        return Some(stepped(&format!("Stepped to line {l}.")));
                    }
                    *at = hl;
                }
            }
            _ => {}
        }
        if self.any_scanline && c.bus.video.line != self.line {
            self.line = c.bus.video.line;
            for n in 0..self.breakpoints.len() {
                let b = &self.breakpoints[n];
                if b.enabled && b.kind == Kind::Scanline && b.address == self.line as u32 {
                    if let Some(r) = self.hit(n, c, symbols, &format!("The beam reached line {}", self.line)) {
                        return Some(r);
                    }
                }
            }
        }
        if self.any_basic {
            if let Some(l) = starting(c) {
                for n in 0..self.breakpoints.len() {
                    let b = &self.breakpoints[n];
                    if b.enabled && b.kind == Kind::Basic && b.address == l as u32 {
                        if let Some(r) = self.hit(n, c, symbols, &format!("Reached line {l}")) {
                            return Some(r);
                        }
                    }
                }
            }
        }
        if self.any_execute && self.marked[pc as usize / 64] >> (pc % 64) & 1 != 0 {
            for n in 0..self.breakpoints.len() {
                let b = &self.breakpoints[n];
                if b.enabled && b.kind == Kind::Execute && (pc as u32).wrapping_sub(b.address) < b.length {
                    if let Some(r) = self.hit(n, c, symbols, &format!("Reached {}", symbols.name(pc))) {
                        return Some(r);
                    }
                }
            }
        }
        None
    }

    fn watched(&mut self, c: &Vic, symbols: &Symbols, pc: u16, h: &Access) -> Option<Reason> {
        for n in 0..self.breakpoints.len() {
            if self.breakpoints[n].enabled && matches(&self.breakpoints[n], h) {
                if let Some(r) = self.hit(n, c, symbols, &tell(symbols, pc, h)) {
                    return Some(r);
                }
            }
        }
        None
    }

    /// A breakpoint's been met: whether it stops.
    fn hit(&mut self, n: usize, c: &Vic, symbols: &Symbols, text: &str) -> Option<Reason> {
        let view = View { c, symbols };
        let b = &mut self.breakpoints[n];
        if !b.condition.is_empty() {
            match expr::eval(&b.condition, &view) {
                Ok(0) => return None,
                Ok(_) => {}
                Err(e) => return Some(Reason { kind: "breakpoint".into(), text: format!("{text}, but its condition doesn’t work: {e}"), breakpoint: Some(b.id) }),
            }
        }
        b.hits += 1;
        if b.hits <= b.ignore {
            return None;
        }
        if !b.log.is_empty() {
            let line = expr::format(&b.log, &view);
            self.write_log(c.bus.now, line);
            return None;
        }
        Some(Reason { kind: "breakpoint".into(), text: text.into(), breakpoint: Some(b.id) })
    }

    /// Whether a plain breakpoint would stop here: for running backwards, so nothing's counted or logged.
    /// `was` is the instruction just run, and the beam's line before it.
    pub fn would_stop(&self, c: &mut Vic, symbols: &Symbols, was: (u16, u16)) -> Option<(u32, String)> {
        let hits = c.bus.watch.as_mut().map(|w| std::mem::take(&mut w.hits)).unwrap_or_default();
        let c = &*c;
        let pc = c.cpu.pc;
        let view = View { c, symbols };
        let ok = |b: &Breakpoint| b.enabled && b.log.is_empty() && (b.condition.is_empty() || expr::eval(&b.condition, &view).is_ok_and(|v| v != 0));
        for h in &hits {
            if let Some(b) = self.breakpoints.iter().find(|b| matches(b, h) && ok(b)) {
                return Some((b.id, tell(symbols, was.0, h)));
            }
        }
        let line = c.bus.video.line;
        if self.any_scanline && line != was.1 {
            if let Some(b) = self.breakpoints.iter().find(|b| b.kind == Kind::Scanline && b.address == line as u32 && ok(b)) {
                return Some((b.id, format!("Went back to the beam reaching line {line}")));
            }
        }
        if self.any_basic {
            if let Some(l) = starting(c) {
                if let Some(b) = self.breakpoints.iter().find(|b| b.kind == Kind::Basic && b.address == l as u32 && ok(b)) {
                    return Some((b.id, format!("Went back to line {l}")));
                }
            }
        }
        if self.any_execute && self.marked[pc as usize / 64] >> (pc % 64) & 1 != 0 {
            let here = |b: &&Breakpoint| b.kind == Kind::Execute && (pc as u32).wrapping_sub(b.address) < b.length;
            if let Some(b) = self.breakpoints.iter().filter(here).find(|b| ok(b)) {
                return Some((b.id, format!("Went back to {}", symbols.name(pc))));
            }
        }
        None
    }
}

fn stepped(t: &str) -> Reason {
    Reason { kind: "step".into(), text: t.into(), breakpoint: None }
}

fn matches(b: &Breakpoint, h: &Access) -> bool {
    match b.kind {
        Kind::Read | Kind::Write | Kind::Access => (h.address as u32).wrapping_sub(b.address) < b.length && (b.kind == Kind::Access || (b.kind == Kind::Write) == h.write),
        _ => false,
    }
}

fn tell(symbols: &Symbols, pc: u16, h: &Access) -> String {
    let (from, to) = (symbols.name(pc), symbols.name(h.address));
    if h.write { format!("{from} wrote ${:02X} to {to} (it was ${:02X})", h.value, h.was) } else { format!("{from} read ${:02X} from {to}", h.value) }
}
