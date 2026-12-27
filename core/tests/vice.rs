//! VICE's own test programs, which it shares with other emulators' authors. They aren't in here: fetch
//! https://svn.code.sf.net/p/vice-emu/code/testprogs, then
//!   MACVIC_VICE_TESTS=<its folder> cargo test --release --test vice -- --nocapture
//! MACVIC_VICE_ONLY=text picks out some, and MACVIC_VICE_SHOW=1 prints the screens of the ones that fail.
//! The programs report by writing to $910F: 0 if all's well.

use serde_json::json;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicUsize, Ordering};
use vic_core::machine::Stop;
use vic_core::session::Session;

struct Case {
    folder: String,
    program: String,
    limit: u64,
    options: Vec<String>,
}

fn normal(p: &str) -> String {
    let mut out: Vec<&str> = vec![];
    for x in p.split('/') {
        match x {
            "" | "." => {}
            ".." => {
                out.pop();
            }
            _ => out.push(x),
        }
    }
    out.join("/")
}

fn go(root: &Path, c: &Case, roms: &[u8]) -> Result<(), String> {
    let mut s = Session::new(roms)?;
    let folder = root.join(&c.folder);
    let cart = c.options.iter().find_map(|x| x.strip_prefix("mountcrt:"));
    let memory = if c.options.iter().any(|o| o == "vic20-32k") { "35K" } else if c.options.iter().any(|o| o == "vic20-8k") { "8K" } else { "unexpanded" };
    let path = folder.join(cart.unwrap_or(&c.program));
    if !path.exists() {
        return Err("missing".into());
    }
    s.command("add_breakpoint", &json!({"kind": "write", "address": "$910F"}))?;
    s.command("open", &json!({"path": path, "memory": memory}))?;
    let until = s.vic.bus.now + c.limit;
    let mut code = None;
    while s.vic.bus.now < until && code.is_none() {
        let left = until - s.vic.bus.now;
        if s.run(left.min(20_000)) == Stop::Debugger {
            let r = s.command("stop_reason", &json!({}))?["text"].as_str().unwrap_or("").to_string();
            code = r.split("wrote $").nth(1).and_then(|t| u8::from_str_radix(&t[..2], 16).ok());
        }
        s.vic.bus.sound.output.clear();
    }
    if std::env::var("MACVIC_VICE_SHOW").is_ok() && code != Some(0) {
        println!("--- {} {}\n{}", c.program, c.options.join(" "), vic_core::inspect::screen_text(&s.vic).join("\n"));
    }
    match code {
        Some(0) => Ok(()),
        Some(v) => Err(format!("said {v:02X}")),
        None => Err(format!("timed out{}", if s.vic.cpu.jammed { ", jammed" } else { "" })),
    }
}

#[test]
fn vices_test_programs() {
    let Ok(root) = std::env::var("MACVIC_VICE_TESTS") else { return };
    let root = PathBuf::from(root);
    let only = std::env::var("MACVIC_VICE_ONLY").unwrap_or_default();
    let list = std::fs::read(root.join("testbench/vic20-testlist.in")).unwrap();
    let (mut cases, mut left) = (vec![], BTreeMap::new());
    for l in String::from_utf8_lossy(&list).lines().map(str::trim).filter(|l| !l.is_empty() && !l.starts_with('#')) {
        let p: Vec<&str> = l.split(',').collect();
        let why = if p[2] != "exitcode" {
            Some("needs a person, or a picture")
        } else if l.contains("geo512k") || l.contains("rama-emd") {
            Some("needs hardware there isn't")
        } else if l.contains("expect:") {
            Some("is meant to fail")
        } else {
            None
        };
        if let Some(w) = why {
            *left.entry(w).or_insert(0) += 1;
        } else if l.contains(&only) {
            cases.push(Case { folder: normal(&format!("testbench/{}", p[0])), program: p[1].into(), limit: p[3].parse().unwrap(), options: p[4..].iter().map(|s| s.to_string()).collect() });
        }
    }
    let roms = std::fs::read(concat!(env!("CARGO_MANIFEST_DIR"), "/../resources/roms/vic.rom")).unwrap();
    let (next, results) = (AtomicUsize::new(0), Mutex::new(BTreeMap::new()));
    std::thread::scope(|s| {
        for _ in 0..4 {
            s.spawn(|| {
                while let Some((i, c)) = Some(next.fetch_add(1, Ordering::Relaxed)).and_then(|i| Some((i, cases.get(i)?))) {
                    let r = std::panic::catch_unwind(|| go(&root, c, &roms)).unwrap_or(Err("panicked".into()));
                    results.lock().unwrap().insert(i, r);
                }
            });
        }
    });
    let results = results.into_inner().unwrap();
    let mut groups: BTreeMap<&str, (u32, u32)> = BTreeMap::new();
    for (i, r) in &results {
        let c = &cases[*i];
        let g = groups.entry(&c.folder).or_default();
        g.1 += 1;
        match r {
            Ok(()) => g.0 += 1,
            Err(e) => println!("  {}/{} {}: {e}", c.folder, c.program, c.options.join(" ")),
        }
    }
    for (g, (ok, of)) in &groups {
        println!("{ok:4} of {of:4}  {g}");
    }
    let ok = results.values().filter(|r| r.is_ok()).count();
    println!("{ok} of {} passed; not tried: {left:?}", results.len());
    // Losing ground is a failure. The README says what's known to be wrong.
    if only.is_empty() {
        assert!(ok >= KNOWN, "it used to be {KNOWN}");
    }
}
const KNOWN: usize = 69;

/// Two of them save what the chips said, cycle by cycle, and come with the same from real machines: how many bytes
/// of those are different. The first $40 describe the test.
fn dump(root: &Path, test: &str, ntsc: bool, dump: &str) -> (usize, usize) {
    let folder = root.join("VIC20/split-tests").join(test);
    let mut s = Session::new(include_bytes!("../../resources/roms/vic.rom")).unwrap();
    s.command("set_machine", &json!({"standard": if ntsc { "ntsc" } else { "pal" }})).unwrap();
    let name = format!("{test}{}.prg", if ntsc { "_ntsc" } else { "" });
    s.command("open", &json!({"path": folder.join(name), "memory": "unexpanded"})).unwrap();
    for _ in 0..6000 {
        s.run(s.vic.bus.hz() as u64);
        s.vic.bus.sound.output.clear();
        if vic_core::inspect::screen_text(&s.vic).join("\n").contains("SAVE TO DISK") {
            break;
        }
    }
    if std::env::var("MACVIC_VICE_SHOW").is_ok() {
        println!("{}", vic_core::inspect::screen_text(&s.vic).join("\n"));
    }
    let theirs = std::fs::read(folder.join("dumps").join(dump)).unwrap();
    let wrong: Vec<usize> = (0x40..theirs.len() - 2).filter(|i| theirs[i + 2] != s.vic.bus.ram[0x17C0 + i]).collect();
    for i in wrong.iter().take(12) {
        println!("    {:03X}: {:02X} not {:02X}", i - 0x40, s.vic.bus.ram[0x17C0 + i], theirs[i + 2]);
    }
    println!("  {test} against {dump}: {} of {} different", wrong.len(), theirs.len() - 0x42);
    (wrong.len(), theirs.len() - 0x42)
}
#[test]
fn as_real_machines_were() {
    let Ok(root) = std::env::var("MACVIC_VICE_TESTS") else { return };
    let root = PathBuf::from(root);
    // (Real machines don't agree about $9100, where there's nothing; nor does one with itself, once each, about the pen.)
    for (test, ntsc, d, most) in [("timing", false, "dump6561e.prg", 0), ("timing", false, "dump6561-101.prg", 186), ("timing", true, "dump6560.prg", 168), ("timing", true, "dump6560-101.prg", 0), ("lightpen", false, "dump6561e.prg", 1), ("lightpen", true, "dump6560.prg", 1)] {
        assert!(dump(&root, test, ntsc, d).0 <= most, "{test} {d}");
    }
}
