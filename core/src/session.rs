//! A Vic with its debugger, its last minute, and its symbols: what an
//! app, an agent or the command line drives. Anything that isn't needed
//! every frame is a named command, in and out as JSON.

use crate::debug::{self, Breakpoint, Debugger, Goal, Kind, Reason, View, KINDS};
use crate::disc::Disc;
use crate::keys::{Keys, NO_KEYS};
use crate::machine::{Place, Stop, Vic};
use crate::roms::{self, Roms};
use crate::rewind::Rewinder;
use crate::symbols::Symbols;
use crate::tape::Tape;
use crate::cart::Cart;
use crate::{asm, basic, disasm, disc, expr, inspect, keys, video, zip};
use crate::machine::BLOCKS;
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::path::Path;
use std::sync::Arc;

struct Kept {
    state: Vec<u8>,
    cart: Option<Cart>,
    roms: Roms,
    discs: [Option<Arc<Disc>>; 2],
    tape: Option<Arc<Tape>>,
    at: u64,
}

pub struct Session {
    pub vic: Vic,
    pub debug: Debugger,
    pub rewind: Rewinder,
    pub symbols: Symbols,
    snapshots: BTreeMap<String, Kept>,
    /// Whether what's opened chooses how much memory there is.
    pub auto_memory: bool,
}

type Answer = Result<Value, String>;

/// Something to put in the machine, from a file.
enum Media {
    Tape(Tape),
    Disc(Disc),
    Cart(Cart),
    /// One of MacVic's own states.
    Snapshot(Vec<u8>),
    /// Where it goes, and what it is.
    Program(u16, Vec<u8>),
    Source,
}

impl Session {
    /// `roms` is the ones that come with it: 20K, BASIC, the KERNAL and the characters.
    pub fn new(roms: &[u8]) -> Result<Session, String> {
        Ok(Session { vic: Vic::new(roms)?, debug: Debugger::default(), rewind: Rewinder::default(), symbols: Symbols::default(), snapshots: BTreeMap::new(), auto_memory: true })
    }

    /// Runs for up to so many cycles, or until a frame ends or the debugger stops it.
    pub fn run(&mut self, cycles: u64) -> Stop {
        let c = &mut self.vic;
        self.rewind.truncate(c.bus.now);
        self.rewind.capture_if_due(c);
        let target = c.bus.now + cycles;
        if self.debug.active(&c.bus) {
            let stop = self.debug.run(c, target, true, &self.symbols);
            if stop == Stop::Debugger {
                // Going on from here doesn't stop here again.
                self.debug.pass = c.bus.now;
                c.bus.catch_up();
            }
            stop
        } else {
            c.run(target, true)
        }
    }

    pub fn input(&mut self, keys: Keys) {
        self.rewind.input(&mut self.vic, keys);
    }

    /// Something from outside changed the machine: the past before it still leads up to it, but doesn't lead past it.
    fn changed(&mut self) {
        self.rewind.truncate(self.vic.bus.now);
        self.rewind.capture(&mut self.vic);
        self.debug.refresh(&mut self.vic.bus);
    }
    /// It's a different machine now: there's no past.
    fn restarted(&mut self) {
        self.rewind.reset();
        self.debug.goal = None;
        self.debug.pass = u64::MAX;
        self.debug.trace.clear();
        self.debug.refresh(&mut self.vic.bus);
    }

    pub fn load_state(&mut self, data: &[u8]) -> Result<(), String> {
        self.vic.load_state(data)?;
        self.restarted();
        Ok(())
    }

    pub fn peek(&self, a: u32, out: &mut [u8]) {
        for (i, b) in out.iter_mut().enumerate() {
            let at = a.wrapping_add(i as u32);
            // (Memory as the CPU sees it goes round.)
            *b = self.vic.bus.peek_any(if a < 0x10000 { at & 0xFFFF } else { at });
        }
    }

    // MARK: Going back

    /// Steps back one instruction.
    fn back(&mut self) -> bool {
        let now = self.vic.bus.now;
        let Some(from) = self.rewind.before(now) else { return false };
        let mut last = None;
        self.rewind.replay(&mut self.vic, from, |c| {
            let there = c.bus.now >= now;
            if !there {
                last = Some(c.bus.now);
            }
            there
        });
        match last {
            Some(at) => self.go_to(at),
            None => {
                self.go_to(now);
                false
            }
        }
    }

    fn go_to(&mut self, at: u64) -> bool {
        let ok = self.rewind.go_to(&mut self.vic, at);
        if ok {
            self.debug.pass = self.vic.bus.now;
            self.debug.goal = None;
            self.debug.refresh(&mut self.vic.bus);
        }
        ok
    }

    /// Runs backwards to the last time a breakpoint would have stopped it.
    fn reverse_continue(&mut self) -> Option<Reason> {
        let now = self.vic.bus.now;
        let mut end = now;
        while let Some(from) = self.rewind.before(end) {
            let mut found = None;
            let (debug, symbols) = (&self.debug, &self.symbols);
            let mut was = (0, 0);
            self.rewind.replay(&mut self.vic, from, |c| {
                if c.bus.now >= end {
                    return true;
                }
                if let Some(hit) = debug.would_stop(c, symbols, was) {
                    found = Some((c.bus.now, hit));
                }
                was = (c.cpu.pc, c.bus.video.line);
                false
            });
            if let Some((at, (id, text))) = found {
                self.go_to(at);
                return Some(Reason { kind: "breakpoint".into(), text, breakpoint: Some(id) });
            }
            end = self.rewind.snapshots[from].at;
        }
        self.go_to(now);
        None
    }

    // MARK: Starting things

    /// Off and on, and through to BASIC's READY.
    fn boot(&mut self) {
        // (Most cartridges take over before BASIC's ready for anything.)
        self.vic.bus.cart = None;
        self.vic.power_cycle();
        self.vic.bus.set_keys(NO_KEYS);
        let end = self.vic.bus.now + 5 * self.vic.bus.hz() as u64;
        while self.vic.bus.now < end {
            self.vic.run(end, true);
            // “READY.” is there, and the cursor's flashing.
            let ram = &self.vic.bus.ram;
            if ram[0xCC] == 0 && ram[(ram[0x288] as usize) << 8..].iter().take(506).copied().collect::<Vec<_>>().windows(6).any(|w| w == [18, 5, 1, 4, 25, 46]) {
                break;
            }
        }
        // (The second loads of anything ask which drive it came from.)
        self.vic.bus.ram[0xBA] = 8;
        self.vic.bus.catch_up();
        self.vic.bus.sound.output.clear();
    }

    /// Puts code in memory and starts it, as SYS would.
    fn start_code(&mut self, parts: &[(u16, &[u8])], entry: u16) {
        self.boot();
        for (at, b) in parts {
            for (i, v) in b.iter().enumerate() {
                self.vic.bus.ram[at.wrapping_add(i as u16) as usize] = *v;
            }
        }
        // (A program that starts with a line of BASIC to start itself wants that run.)
        let base = self.base();
        let starts = parts.iter().find(|p| p.0 == base).is_some_and(|p| self.set_end(p.0 as usize + p.1.len()) && entry != base);
        if starts {
            self.vic.bus.type_text("run\n");
        } else {
            self.vic.bus.type_text(&format!("sys{entry}\n"));
        }
    }

    /// Where BASIC's program goes, with the memory there is.
    fn base(&self) -> u16 {
        basic::places(self.vic.bus.hardware.blocks).0
    }

    /// Plugs in the memory something needs, going by where its parts are: from, and up to.
    fn fit_memory(&mut self, parts: &[(usize, usize)], is_basic: bool, a: &Value) -> Result<(), String> {
        let blocks = if a["memory"].is_null() {
            if !self.auto_memory {
                return Ok(());
            }
            let mut b = 0;
            for &(from, to) in parts {
                // (BASIC's programs go where there's room for them.)
                if is_basic && basic::STARTS.contains(&(from as u16)) && from != 0x1201 && to > if from == 0x401 { 0x1D00 } else { 0x1D80 } || from == 0x1201 || from == 0x1200 {
                    b |= 0b1110;
                    continue;
                }
                for (i, block) in [(0, 0x400..0x1000), (1, 0x2000..0x4000), (2, 0x4000..0x6000), (3, 0x6000..0x8000), (5, 0xA000..0xC000)] {
                    if from < block.end && to > block.start {
                        b |= 1 << i;
                    }
                }
            }
            b
        } else {
            memory(&a["memory"])?
        };
        if blocks != self.vic.bus.hardware.blocks {
            let (mut h, r) = (self.vic.bus.hardware.clone(), self.vic.bus.roms.clone());
            h.blocks = blocks;
            self.vic.set_hardware(h, r);
        }
        Ok(())
    }

    /// Tells BASIC where its program ends. False if what's there isn't one.
    fn set_end(&mut self, end: usize) -> bool {
        let b = &mut self.vic.bus;
        let base = basic::places(b.hardware.blocks).0 as usize;
        let n = basic::length(&b.ram[base..]);
        b.ram[base - 1] = 0;
        for w in [basic::VARIABLES, basic::ARRAYS, basic::FREE] {
            b.ram[w as usize..][..2].copy_from_slice(&(end as u16).to_le_bytes());
        }
        n > 2
    }

    /// Makes a program the one BASIC has.
    fn set_program(&mut self, p: &[u8]) {
        let at = self.base() as usize;
        self.vic.bus.ram[at..at + p.len()].copy_from_slice(p);
        self.set_end(at + p.len());
    }

    /// Starts a program as if it had just been loaded.
    fn start_program(&mut self, at: u16, p: &[u8], start: bool, a: &Value) -> Result<(), String> {
        let end = at as usize + p.len();
        if end > 0x10000 {
            return Err("That program runs past the end of memory.".into());
        }
        let is_basic = basic::is(at, p);
        self.fit_memory(&[(at as usize, end)], is_basic, a)?;
        if at < 0x0400 && start {
            // It starts itself, by loading over what BASIC does next: so it has to be loaded.
            let mut d = Disc::blank(disc::Kind::D64, "MACVIC", "20");
            d.write(b"PROGRAM", 2, &[&at.to_le_bytes()[..], p].concat())?;
            self.boot();
            self.vic.insert_disc(0, Some(Arc::new(d)));
            self.vic.bus.type_text("load\"*\",8,1\n");
            return Ok(());
        }
        self.boot();
        let base = self.base();
        // (LOAD moves BASIC's programs to wherever they go now, and one made for a C64 gets no further than that.)
        let (at, p) = if is_basic && at != base {
            let n = basic::length(p);
            if n < p.len() && a["memory"].is_null() && !self.auto_memory {
                return Err(format!("That program’s code is for ${at:04X}, and with this memory BASIC’s programs go at ${base:04X}. Choose automatic memory, or the amount it needs."));
            }
            let mut p = p.to_vec();
            basic::relink(&mut p, base);
            (base, p)
        } else {
            (at, p.to_vec())
        };
        let end = at as usize + p.len();
        if is_basic && end > 0x8000 {
            return Err("That program’s too big for a VIC-20.".into());
        }
        self.vic.bus.ram[at as usize..end].copy_from_slice(&p);
        let is_basic = is_basic && self.set_end(end);
        if start {
            self.vic.bus.type_text(&if is_basic { "run\n".into() } else { format!("sys{at}\n") });
        }
        Ok(())
    }

    /// Works out what a file is, and puts it in: starting it if asked.
    fn open(&mut self, a: &Value) -> Answer {
        let path = text(a, "path")?;
        let start = a["start"].as_bool().unwrap_or(true);
        let drive = drive(a);
        let (name, media) = find_media(path, a)?;
        let mut answer = json!({"name": name, "started": start});
        match media {
            Media::Tape(t) => {
                answer = merge(inspect::tape(&t), answer);
                let first = t.programs.first().cloned();
                let t = Some(Arc::new(t));
                if start {
                    // (What's in a T64 needn't be waited for, but the rest of it might be wanted.)
                    if let Some(f) = first {
                        self.start_program(f.load, &f.data, true, a)?;
                        self.vic.insert_tape(t);
                    } else {
                        let first = t.as_ref().and_then(|t| t.files().into_iter().find(|f| f.kind != 4));
                        if let Some(f) = first {
                            self.fit_memory(&[(f.load as usize, f.end as usize)], f.kind == 1, a)?;
                        }
                        self.boot();
                        self.vic.insert_tape(t);
                        // It asks for PLAY to be pressed.
                        self.vic.bus.type_text("load\n\u{2}run\n");
                    }
                    self.restarted();
                } else {
                    self.vic.insert_tape(t);
                    self.changed();
                }
            }
            Media::Disc(mut d) => {
                d.protected = flag(a, "protected");
                answer = merge(inspect::disc(&d), answer);
                let command = a["command"].as_str().map(String::from).or(inspect::start_command(&d));
                let d = Some(Arc::new(d));
                if !self.vic.bus.hardware.drives[drive] {
                    let (mut h, r) = (self.vic.bus.hardware.clone(), self.vic.bus.roms.clone());
                    h.drives[drive] = true;
                    if !start {
                        return Err(format!("Drive {} isn’t plugged in: see the Hardware window.", drive + 8));
                    }
                    self.vic.set_hardware(h, r);
                }
                if start {
                    // (The first program says how much memory they're likely to want.)
                    let first = d.as_ref().and_then(|d| Some(d.read(d.files().iter().find(|f| f.kind == 2)?)));
                    if let Some([lo, hi, p @ ..]) = first.as_deref() {
                        let at = u16::from_le_bytes([*lo, *hi]);
                        self.fit_memory(&[(at as usize, at as usize + p.len())], basic::is(at, p), a)?;
                    }
                    self.boot();
                    self.vic.insert_disc(drive, d);
                    let command = command.unwrap_or("LOAD\"$\",8\nLIST".into());
                    self.vic.bus.type_text(&if drive == 1 { command.replacen(",8", ",9", 1) } else { command }.to_lowercase());
                    self.vic.bus.type_text("\n");
                    self.restarted();
                } else {
                    self.vic.insert_disc(drive, d);
                    self.changed();
                }
            }
            Media::Cart(c) => {
                answer = merge(inspect::cartridge(&c), answer);
                self.fit_memory(&[], false, a)?;
                self.vic.bus.set_keys(NO_KEYS);
                self.vic.insert_cart(Some(c));
                self.vic.bus.catch_up();
                self.vic.bus.sound.output.clear();
                self.restarted();
            }
            Media::Snapshot(d) => {
                self.vic.load_state(&d)?;
                answer["kind"] = json!("snapshot");
                self.restarted();
            }
            Media::Program(at, p) => {
                self.start_program(at, &p, start, a)?;
                let lines = if basic::is(at, &p) { basic::list(&p).len() } else { 0 };
                answer = merge(json!({"kind": if lines > 0 { "basic" } else { "binary" }, "lines": lines, "load": at, "length": p.len()}), answer);
                self.restarted();
            }
            Media::Source => {
                let p = asm::assemble_file(Path::new(path), &View { c: &self.vic, symbols: &Symbols::default() })?;
                let entry = p.entry.ok_or("There’s no code in it.")?;
                // (In one piece where it can be, so that what starts it is there to be seen.)
                let mut parts: Vec<(u16, Vec<u8>)> = vec![];
                for l in p.lines.iter().filter(|l| !l.bytes.is_empty()) {
                    match parts.last_mut() {
                        Some(x) if x.0 as usize + x.1.len() == l.address as usize => x.1.extend(&l.bytes),
                        _ => parts.push((l.address, l.bytes.clone())),
                    }
                }
                self.fit_memory(&parts.iter().map(|x| (x.0 as usize, x.0 as usize + x.1.len())).collect::<Vec<_>>(), false, a)?;
                self.start_code(&parts.iter().map(|x| (x.0, &x.1[..])).collect::<Vec<_>>(), entry);
                self.symbols.clear();
                self.symbols.take(&p);
                answer = merge(json!({"kind": "source", "entry": entry, "symbols": p.labels.len(), "bytes": parts.iter().map(|x| x.1.len()).sum::<usize>()}), answer);
                self.restarted();
                if flag(a, "stopAtStart") {
                    self.debug.goal = Some(Goal::At { pc: entry, sp: 0 });
                }
            }
        }
        answer["memory"] = json!(inspect::memory_name(self.vic.bus.hardware.blocks));
        Ok(answer)
    }

    // MARK: Commands

    pub fn command(&mut self, name: &str, a: &Value) -> Answer {
        let c = &mut self.vic;
        match name {
            "status" => Ok(self.status()),
            "registers" => Ok(inspect::registers(c)),
            "hardware" => Ok(inspect::hardware(c)),
            "set_register" => {
                let v = self.number(a, "value")?;
                let n = text(a, "name")?;
                if !debug::set_register(&mut self.vic, n, v) {
                    return Err(format!("There’s no register called “{n}”."));
                }
                self.changed();
                Ok(json!({"name": n, "value": v}))
            }
            "peek" => {
                let at = self.number(a, "address")?;
                let n = (self.number_or(a, "length", 256)? as usize).min(1 << 20);
                let mut b = vec![0; n];
                self.peek(at, &mut b);
                Ok(json!({"address": at, "hex": hex(&b)}))
            }
            "poke" => {
                let at = self.number(a, "address")?;
                let b = self.bytes(a)?;
                if !self.write(at, &b) {
                    return Err("There’s no memory there that can be changed.".into());
                }
                Ok(json!({"address": at, "written": b.len()}))
            }
            "search" => self.search(a),
            "disassemble" => self.disassemble(a),
            "assemble" => {
                let at = self.number(a, "address")? as u16;
                let p = asm::assemble(text(a, "source")?, at, &View { c: &self.vic, symbols: &self.symbols })?;
                let out: Vec<Value> = p.lines.iter().map(|l| json!({"address": l.address, "hex": hex(&l.bytes), "source": l.source})).collect();
                let write = flag(a, "write");
                if write {
                    for l in &p.lines {
                        for (i, b) in l.bytes.iter().enumerate() {
                            self.vic.bus.poke(l.address.wrapping_add(i as u16), *b);
                        }
                    }
                    for (n, at) in &p.labels {
                        self.symbols.add(n, *at);
                    }
                    self.changed();
                }
                let bytes: usize = p.lines.iter().map(|l| l.bytes.len()).sum();
                Ok(json!({"lines": out, "labels": p.labels.iter().map(|l| (l.0.clone(), json!(l.1))).collect::<serde_json::Map<_, _>>(), "bytes": bytes, "written": write}))
            }
            "evaluate" => {
                let v = expr::eval(text(a, "expression")?, &View { c, symbols: &self.symbols })? as u32;
                Ok(json!({"value": v, "signed": if v < 0x10000 { v as u16 as i16 as i32 } else { v as i32 }, "symbol": if v < 0x10000 { self.symbols.describe(v as u16) } else { None }}))
            }
            "call_stack" => {
                let frames = debug::call_stack(c);
                Ok(frames.iter().map(|f| {
                    let l = self.symbols.line(f.pc);
                    json!({"pc": f.pc, "sp": f.sp, "function": f.function, "called": if f.function > 0 { self.symbols.name(f.function) } else { String::new() }, "name": self.symbols.describe(f.pc), "file": l.map(|l| l.0), "line": l.map(|l| l.1)})
                }).collect())
            }
            "breakpoints" => Ok(self.debug.breakpoints.iter().map(|b| self.describe(b)).collect()),
            "add_breakpoint" => self.add_breakpoint(a),
            "update_breakpoint" => {
                let id = a["id"].as_u64().ok_or("Which one? It needs an “id”.")? as u32;
                self.check(a)?;
                let b = self.debug.breakpoints.iter_mut().find(|b| b.id == id).ok_or(format!("There’s no breakpoint {id}."))?;
                set(b, a);
                self.debug.refresh(&mut self.vic.bus);
                let b = self.debug.breakpoints.iter().find(|b| b.id == id).unwrap();
                Ok(self.describe(b))
            }
            "delete_breakpoint" => {
                let before = self.debug.breakpoints.len();
                match a["id"].as_u64() {
                    Some(id) => self.debug.breakpoints.retain(|b| b.id != id as u32),
                    None if flag(a, "all") => self.debug.breakpoints.clear(),
                    None => return Err("Which one? It needs an “id”, or “all”.".into()),
                }
                self.debug.refresh(&mut self.vic.bus);
                Ok(json!({"deleted": before - self.debug.breakpoints.len()}))
            }
            "step" => self.step(a),
            "cancel_step" => {
                self.debug.goal = None;
                Ok(Value::Null)
            }
            "stop_reason" => Ok(self.debug.reason.as_ref().map_or(Value::Null, reason)),
            "back" => {
                let n = self.number_or(a, "count", 1)?.clamp(1, 1000);
                let mut done = 0;
                while done < n && self.back() {
                    done += 1;
                }
                if done == 0 {
                    return Err("There’s nothing further back.".into());
                }
                Ok(self.place())
            }
            "reverse_continue" => match self.reverse_continue() {
                Some(r) => {
                    let mut p = self.place();
                    p["reason"] = reason(&r);
                    Ok(p)
                }
                None => Err("None of the breakpoints was met in the time there is to go back over.".into()),
            },
            "rewind" => {
                let s = a["seconds"].as_f64().unwrap_or(1.0).max(0.0);
                let at = c.bus.now.saturating_sub((s * c.bus.hz() as f64) as u64);
                let at = at.max(self.rewind.oldest().ok_or("There’s nothing to go back to.")?);
                self.go_to(at);
                Ok(self.place())
            }
            "go_to" => {
                let at = a["at"].as_u64().ok_or("It needs a time, “at”.")?;
                if !self.go_to(at) {
                    return Err("That’s too long ago.".into());
                }
                Ok(self.place())
            }
            "timeline" => {
                let s: Vec<u64> = self.rewind.snapshots.iter().map(|s| s.at).collect();
                Ok(json!({"now": c.bus.now, "snapshots": s, "bytes": self.rewind.bytes(), "hz": c.bus.hz()}))
            }
            "trace" => self.trace(a),
            "profile" => self.profile(a),
            "log" => {
                let since = a["since"].as_u64().unwrap_or(0);
                let lines: Vec<Value> = self.debug.log.iter().filter(|l| l.number > since).map(|l| json!({"number": l.number, "seconds": l.at as f64 / c.bus.hz() as f64, "text": l.text})).collect();
                Ok(json!({"lines": lines, "last": self.debug.log_total}))
            }
            "clear_log" => {
                self.debug.log.clear();
                Ok(Value::Null)
            }
            "printer" => {
                let from = a["since"].as_u64().unwrap_or(0);
                let b = &c.bus;
                let kept = b.printed_total - b.printed.len() as u64;
                let p = &b.printed[(from.clamp(kept, b.printed_total) - kept) as usize..];
                Ok(json!({"hex": hex(p), "text": String::from_utf8_lossy(p), "total": b.printed_total}))
            }

            // MARK: BASIC
            "screen_text" => {
                let l = inspect::screen_text(c);
                Ok(json!({"text": l.join("\n").trim_end(), "mode": inspect::picture(c).mode(), "columns": inspect::picture(c).columns, "rows": inspect::picture(c).rows}))
            }
            "listing" => Ok(inspect::listing(c)),
            "set_listing" => {
                // (The same length wherever it goes.)
                let size = basic::tokenise(text(a, "text")?, 0x1001)?.len();
                let before = c.bus.hardware.blocks;
                if self.auto_memory && size > basic_room(before) || !a["memory"].is_null() {
                    self.fit_memory(&[(0x1001, 0x1001 + size)], true, a)?;
                }
                let p = basic::tokenise(text(a, "text")?, self.base())?;
                if p.len() > basic_room(self.vic.bus.hardware.blocks) {
                    return Err("There isn’t room for that program with this much memory.".into());
                }
                if self.vic.bus.hardware.blocks != before || debug::basic_line(&self.vic) != 0 || flag(a, "restart") || flag(a, "run") {
                    self.boot();
                }
                self.set_program(&p);
                if flag(a, "run") {
                    self.vic.bus.type_text("run\n");
                }
                self.changed();
                Ok(json!({"lines": basic::list(&p).len(), "bytes": p.len()}))
            }
            "variables" => Ok(basic::variables(&c.bus.ram).iter().map(|v| json!({"name": v.name, "value": v.value, "address": v.address, "kind": v.kind})).collect()),
            "type" => {
                c.bus.type_text(text(a, "text")?);
                self.changed();
                Ok(Value::Null)
            }
            "stop_typing" => {
                c.bus.stop_typing();
                self.changed();
                Ok(Value::Null)
            }
            "keys" => {
                // Held until this is next called.
                let mut k = NO_KEYS;
                for n in a["keys"].as_array().unwrap_or(&vec![]) {
                    let n = n.as_str().unwrap_or("");
                    let at = keys::named(n).ok_or(format!("There’s no “{n}” key. They’re: {}.", keys::KEYS.map(|k| k.0).join(", ")))?;
                    k[at as usize >> 4] |= 1 << (at & 7);
                }
                self.input(k);
                Ok(Value::Null)
            }

            // MARK: Symbols
            "load_symbols" => {
                if flag(a, "replace") {
                    self.symbols.clear();
                }
                let n = self.symbols.load(Path::new(text(a, "path")?))?;
                Ok(json!({"symbols": n, "total": self.symbols.len()}))
            }
            "clear_symbols" => {
                self.symbols.clear();
                Ok(Value::Null)
            }
            "add_symbol" => {
                let at = self.number(a, "address")?;
                self.symbols.add(text(a, "name")?, at as u16);
                Ok(json!({"address": at}))
            }
            "find_symbols" => {
                let max = self.number_or(a, "max", 100)? as usize;
                Ok(self.symbols.search(a["text"].as_str().unwrap_or(""), max).iter().map(|s| json!({"name": s.0, "address": s.1})).collect())
            }
            "source_line" => {
                let at = self.number(a, "address")? as u16;
                Ok(self.symbols.line(at).map_or(Value::Null, |(f, l)| json!({"file": f, "line": l})))
            }
            "line_address" => {
                let l = self.symbols.line_address(text(a, "file")?, self.number(a, "line")?);
                Ok(l.map_or(Value::Null, |(at, line)| json!({"address": at, "line": line})))
            }
            "source_files" => Ok(json!(self.symbols.files)),

            // MARK: The machine
            "power_cycle" => {
                c.power_cycle();
                self.restarted();
                Ok(self.place())
            }
            "reset" => {
                c.reset();
                self.restarted();
                Ok(self.place())
            }
            "machine" => Ok(self.machine()),
            "set_machine" => {
                let (mut h, mut r) = (c.bus.hardware.clone(), c.bus.roms.clone());
                if let Some(n) = a["standard"].as_str() {
                    h.ntsc = match n.to_uppercase().as_str() {
                        "PAL" => false,
                        "NTSC" => true,
                        _ => return Err("It can be PAL or NTSC.".into()),
                    };
                }
                let auto = match &a["memory"] {
                    Value::Null => self.auto_memory,
                    Value::String(s) if s == "automatic" => true,
                    m => {
                        h.blocks = memory(m)?;
                        false
                    }
                };
                if let Some(l) = a["drives"].as_array() {
                    h.drives = [0, 1].map(|i| l.get(i).and_then(|v| v.as_bool()).unwrap_or(false));
                }
                if let Some(v) = a["trueDrive"].as_bool() {
                    h.true_drive = v;
                }
                if let Some(v) = a["printer"].as_bool() {
                    h.printer = v;
                }
                // Someone's own ROMs, by their paths: MacVic's stand in for any that aren't there.
                if let Some(l) = a["roms"].as_array() {
                    r = c.bus.own.clone();
                    for p in l {
                        let p = p.as_str().or(p["path"].as_str()).ok_or("It needs the paths of the ROMs.")?;
                        r.fit(&std::fs::read(p).map_err(|e| format!("{p}: {e}"))?).map_err(|e| format!("{p}: {e}"))?;
                    }
                }
                self.auto_memory = auto;
                // (Nothing's forgotten if nothing's different.)
                if h != c.bus.hardware || r != c.bus.roms {
                    c.set_hardware(h, r);
                    self.restarted();
                }
                Ok(self.machine())
            }
            "freeze" => {
                match &mut c.bus.cart {
                    Some(x) if x.has_button() => {}
                    _ => return Err("There’s no cartridge in with a button to press.".into()),
                }
                // (It's a reset button of its own.)
                c.reset();
                self.restarted();
                Ok(Value::Null)
            }
            "cartridge" => {
                match a["do"].as_str() {
                    Some("eject") => {
                        c.insert_cart(None);
                        self.restarted();
                    }
                    Some("save") => {
                        let x = c.bus.cart.as_ref().ok_or("There’s no cartridge in.")?;
                        std::fs::write(text(a, "path")?, x.save()).map_err(|e| e.to_string())?;
                    }
                    Some(x) => return Err(format!("A cartridge can’t “{x}”: eject or save.")),
                    None => {}
                }
                Ok(self.vic.bus.cart.as_ref().map_or(Value::Null, inspect::cartridge))
            }
            "open" => self.open(a),
            "tape" => {
                let d = &mut c.bus.tape;
                match a["do"].as_str() {
                    Some("play") => {
                        if d.tape.is_none() {
                            return Err("There’s no tape in.".into());
                        }
                        (d.playing, d.recording) = (true, false);
                    }
                    Some("stop") => d.playing = false,
                    Some("rewind") => d.seek(0),
                    Some("seek") => d.seek((a["seconds"].as_f64().unwrap_or(0.0).max(0.0) * crate::tape::HZ as f64) as u64),
                    Some("eject") => c.insert_tape(None),
                    Some("record") => {
                        d.insert(None);
                        d.record();
                    }
                    Some("finish") => {
                        let t = d.finish_recording().ok_or("Nothing’s been saved to it.")?;
                        if let Some(p) = a["path"].as_str() {
                            std::fs::write(p, &t).map_err(|e| e.to_string())?;
                        }
                        c.insert_tape(Some(Arc::new(Tape::open(&t)?)));
                    }
                    Some(x) => return Err(format!("A tape can’t “{x}”: play, stop, rewind, seek, eject, record or finish.")),
                    None => {}
                }
                if a["do"].is_string() {
                    self.changed();
                }
                let mut v = inspect::tape_deck(&self.vic);
                if let Some(t) = &self.vic.bus.tape.tape {
                    v["contents"] = inspect::tape(t);
                }
                Ok(v)
            }
            "disc" => {
                let n = drive(a);
                let d = &mut c.bus.drives[n].disc;
                match a["do"].as_str() {
                    Some("eject") => c.insert_disc(n, None),
                    Some("blank") => c.insert_disc(n, Some(Arc::new(blank(a)?))),
                    Some("protect") => {
                        let d = d.as_mut().ok_or("There’s no disc in the drive.")?;
                        Arc::make_mut(d).protected = a["on"].as_bool().unwrap_or(true);
                    }
                    Some("save") => {
                        let d = d.as_ref().ok_or("There’s no disc in the drive.")?;
                        std::fs::write(text(a, "path")?, d.save()).map_err(|e| e.to_string())?;
                        return Ok(json!({"writes": d.writes}));
                    }
                    Some("add") => add_file(Arc::make_mut(d.as_mut().ok_or("There’s no disc in the drive.")?), a)?,
                    Some("extract") => return extract(d.as_ref().ok_or("There’s no disc in the drive.")?, a),
                    Some("delete") => {
                        let d = Arc::make_mut(d.as_mut().ok_or("There’s no disc in the drive.")?);
                        let f = d.find(&disc::petscii(text(a, "file")?)).ok_or("That file isn’t on the disc.")?;
                        d.delete(&f);
                    }
                    Some(x) => return Err(format!("A disc can’t “{x}”.")),
                    None => {}
                }
                if a["do"].is_string() {
                    self.vic.bus.drives[n].refresh();
                    self.changed();
                }
                Ok(self.vic.bus.drives[n].disc.as_ref().map_or(Value::Null, |d| {
                    let mut v = inspect::disc(d);
                    v["writes"] = json!(d.writes);
                    v
                }))
            }
            "save_snapshot" => {
                std::fs::write(text(a, "path")?, c.save_state()).map_err(|e| e.to_string())?;
                Ok(Value::Null)
            }
            "options" => {
                if let Some(v) = a["tapeSound"].as_bool() {
                    c.bus.tape_sound = v;
                }
                if let Some(v) = a["mutedChannels"].as_u64() {
                    c.bus.catch_up();
                    c.bus.sound.muted = [0, 1, 2, 3].map(|i| v >> i & 1 != 0);
                }
                if let Some(v) = a["greenScreen"].as_bool() {
                    let (was, now) = (c.bus.video.palette, if v { video::green() } else { video::PALETTE });
                    c.bus.video.palette = now;
                    for p in &mut c.bus.video.frame {
                        *p = now[was.iter().position(|x| x == p).unwrap_or(0)];
                    }
                }
                if let Some(v) = a["rewind"].as_bool() {
                    self.rewind.enabled = v;
                    if !v {
                        self.rewind.reset();
                    }
                }
                let b = &self.vic.bus;
                Ok(json!({"tapeSound": b.tape_sound, "mutedChannels": (0..4).fold(0, |v, i| v | (b.sound.muted[i] as u8) << i), "greenScreen": b.video.palette != video::PALETTE, "rewind": self.rewind.enabled}))
            }
            "keep" => {
                let n = a["name"].as_str().unwrap_or("snapshot").to_string();
                let d = &c.bus.drives;
                let (discs, tape, at) = ([d[0].disc.clone(), d[1].disc.clone()], c.bus.tape.tape.clone(), c.bus.now);
                self.snapshots.insert(n.clone(), Kept { state: c.save_state(), cart: c.bus.cart.clone(), roms: c.bus.roms.clone(), discs, tape, at });
                Ok(json!({"name": n, "seconds": self.vic.seconds()}))
            }
            "restore" => {
                let n = a["name"].as_str().unwrap_or("snapshot");
                let k = self.snapshots.get(n).ok_or(format!("There’s no snapshot called “{n}”."))?;
                let state = k.state.clone();
                for i in 0..2 {
                    self.vic.bus.drives[i].disc = k.discs[i].clone();
                }
                (self.vic.bus.tape.tape, self.vic.bus.cart, self.vic.bus.roms) = (k.tape.clone(), k.cart.clone(), k.roms.clone());
                self.load_state(&state)?;
                Ok(self.place())
            }
            "snapshots" => Ok(self.snapshots.iter().map(|(n, k)| json!({"name": n, "seconds": k.at as f64 / self.vic.bus.hz() as f64})).collect()),
            _ => Err(format!("There’s no “{name}” command.")),
        }
    }

    fn machine(&self) -> Value {
        let mut m = inspect::machine(&self.vic);
        m["automaticMemory"] = json!(self.auto_memory);
        m
    }

    fn status(&self) -> Value {
        let c = &self.vic;
        json!({
            "seconds": c.seconds(), "cycles": c.bus.now, "frame": c.bus.video.frames, "pc": c.cpu.pc, "place": self.symbols.describe(c.cpu.pc), "mode": inspect::picture(c).mode(),
            "machine": self.machine(), "tape": inspect::tape_deck(c), "typing": c.bus.is_typing(), "printed": c.bus.printed_total, "basicLine": debug::basic_line(c),
            "discs": (0..2).map(|i| c.bus.drives[i].disc.is_some()).collect::<Vec<_>>(),
            "breakpoints": self.debug.breakpoints.len(), "symbols": self.symbols.len(),
            "canRewindSeconds": self.rewind.oldest().map_or(0.0, |o| (c.bus.now.saturating_sub(o)) as f64 / c.bus.hz() as f64),
        })
    }

    fn instruction(&self, at: u16) -> disasm::Instruction {
        disasm::disassemble(at, &|a| self.vic.bus.peek(a), &|a| self.symbols.exact(a).map(String::from))
    }

    /// Where it's stopped, for the ends of steps.
    fn place(&self) -> Value {
        let c = &self.vic;
        let pc = c.cpu.pc;
        let l = self.symbols.line(pc);
        json!({"pc": pc, "place": self.symbols.describe(pc), "instruction": self.instruction(pc).text, "seconds": c.seconds(), "cycles": c.bus.now, "frame": c.bus.video.frames, "basicLine": debug::basic_line(c), "file": l.map(|l| l.0), "line": l.map(|l| l.1)})
    }

    /// A number, or an expression that makes one.
    fn number(&self, a: &Value, key: &str) -> Result<u32, String> {
        match &a[key] {
            Value::Number(n) => n.as_i64().map(|v| v as u32).ok_or(format!("“{key}” should be a whole number.")),
            Value::String(s) => Ok(expr::eval(s, &View { c: &self.vic, symbols: &self.symbols })? as u32),
            _ => Err(format!("It needs “{key}”.")),
        }
    }
    fn number_or(&self, a: &Value, key: &str, or: u32) -> Result<u32, String> {
        if a[key].is_null() { Ok(or) } else { self.number(a, key) }
    }

    /// Bytes as `hex`, `text`, or a `value` of a `size`.
    fn bytes(&self, a: &Value) -> Result<Vec<u8>, String> {
        if let Some(h) = a["hex"].as_str() {
            return unhex(h).ok_or("That isn’t hex bytes.".into());
        }
        if let Some(t) = a["text"].as_str() {
            // As the Vic's printed characters, or as its screen has them.
            let s = flag(a, "screen");
            return t.chars().map(|c| keys::petscii(c).map(|p| if s { keys::screen_code(p) } else { p }).ok_or(format!("A Vic has no “{c}”."))).collect();
        }
        let v = self.number(a, "value").map_err(|_| "It needs “hex”, “text” or a “value”.")?;
        let n = self.number_or(a, "size", if v > 255 { 2 } else { 1 })?;
        if !matches!(n, 1 | 2) {
            return Err("The size can be 1 or 2 bytes.".into());
        }
        Ok(v.to_le_bytes()[..n as usize].to_vec())
    }

    pub fn write(&mut self, at: u32, b: &[u8]) -> bool {
        let ok = b.iter().enumerate().all(|(i, v)| self.vic.bus.poke_any(at.wrapping_add(i as u32), *v));
        self.changed();
        ok
    }

    /// Looks through all the RAM there is.
    fn search(&self, a: &Value) -> Answer {
        let want = self.bytes(a)?;
        if want.is_empty() {
            return Err("What for?".into());
        }
        let max = self.number_or(a, "max", 100)? as usize;
        let b = &self.vic.bus;
        let areas: Vec<(usize, &[u8])> = (0..64usize).filter(|p| b.place((p << 10) as u16) == Place::Ram).fold(vec![], |mut v: Vec<(usize, usize)>, p| {
            match v.last_mut() {
                Some(l) if l.1 == p << 10 => l.1 += 0x400,
                _ => v.push((p << 10, (p + 1) << 10)),
            }
            v
        }).into_iter().map(|(from, to)| (from, &b.ram[from..to])).collect();
        let mut found = Vec::new();
        if let Some(l) = a["within"].as_array() {
            // Narrowing down an earlier search.
            for x in l.iter().filter_map(|x| x.as_u64()) {
                let x = x as usize;
                if areas.iter().any(|(at, m)| x >= *at && m.get(x - at..x - at + want.len()) == Some(&want[..])) {
                    found.push(x);
                }
            }
        } else {
            for (at, m) in areas {
                found.extend(m.windows(want.len()).enumerate().filter(|w| w.1[0] == want[0] && *w.1 == want[..]).map(|w| at + w.0));
            }
        }
        let total = found.len();
        found.truncate(max);
        Ok(json!({"addresses": found, "total": total}))
    }

    fn disassemble(&self, a: &Value) -> Answer {
        let c = &self.vic;
        let mut at = self.number_or(a, "address", c.cpu.pc as u32)? as u16;
        let before = self.number_or(a, "before", 0)?.min(4096) as usize;
        let count = self.number_or(a, "count", 32)?.min(4096) as usize;
        if before > 0 {
            // Instructions are of any length: start well before, and it falls into step.
            let mut starts = vec![];
            let mut p = at.wrapping_sub(before as u16 * 3 + 12);
            while (at.wrapping_sub(p) as i16) > 0 {
                starts.push(p);
                p = p.wrapping_add(self.instruction(p).bytes.len() as u16);
            }
            at = starts[starts.len().saturating_sub(before)];
        }
        let target = self.number_or(a, "address", c.cpu.pc as u32)? as u16;
        let mut last = None;
        let mut out: Vec<Value> = vec![];
        for _ in 0..count {
            let i = self.instruction(at);
            let mut n = i.bytes.len() as u16;
            // (If it never fell into step, make it.)
            let short = target.wrapping_sub(at);
            let mut v = json!({"address": at, "hex": hex(&i.bytes), "current": at == c.cpu.pc, "text": i.text});
            if before > 0 && short > 0 && short < n {
                n = short;
                v["text"] = json!(format!(".byte {}", i.bytes[..n as usize].iter().map(|b| format!("${b:02X}")).collect::<Vec<_>>().join(",")));
                v["hex"] = json!(hex(&i.bytes[..n as usize]));
            }
            if c.bus.place(at) != Place::Ram {
                v["rom"] = json!(inspect::place_name(c.bus.place(at)));
            }
            if let Some(s) = self.symbols.exact(at) {
                v["symbol"] = json!(s);
            }
            if let Some(l) = self.symbols.line(at) {
                if last != Some(l) {
                    v["file"] = json!(l.0);
                    v["line"] = json!(l.1);
                }
                last = Some(l);
            }
            if let Some(t) = i.target {
                v["target"] = json!(t);
            }
            if let Some(b) = self.debug.breakpoints.iter().find(|b| b.kind == Kind::Execute && (at as u32).wrapping_sub(b.address) < b.length) {
                v["breakpoint"] = json!(b.id);
                v["breakpointEnabled"] = json!(b.enabled);
            }
            if self.debug.counts.get(at as usize).is_some_and(|n| *n > 0) {
                v["count"] = json!(self.debug.counts[at as usize]);
                v["cycles"] = json!(self.debug.cycles[at as usize]);
            }
            if at == c.cpu.pc {
                if let Some(n) = self.note(at) {
                    v["note"] = json!(n);
                }
            }
            out.push(v);
            at = at.wrapping_add(n);
        }
        Ok(json!(out))
    }

    /// What's in the memory an instruction's about to use.
    fn note(&self, at: u16) -> Option<String> {
        use disasm::Mode::*;
        let (b, z) = (&self.vic.bus, &self.vic.cpu);
        let peek = |a: u16| b.peek(a) as u16;
        let (one, two) = (peek(at.wrapping_add(1)), peek(at.wrapping_add(1)) | peek(at.wrapping_add(2)) << 8);
        let pair = |a: u16| peek(a & 0xFF) | peek(a.wrapping_add(1) & 0xFF) << 8;
        let op = b.peek(at);
        let a = match disasm::mode(op) {
            Zp => one,
            ZpX => one.wrapping_add(z.x as u16) & 0xFF,
            ZpY => one.wrapping_add(z.y as u16) & 0xFF,
            Abs if !matches!(op, 0x20 | 0x4C) => two,
            AbsX => two.wrapping_add(z.x as u16),
            AbsY => two.wrapping_add(z.y as u16),
            IndX => pair(one.wrapping_add(z.x as u16)),
            IndY => pair(one).wrapping_add(z.y as u16),
            Ind => return Some(format!("to ${:04X}", peek(two) | peek(two & 0xFF00 | two.wrapping_add(1) & 0xFF) << 8)),
            _ => return None,
        };
        Some(format!("${a:04X} = ${:02X}", b.peek(a)))
    }

    /// Conditions are tried once, so mistakes show now and not later.
    fn check(&self, a: &Value) -> Result<(), String> {
        match a["condition"].as_str() {
            Some(s) if !s.is_empty() => {
                let r = expr::eval(s, &View { c: &self.vic, symbols: &self.symbols });
                r.map(|_| ()).or_else(|e| if e.contains("zero") { Ok(()) } else { Err(e) })
            }
            _ => Ok(()),
        }
    }

    fn add_breakpoint(&mut self, a: &Value) -> Answer {
        let k = a["kind"].as_str().unwrap_or("execute");
        let kind = KINDS.iter().find(|x| x.0 == k).map(|x| x.1).ok_or(format!("“{k}” isn’t a kind of breakpoint: {}.", KINDS.map(|k| k.0).join(", ")))?;
        self.check(a)?;
        let address = match kind {
            Kind::Interrupt => match a["source"].as_str() {
                Some(s) => debug::SOURCES.iter().position(|x| x.eq_ignore_ascii_case(s)).ok_or(format!("It can be {}.", debug::SOURCES.join(", ")))? as u32,
                None => self.number_or(a, "address", 0)?.min(2),
            },
            Kind::Crash => 0,
            Kind::Scanline => {
                let n = self.number(a, if a["address"].is_null() { "line" } else { "address" })?;
                if n >= self.vic.bus.video.lines() as u32 {
                    return Err(format!("The beam’s lines go from 0 to {}.", self.vic.bus.video.lines() - 1));
                }
                n
            }
            Kind::Basic => {
                let n = self.number(a, if a["address"].is_null() { "line" } else { "address" })?;
                if n == 0 || n > 0xFFFF {
                    return Err("Which line?".into());
                }
                n
            }
            _ => match (a["file"].as_str(), a["line"].as_u64()) {
                (Some(f), Some(l)) => self.symbols.line_address(f, l as u32).ok_or(format!("No code came from line {l} of {f}."))?.0 as u32,
                _ => self.number(a, "address")?,
            },
        };
        if address > 0xFFFF {
            return Err("Addresses go up to $FFFF.".into());
        }
        let length = self.number_or(a, "length", 1)?;
        let id = {
            let b = self.debug.add(kind, address, length);
            set(b, a);
            b.id
        };
        self.debug.refresh(&mut self.vic.bus);
        let b = self.debug.breakpoints.iter().find(|b| b.id == id).unwrap();
        Ok(self.describe(b))
    }

    fn describe(&self, b: &Breakpoint) -> Value {
        let kind = KINDS.iter().find(|k| k.1 == b.kind).unwrap().0;
        let at = b.address as u16;
        let place = match b.kind {
            Kind::Interrupt => ["any interrupt", "an IRQ", "an NMI"][b.address as usize % 3].into(),
            Kind::Crash => "a JAM or a BRK".into(),
            Kind::Scanline => format!("the beam’s line {}", b.address),
            Kind::Basic => format!("line {}", b.address),
            _ => self.symbols.name(at),
        };
        let l = if b.kind == Kind::Execute { self.symbols.line(at) } else { None };
        json!({
            "id": b.id, "kind": kind, "address": b.address, "length": b.length, "place": place, "condition": b.condition, "log": b.log, "ignore": b.ignore,
            "hits": b.hits, "enabled": b.enabled, "file": l.map(|l| l.0), "line": l.map(|l| l.1),
        })
    }

    /// Sets what to run to. The machine then has to be run: it stops when it's there.
    fn step(&mut self, a: &Value) -> Answer {
        let c = &self.vic;
        let (pc, sp) = (c.cpu.pc, c.cpu.s);
        let n = self.number_or(a, "count", 1)?.max(1) as u64;
        let line = self.symbols.line(pc).map(|(f, l)| (f.to_string(), l));
        let i = self.instruction(pc);
        let goal = match a["kind"].as_str().unwrap_or("into") {
            "into" => Goal::Instructions(n),
            "over" if i.is_call => Goal::At { pc: pc.wrapping_add(i.bytes.len() as u16), sp },
            "over" => Goal::Instructions(1),
            "out" => {
                let stack = debug::call_stack(c);
                let f = stack.get(1).ok_or("It’s not clear where this returns to.")?;
                Goal::Out(f.sp)
            }
            "frame" => Goal::Frame(c.bus.video.frames as u64 + n),
            "scanline" => {
                let lines = c.bus.video.lines() as u64;
                let line = a["line"].as_u64().unwrap_or(c.bus.video.line as u64 + n);
                Goal::Scanline((line % lines) as u16, c.bus.now)
            }
            "interrupt" => Goal::Interrupt,
            "basic" => match debug::basic_line(c) {
                0 => return Err("BASIC isn’t running a program.".into()),
                l => Goal::Basic { line: l, at: debug::statement(c).map_or(u16::from_le_bytes([c.bus.ram[basic::TEXT as usize], c.bus.ram[basic::TEXT as usize + 1]]), |s| s.1) },
            },
            "to" => Goal::At { pc: self.number(a, "address")? as u16, sp: 0 },
            k @ ("line" | "line_over") => match line {
                Some((file, line)) => Goal::Line { file, line, over: k == "line_over", away: None },
                None => return self.step(&json!({"kind": if k == "line" { "into" } else { "over" }})),
            },
            k => return Err(format!("“{k}” isn’t a kind of step.")),
        };
        self.debug.goal = Some(goal);
        self.debug.pass = self.vic.bus.now;
        Ok(Value::Null)
    }

    fn trace(&mut self, a: &Value) -> Answer {
        if let Some(on) = a["on"].as_bool() {
            if on && !self.debug.trace_on {
                self.debug.trace.clear();
            }
            self.debug.trace_on = on;
        }
        let n = self.number_or(a, "count", 100)? as usize;
        let d = &self.debug;
        let lines: Vec<Value> = d.trace.iter().skip(d.trace.len().saturating_sub(n)).map(|t| {
            let i = disasm::disassemble(t.pc, &|a| t.op[a.wrapping_sub(t.pc) as usize % 3], &|a| self.symbols.exact(a).map(String::from));
            json!({"address": t.pc, "hex": hex(&i.bytes), "cycle": t.at, "text": i.text, "place": self.symbols.describe(t.pc), "registers": format!("A {:02X}  X {:02X}  Y {:02X}  P {:02X}  SP {:02X}", t.a, t.x, t.y, t.p, t.s)})
        }).collect();
        Ok(json!({"on": d.trace_on, "lines": lines, "kept": d.trace.len()}))
    }

    fn profile(&mut self, a: &Value) -> Answer {
        if flag(a, "clear") {
            self.debug.clear_profile();
        }
        if let Some(on) = a["on"].as_bool() {
            self.debug.set_profile(on);
        }
        let d = &self.debug;
        let total: u64 = d.cycles.iter().sum();
        let max = self.number_or(a, "max", 40)? as usize;
        // By routine: each symbol's, or without symbols, each 256 bytes.
        let mut by: BTreeMap<u16, (u64, u64, String)> = BTreeMap::new();
        for (i, &n) in d.cycles.iter().enumerate().filter(|(_, n)| **n > 0) {
            let at = i as u16;
            let (key, name) = match self.symbols.at(at) {
                Some((s, off)) => (at - off, s.to_string()),
                None => (at & 0xFF00, format!("${:04X}", at & 0xFF00)),
            };
            let e = by.entry(key).or_insert((0, 0, name));
            e.0 += n;
            e.1 += d.counts[i] as u64;
        }
        let mut v: Vec<_> = by.into_iter().collect();
        v.sort_by_key(|x| std::cmp::Reverse(x.1 .0));
        let functions: Vec<Value> = v.iter().take(max).map(|(at, (n, count, name))| json!({
            "address": at, "name": name, "cycles": n, "instructions": count, "percent": *n as f64 * 100.0 / total.max(1) as f64,
        })).collect();
        Ok(json!({"on": d.profile_on, "cycles": total, "functions": functions}))
    }
}

/// Reads a file; from a ZIP, the thing in it that's for a Vic.
fn read_media(path: &str, member: Option<&str>) -> Result<(String, Vec<u8>), String> {
    let d = std::fs::read(path).map_err(|e| e.to_string())?;
    let name = Path::new(path).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    if !zip::is(&d) {
        return Ok((name, d));
    }
    let files = zip::files(&d)?;
    let sort = |n: &str, d: &[u8]| {
        if n.starts_with("__MACOSX") {
            return 9;
        }
        if Disc::is(d) || Tape::is(d) || Cart::is(d) {
            return 0;
        }
        if disc::from_p00(d).is_some() || matches!(extension(n).as_str(), "prg") {
            return 1;
        }
        if extension(n) == "bas" { 2 } else { 9 }
    };
    let f = match member {
        Some(m) => files.into_iter().find(|f| f.0 == m),
        None => files.into_iter().filter(|f| sort(&f.0, &f.1) < 9).min_by_key(|f| sort(&f.0, &f.1)),
    };
    f.ok_or("There’s nothing for a Vic in that ZIP file.".into())
}

/// How much extra memory: by its name, or as a list of blocks.
fn memory(m: &Value) -> Result<u8, String> {
    if let Some(l) = m.as_array() {
        let b = l.iter().filter_map(|x| x.as_u64()).fold(0u64, |b, x| b | 1 << x.min(63));
        return if b & !(BLOCKS as u64) == 0 { Ok(b as u8) } else { Err("Memory can go in blocks 0, 1, 2, 3 and 5.".into()) };
    }
    let s = m.as_str().unwrap_or("");
    inspect::MEMORIES.iter().find(|x| x.0.eq_ignore_ascii_case(s.trim())).map(|x| x.1).ok_or("Memory can be unexpanded, 3K, 8K, 16K, 24K or 35K, or a list of blocks.".into())
}
/// The bytes there are for BASIC.
fn basic_room(blocks: u8) -> usize {
    let (from, screen) = basic::places(blocks);
    let top = if screen == 0x1000 { 0x2000 + 0x2000 * (blocks >> 1 & 7).trailing_ones() as usize } else { screen as usize };
    top - from as usize
}

/// Where part of a cartridge goes: from its name, as they're usually given, or what's in it. Then how much to skip.
fn part_address(name: &str, d: &[u8]) -> Option<(u16, usize)> {
    let skip = if d.len() & 0x3FF == 2 { 2 } else { 0 };
    if !(0x400..=0x4002).contains(&d.len()) || d.len() & 0x3FF != skip {
        return None;
    }
    if let e @ ("20" | "40" | "60" | "70" | "a0" | "b0") = extension(name).as_str() {
        return Some((u16::from_str_radix(e, 16).unwrap() << 8, skip));
    }
    if matches!(extension(name).as_str(), "bin" | "rom" | "crt" | "prg") {
        if let Some(a) = named_address(name) {
            return (skip == 0 || d[..2] == a.to_le_bytes()).then_some((a, skip));
        }
    }
    Cart::raw_address(d).filter(|_| d.len() < 0x4000)
}
fn named_address(name: &str) -> Option<u16> {
    let l = name.to_lowercase();
    l.split(|c: char| !c.is_ascii_alphanumeric()).skip(1).find_map(|w| matches!(w, "2000" | "4000" | "6000" | "7000" | "a000" | "b000").then(|| u16::from_str_radix(w, 16).unwrap()))
}
/// A part's name without what says which part it is.
fn set_name(name: &str) -> String {
    let l = name.to_lowercase();
    let l = l.rsplit_once('.').map_or(&l[..], |x| x.0);
    l.split(|c: char| !c.is_ascii_alphanumeric()).filter(|w| !matches!(*w, "" | "2000" | "4000" | "6000" | "7000" | "a000" | "b000" | "20" | "40" | "60" | "70" | "a0" | "b0")).collect::<Vec<_>>().join(" ")
}
/// Puts a cartridge together from the parts of it there are.
fn cartridge_set(files: &[(String, Vec<u8>)], of: Option<&str>) -> Option<Cart> {
    let mut whole: Option<Cart> = None;
    let mut n = 0;
    let first = of.map(set_name).or(files.iter().find(|f| part_address(&f.0, &f.1).is_some()).map(|f| set_name(&f.0)))?;
    for (name, d) in files.iter().filter(|f| set_name(&f.0) == first) {
        let Some((a, skip)) = part_address(name, d) else { continue };
        let part = Cart::part(a, &d[skip..]).ok()?;
        n += 1;
        match &mut whole {
            Some(w) => w.merge(&part).ok()?,
            None => whole = Some(part),
        }
    }
    whole.filter(|_| n > 1)
}

/// What's in a file, or a ZIP, or a file and the others of its set.
fn find_media(path: &str, a: &Value) -> Result<(String, Media), String> {
    let member = a["member"].as_str();
    let p = Path::new(path);
    let file = p.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    if let Some(at) = a["address"].as_u64() {
        let (n, d) = read_media(path, member)?;
        let skip = if d.len() & 0x3FF == 2 { 2 } else { 0 };
        return Ok((n, Media::Cart(Cart::part(at as u16, &d[skip..])?)));
    }
    if member.is_none() {
        let d = std::fs::read(p).map_err(|e| e.to_string())?;
        let set = if zip::is(&d) {
            let l: Vec<_> = zip::files(&d)?.into_iter().filter(|f| !f.0.starts_with("__MACOSX")).map(|f| (f.0.rsplit('/').next().unwrap_or("").to_string(), f.1)).collect();
            cartridge_set(&l, None)
        } else if part_address(&file, &d).is_some() {
            let l: Vec<_> = p.parent().and_then(|d| std::fs::read_dir(d).ok()).into_iter().flatten().filter_map(|e| e.ok()).filter_map(|e| {
                let n = e.file_name().to_string_lossy().into_owned();
                let small = e.metadata().is_ok_and(|m| m.is_file() && m.len() <= 0x4002);
                (small && set_name(&n) == set_name(&file)).then(|| Some((n, std::fs::read(e.path()).ok()?)))?
            }).collect();
            cartridge_set(&l, Some(&file))
        } else {
            None
        };
        if let Some(c) = set {
            return Ok((file, Media::Cart(c)));
        }
    }
    let (n, d) = read_media(path, member)?;
    let m = recognise(&n, &d)?;
    Ok((n, m))
}

fn extension(n: &str) -> String {
    n.rsplit_once('.').map_or(String::new(), |e| e.1.to_lowercase())
}

fn recognise(name: &str, d: &[u8]) -> Result<Media, String> {
    if Tape::is(d) {
        return Tape::open(d).map(Media::Tape);
    }
    if Cart::is(d) {
        return Cart::open(d).map(Media::Cart);
    }
    if let Some((a, skip)) = part_address(name, d) {
        return Cart::part(a, &d[skip..]).map(Media::Cart);
    }
    if d.starts_with(b"MACVIC") {
        return Ok(Media::Snapshot(d.to_vec()));
    }
    let program = |b: &[u8]| match b {
        [lo, hi, rest @ ..] if !rest.is_empty() => Ok(Media::Program(u16::from_le_bytes([*lo, *hi]), rest.to_vec())),
        _ => Err(String::from("There’s nothing in that program.")),
    };
    if let Some((_, b)) = disc::from_p00(d) {
        return program(b);
    }
    let ext = extension(name);
    if Disc::is(d) || matches!(ext.as_str(), "d64" | "d71" | "d81" | "g64") {
        return Disc::open(d).map(Media::Disc);
    }
    match ext.as_str() {
        "asm" | "s" | "a65" | "a" => Ok(Media::Source),
        "prg" => program(d),
        "bas" | "txt" => {
            // (It might be tokenised already.)
            if tokenised(d) { program(d) } else { from_text(d).map(|p| Media::Program(0x1001, p)) }
        }
        "bin" | "rom" | "crt" => match d.len() {
            0x8_0000 | 0x20_0000 | 0x40_0000 | 0x80_0000 => Cart::open(d).map(Media::Cart),
            _ => Err("That cartridge doesn’t say where it goes. Name it for its address, as in “Game.a0” or “Game-6000.bin”.".into()),
        },
        _ => Err("MacVic doesn’t know that sort of file. It can open discs (D64, D71, D81, G64), tapes (TAP, T64), cartridges (CRT, and images named for their addresses), programs (PRG, P00), BASIC (BAS) and 6502 source (ASM), and ZIPs of them.".into()),
    }
}
/// A program as BASIC keeps it, after where it goes.
fn tokenised(d: &[u8]) -> bool {
    d.len() > 6 && d[0] == 1 && basic::is(u16::from_le_bytes([d[0], d[1]]), &d[2..])
}
fn from_text(d: &[u8]) -> Result<Vec<u8>, String> {
    basic::tokenise(&match std::str::from_utf8(d) {
        Ok(s) => s.to_string(),
        Err(_) => d.iter().map(|b| *b as char).collect(),
    }, 0x1001)
}

/// A new disc: what sort, and its name and ID.
fn blank(a: &Value) -> Result<Disc, String> {
    let kind = match a["format"].as_str().unwrap_or("d64").to_lowercase().as_str() {
        "d64" => disc::Kind::D64,
        "d71" => disc::Kind::D71,
        "d81" => disc::Kind::D81,
        "g64" => disc::Kind::G64,
        _ => return Err("A new disc can be a D64, D71, D81 or G64.".into()),
    };
    Ok(Disc::blank(kind, a["name"].as_str().unwrap_or("BLANK"), a["id"].as_str().unwrap_or("20")))
}

fn describe_rom(i: &roms::Info) -> Value {
    json!({"kind": i.kind.name(), "name": i.name, "crc": i.crc, "known": i.known, "valid": i.kind != roms::Kind::Unknown})
}

/// Commands that don't need a machine.
pub fn lone_command(name: &str, a: &Value) -> Answer {
    match name {
        // What a file is, and what's in it.
        "look" => {
            let (n, m) = find_media(text(a, "path")?, a)?;
            let v = match m {
                Media::Tape(t) => inspect::tape(&t),
                Media::Disc(d) => inspect::disc(&d),
                Media::Cart(c) => inspect::cartridge(&c),
                Media::Snapshot(_) => json!({"kind": "snapshot"}),
                Media::Program(at, p) if basic::is(at, &p) => json!({"kind": "basic", "lines": basic::list(&p).len(), "text": basic::text(&p)}),
                Media::Program(at, p) => json!({"kind": "binary", "load": at, "length": p.len()}),
                Media::Source => json!({"kind": "source"}),
            };
            Ok(merge(v, json!({"name": n})))
        }
        "new_disc" => {
            std::fs::write(text(a, "path")?, blank(a)?.save()).map_err(|e| e.to_string())?;
            Ok(Value::Null)
        }
        "extract" => extract(&Disc::open(&read_media(text(a, "path")?, None)?.1)?, a),
        "add" => {
            let p = text(a, "path")?;
            let mut d = Disc::open(&std::fs::read(p).map_err(|e| e.to_string())?)?;
            add_file(&mut d, a)?;
            std::fs::write(p, d.save()).map_err(|e| e.to_string())?;
            Ok(inspect::disc(&d))
        }
        "rom" => Ok(describe_rom(&roms::identify(&std::fs::read(text(a, "path")?).map_err(|e| e.to_string())?))),
        // Finds ROMs in files, folders and ZIPs, and copies them into a folder.
        "add_roms" => {
            let paths: Vec<String> = a["paths"].as_array().map(|l| l.iter().filter_map(|p| p.as_str().map(String::from)).collect()).unwrap_or_default();
            let r = roms::add(&paths, Path::new(text(a, "folder")?))?;
            Ok(json!({"found": r.found.iter().map(|f| merge(describe_rom(&f.info), json!({"origin": f.origin, "file": f.file, "had": f.had}))).collect::<Vec<_>>(),
                "rejected": r.rejected.iter().map(|(n, w)| json!({"name": n, "why": w})).collect::<Vec<_>>()}))
        }
        "keys" => Ok(keys::KEYS.iter().map(|k| json!({"name": k.0, "code": k.1})).collect::<Value>()),
        "character" => Ok(json!(text(a, "text")?.chars().map(|c| keys::for_character(c).map(|k| json!({"code": k.0, "shift": k.1}))).collect::<Vec<_>>())),
        // What each screen code looks like, with capitals and then with small letters.
        "characters" => Ok(json!([false, true].map(|small| (0..128).map(|c| keys::shown(c, small)).collect::<String>()))),
        "colours" => Ok((0..16).map(inspect::colour).collect()),
        _ => Err(format!("There’s no “{name}” command.")),
    }
}

/// Puts a Mac's file on a disc: BASIC's text as a program, if asked, and what's in a P00 as what it says it is.
fn add_file(d: &mut Disc, a: &Value) -> Result<(), String> {
    let from = text(a, "from")?;
    let b = std::fs::read(from).map_err(|e| e.to_string())?;
    let file = Path::new(from).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let ext = extension(&file);
    let (mut name, mut kind, mut data) = (disc::petscii(file.rsplit_once('.').map_or(&file[..], |n| n.0)), if matches!(ext.as_str(), "seq" | "txt") { 1 } else { 2 }, b.clone());
    if let Some((n, x)) = disc::from_p00(&b) {
        (name, data) = (n, x.to_vec());
    } else if ext == "bas" && !tokenised(&b) {
        data = [&0x1001u16.to_le_bytes()[..], &from_text(&b)?].concat();
    } else if ext == "txt" {
        data = String::from_utf8_lossy(&b).chars().filter(|c| *c != '\r').filter_map(keys::petscii).collect();
    }
    if let Some(n) = a["file"].as_str() {
        name = disc::petscii(n);
    }
    if let Some(k) = a["kind"].as_str() {
        kind = disc::KINDS.iter().position(|x| x.eq_ignore_ascii_case(k)).ok_or("A file can be prg, seq or usr.")? as u8;
    }
    if let Some(f) = d.find(&name) {
        d.delete(&f);
    }
    d.write(&name, kind, &data)
}

/// A file from a disc to the Mac: BASIC, or a sequential file, as text if asked.
fn extract(d: &Disc, a: &Value) -> Answer {
    let f = d.find(&disc::petscii(text(a, "file")?)).ok_or("That file isn’t on the disc.")?;
    let b = d.read(&f);
    let out = match b.get(2..) {
        Some(p) if flag(a, "text") && f.kind == 2 => match basic::text(p) {
            t if t.is_empty() => return Err("That program isn’t in BASIC.".into()),
            t => t.into_bytes(),
        },
        _ if flag(a, "text") => b.iter().filter_map(|c| keys::printed(*c, true)).collect::<String>().into_bytes(),
        _ => b,
    };
    match a["to"].as_str() {
        Some(to) => {
            std::fs::write(to, &out).map_err(|e| e.to_string())?;
            Ok(json!({"size": out.len()}))
        }
        None => Ok(json!({"size": out.len(), "text": String::from_utf8_lossy(&out)})),
    }
}

fn drive(a: &Value) -> usize {
    match &a["drive"] {
        // (By its number, or from 0.)
        Value::String(s) => matches!(s.as_str(), "9" | "1") as usize,
        v => matches!(v.as_u64(), Some(1 | 9)) as usize,
    }
}
fn merge(mut a: Value, b: Value) -> Value {
    if let (Some(a), Value::Object(b)) = (a.as_object_mut(), b) {
        a.extend(b);
    }
    a
}
fn set(b: &mut Breakpoint, a: &Value) {
    if let Some(s) = a["condition"].as_str() {
        b.condition = s.trim().into();
    }
    if let Some(s) = a["log"].as_str() {
        b.log = s.into();
    }
    if let Some(n) = a["ignore"].as_u64() {
        b.ignore = n as u32;
    }
    if let Some(v) = a["enabled"].as_bool() {
        b.enabled = v;
    }
    if let Some(v) = a["hits"].as_u64() {
        b.hits = v as u32;
    }
}
fn reason(r: &Reason) -> Value {
    json!({"kind": r.kind, "text": r.text, "breakpoint": r.breakpoint})
}
fn text<'a>(a: &'a Value, key: &str) -> Result<&'a str, String> {
    a[key].as_str().ok_or(format!("It needs “{key}”."))
}
fn flag(a: &Value, key: &str) -> bool {
    a[key].as_bool().unwrap_or(false)
}
pub fn hex(b: &[u8]) -> String {
    b.iter().map(|b| format!("{b:02X}")).collect()
}
pub fn unhex(s: &str) -> Option<Vec<u8>> {
    let d: Vec<u8> = s.chars().filter(|c| !c.is_whitespace()).map(|c| c.to_digit(16).map(|d| d as u8)).collect::<Option<_>>()?;
    (d.len() % 2 == 0).then(|| d.chunks(2).map(|p| p[0] << 4 | p[1]).collect())
}
