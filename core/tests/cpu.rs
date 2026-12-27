//! The 6502 against other people's tests.

use vic_core::cpu::{Bus, Cpu, U};
use serde_json::Value;
use std::io::Read;

/// Memory, and a note of each cycle.
struct Flat {
    memory: Vec<u8>,
    cycles: Vec<(u16, u8, bool)>,
    note: bool,
}
impl Bus for Flat {
    fn read(&mut self, a: u16) -> u8 {
        let v = self.memory[a as usize];
        if self.note {
            self.cycles.push((a, v, false));
        }
        v
    }
    fn write(&mut self, a: u16, v: u8) {
        self.memory[a as usize] = v;
        if self.note {
            self.cycles.push((a, v, true));
        }
    }
    fn waiting(&self, _: u32) -> (bool, bool) {
        (false, false)
    }
    fn take_nmi(&mut self) {}
}

fn number(v: &Value) -> u16 {
    v.as_u64().unwrap() as u16
}

/// SingleStepTests' cases: registers, memory and every cycle on the bus. Returns those tried, and what went wrong.
fn single_steps(tests: &[Value]) -> (usize, Vec<String>) {
    let mut wrong = vec![];
    let mut b = Flat { memory: vec![0; 65536], cycles: vec![], note: true };
    for t in tests {
        let (from, to) = (&t["initial"], &t["final"]);
        let load = |s: &Value| Cpu { pc: number(&s["pc"]), s: number(&s["s"]) as u8, a: number(&s["a"]) as u8, x: number(&s["x"]) as u8, y: number(&s["y"]) as u8, p: number(&s["p"]) as u8 | U, ..Cpu::default() };
        for r in from["ram"].as_array().unwrap() {
            b.memory[number(&r[0]) as usize] = number(&r[1]) as u8;
        }
        b.cycles.clear();
        let mut c = load(from);
        c.step(&mut b);
        let want = load(to);
        let cycles: Vec<(u16, u8, bool)> = t["cycles"].as_array().unwrap().iter().map(|c| (number(&c[0]), number(&c[1]) as u8, c[2] == "write")).collect();
        let jam = c.jammed;
        let memory = to["ram"].as_array().unwrap().iter().all(|r| b.memory[number(&r[0]) as usize] == number(&r[1]) as u8);
        (c.jammed, c.next, c.entered) = (false, Default::default(), 0);
        // (One that jams has no end to compare: only how it starts.)
        let same = if jam { cycles.starts_with(&b.cycles) } else { c == want && memory && cycles == b.cycles };
        if !same {
            wrong.push(format!("{}: {c:?} not {want:?}, {:X?} not {cycles:X?}", t["name"], b.cycles));
        }
        for r in from["ram"].as_array().unwrap().iter().chain(to["ram"].as_array().unwrap()) {
            b.memory[number(&r[0]) as usize] = 0;
        }
    }
    (tests.len(), wrong)
}

/// A few of the cases for each opcode, kept here.
#[test]
fn single_step_sample() {
    let mut t = String::new();
    flate2::read::GzDecoder::new(&include_bytes!("data/singlestep-6502.json.gz")[..]).read_to_string(&mut t).unwrap();
    let all: Vec<Value> = serde_json::from_str(&t).unwrap();
    let (tried, wrong) = single_steps(&all);
    assert!(wrong.is_empty(), "{} of {tried}: {:#?}", wrong.len(), &wrong[..wrong.len().min(5)]);
    assert_eq!(tried, 256 * 12);
}

/// All of them, a gigabyte: MACVIC_SINGLESTEP is the folder with 00.json to ff.json.
#[test]
fn single_step_whole() {
    let Ok(folder) = std::env::var("MACVIC_SINGLESTEP") else { return };
    let next = std::sync::atomic::AtomicU32::new(0);
    let results = std::sync::Mutex::new((0, 0, vec![]));
    std::thread::scope(|s| {
        for _ in 0..4 {
            s.spawn(|| {
                loop {
                    let op = next.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                    if op > 255 {
                        break;
                    }
                    let t: Vec<Value> = serde_json::from_slice(&std::fs::read(format!("{folder}/{op:02x}.json")).unwrap()).unwrap();
                    let (tried, wrong) = single_steps(&t);
                    let mut r = results.lock().unwrap();
                    r.0 += tried;
                    r.1 += wrong.len();
                    if !wrong.is_empty() {
                        r.2.push(format!("{op:02x}: {} of {tried} wrong. {}", wrong.len(), wrong[0]));
                    }
                }
            });
        }
    });
    let r = results.into_inner().unwrap();
    println!("SingleStepTests 6502: {} of {} passed", r.0 - r.1, r.0);
    assert!(r.2.is_empty(), "{:#?}", r.2);
}

/// Klaus Dormann's: it stays in one place when it's done, or has found something wrong.
#[test]
fn dormann_functional() {
    let mut m = vec![];
    flate2::read::GzDecoder::new(&include_bytes!("data/dormann-functional.bin.gz")[..]).read_to_end(&mut m).unwrap();
    let mut b = Flat { memory: m, cycles: vec![], note: false };
    let mut c = Cpu { pc: 0x400, s: 0xFF, p: U, ..Cpu::default() };
    for n in 0.. {
        let at = c.pc;
        c.step(&mut b);
        if c.pc == at {
            assert_eq!(at, 0x3469, "it stopped after {n} instructions");
            assert!(n > 30_000_000);
            return;
        }
    }
}

/// Decimal arithmetic, against what a 6502 does digit by digit, for every pair of numbers that are really decimal.
#[test]
fn decimal() {
    let mut b = Flat { memory: vec![0; 65536], cycles: vec![], note: false };
    for (x, y, carry) in (0..100u32).flat_map(|x| (0..100u32).flat_map(move |y| [(x, y, 0), (x, y, 1)])) {
        let bcd = |v: u32| (v / 10 % 10 * 16 + v % 10) as u8;
        for (op, sum) in [(0x69, x + y + carry), (0xE9, 100 + x - y - (1 - carry))] {
            b.memory[0x200] = op;
            b.memory[0x201] = bcd(y);
            let mut c = Cpu { pc: 0x200, a: bcd(x), p: U | 8 | carry as u8, ..Cpu::default() };
            c.step(&mut b);
            assert_eq!((c.a, c.p & 1 != 0), (bcd(sum), sum > 99), "{op:X} {x} {y} {carry}");
        }
    }
}

/// Wolfgang Lorenz's, as far as they're about the 6502 and not about a C64: MACVIC_LORENZ is the folder of his programs.
/// They're given what they ask for by way of a KERNAL, and VICE's copies say how they did at $D7FF.
#[test]
fn lorenz() {
    let Ok(folder) = std::env::var("MACVIC_LORENZ") else { return };
    // The chips, the 6510's own port and the C64's memory map, or interrupts from either.
    let others = ["cia", "cnt", "cpuport", "cputiming", "flipos", "icr", "imr", "irq", "loadth", "mmu", "nmi", "oneshot", "start", "trap"];
    let mut names: Vec<_> = std::fs::read_dir(&folder).unwrap().map(|f| f.unwrap().path()).filter(|p| p.extension().is_some_and(|e| e == "prg")).collect();
    names.sort();
    let (mut passed, mut wrong, mut left) = (0, vec![], 0);
    for p in names {
        let name = p.file_stem().unwrap().to_string_lossy().into_owned();
        if others.iter().any(|o| name.starts_with(o)) {
            left += 1;
            continue;
        }
        let d = std::fs::read(&p).unwrap();
        let mut b = Flat { memory: vec![0; 65536], cycles: vec![], note: false };
        let at = u16::from_le_bytes([d[0], d[1]]) as usize;
        b.memory[at..at + d.len() - 2].copy_from_slice(&d[2..]);
        for (a, v) in [(0xA003, 0x80), (0xFFFE, 0x48), (0xFFFF, 0xFF), (0x1FE, 0xFF), (0x1FF, 0x7F)] {
            b.memory[a] = v;
        }
        b.memory[0xFF48..0xFF5B].copy_from_slice(&[0x48, 0x8A, 0x48, 0x98, 0x48, 0xBA, 0xBD, 4, 1, 0x29, 0x10, 0xF0, 3, 0x6C, 0x16, 3, 0x6C, 0x14, 3]);
        b.memory[0xD7FF] = 0x55;
        for a in [0xFFD2, 0xE16F, 0xFFE4, 0xFF8A, 0xFF84, 0xFF81, 0xFFBD, 0xFFBA] {
            b.memory[a] = 0x60;
        }
        let sys = d[7..].iter().take_while(|b| b.is_ascii_digit()).fold(0, |n, b| n * 10 + (b - b'0') as u16);
        let mut c = Cpu { pc: sys, s: 0xFD, p: U | 4, ..Cpu::default() };
        let mut said = String::new();
        let ok = (0..60_000_000u64).find_map(|_| {
            match c.pc {
                0xFFD2 => {
                    said.push(if c.a == 13 { '\n' } else { c.a as char });
                    b.memory[0x30C] = 0;
                }
                0xFFE4 => c.a = 3,
                0xE16F | 0xFFD5 | 0x8000 | 0xA474 => return Some(b.memory[0xD7FF] == 0),
                _ => {}
            }
            c.step(&mut b);
            c.jammed.then_some(false)
        }) == Some(true);
        if ok { passed += 1 } else { wrong.push(format!("{name}: {}", said.escape_debug())) }
    }
    println!("Lorenz: {passed} of {} passed, {left} left out", passed + wrong.len());
    assert!(wrong.is_empty() && passed > 0, "{wrong:#?}");
}
