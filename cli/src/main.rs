//! macvic-cli: a VIC-20 without a window.

use vic_core::keys::{self, NO_KEYS};
use vic_core::session::{lone_command, Session};
use vic_core::{png, video, Stop};
use serde_json::{json, Value};
use std::process::exit;

const HELP: &str = "\
macvic-cli: a Commodore VIC-20 without a window.

  macvic-cli run [FILE] [options]         Run a disc (d64, d71, d81, g64), tape (tap, t64), cartridge (crt, a0, 20, 40, 60, bin), program (prg, p00),
                                         BASIC (bas), 6502 source (asm) or save state, or a ZIP of one
      --seconds N           Emulated seconds to run (10)
      --type TEXT           Type this when it’s ready (\\n for RETURN)
      --press AT:KEY[+KEY][:FOR]   Hold keys at a time, for so many seconds (0.1). Repeatable
      --screenshot FILE     Write the last frame, as a PNG
      --text                Print what’s on the screen at the end
      --wav FILE            Write the sound
      --state FILE          Write a save state at the end
      --from FILE           Start from a save state
      --ntsc                An American VIC-20, with 60 frames a second
      --memory SIZE         unexpanded, 3K, 8K, 16K, 24K or 35K, or blocks as in 1,5: otherwise it’s what FILE needs
      --rom FILE            Use your own ROM instead of MacVic’s: BASIC, KERNAL, characters or a 1541’s. Repeatable
      --true-drive          Emulate the whole 1541 (it needs its ROM)
      --log ADDRESS=TEXT    A log point: prints TEXT, with its {expressions}, each time ADDRESS runs
  macvic-cli info FILE                    What’s on a tape, disc or cartridge, or in a program
  macvic-cli extract DISC FILE TO         Copy a file off a disc
  macvic-cli list FILE                    A BASIC program as text
  macvic-cli assemble FILE.asm OUT.prg    Assemble a program
  macvic-cli rom FILE                     What a ROM is
  macvic-cli bench [FILE] [SECONDS]       How fast it runs";

fn fail<T>(e: impl std::fmt::Display) -> T {
    eprintln!("macvic-cli: {e}");
    exit(1)
}

fn machine() -> Session {
    Session::new(include_bytes!("../../resources/roms/vic.rom")).unwrap_or_else(fail)
}
fn command(s: &mut Session, name: &str, a: Value) -> Value {
    s.command(name, &a).unwrap_or_else(fail)
}

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let arg = |i: usize| a.get(i).map(|s| s.as_str()).unwrap_or_else(|| { println!("{HELP}"); exit(2) });
    let print = |v: Result<Value, String>| println!("{}", serde_json::to_string_pretty(&v.unwrap_or_else(fail)).unwrap());
    match arg(0) {
        "run" => run(&a[1..], None),
        "bench" => run(&a[1..2.min(a.len())], Some(a.get(2).and_then(|s| s.parse().ok()).unwrap_or(60.0))),
        "info" => print(lone_command("look", &json!({"path": arg(1)}))),
        "list" => println!("{}", lone_command("look", &json!({"path": arg(1)})).unwrap_or_else(fail)["text"].as_str().unwrap_or("That isn’t a BASIC program.")),
        "rom" => print(lone_command("rom", &json!({"path": arg(1)}))),
        "extract" => print(lone_command("extract", &json!({"path": arg(1), "file": arg(2), "to": arg(3)}))),
        "assemble" => {
            let s = machine();
            let v = vic_core::debug::View { c: &s.vic, symbols: &s.symbols };
            let p = vic_core::asm::assemble_file(std::path::Path::new(arg(1)), &v).unwrap_or_else(fail);
            let code: Vec<_> = p.lines.iter().filter(|l| !l.bytes.is_empty()).collect();
            let from = code.iter().map(|l| l.address).min().unwrap_or_else(|| fail("There’s no code in it."));
            let end = code.iter().map(|l| l.address as usize + l.bytes.len()).max().unwrap();
            let mut b = vec![0u8; end - from as usize];
            for l in code {
                b[(l.address - from) as usize..][..l.bytes.len()].copy_from_slice(&l.bytes);
            }
            // (With BASIC first, it's as it's run from BASIC, and starts with RUN.)
            let entry = p.entry.unwrap_or(from);
            std::fs::write(arg(2), [&from.to_le_bytes()[..], &b].concat()).unwrap_or_else(fail);
            println!("{} bytes at ${from:04X}, starting at ${entry:04X}", b.len());
        }
        "help" | "--help" | "-h" => println!("{HELP}"),
        c => fail(format!("There’s no “{c}” command. Try “macvic-cli help”.")),
    }
}

fn run(a: &[String], bench: Option<f64>) {
    let (mut file, mut seconds) = (None, bench.unwrap_or(10.0));
    let (mut shot, mut wav, mut state, mut from, mut typed) = (None, None, None, None, None);
    let (mut presses, mut logs, mut text, mut hardware) = (Vec::new(), Vec::new(), false, json!({}));
    let mut roms = Vec::new();
    let mut it = a.iter();
    while let Some(x) = it.next() {
        let mut next = || it.next().cloned().unwrap_or_else(|| fail(format!("{x} needs something after it.")));
        match x.as_str() {
            "--seconds" => seconds = next().parse().unwrap_or_else(fail),
            "--screenshot" => shot = Some(next()),
            "--wav" => wav = Some(next()),
            "--state" => state = Some(next()),
            "--from" => from = Some(next()),
            "--type" => typed = Some(next().replace("\\n", "\n")),
            "--log" => logs.push(next()),
            "--text" => text = true,
            "--ntsc" => hardware["standard"] = json!("NTSC"),
            "--memory" => {
                let m = next();
                let blocks: Result<Vec<u64>, _> = m.split(',').map(|b| b.parse::<u64>()).collect();
                hardware["memory"] = blocks.map_or(json!(m), |b| json!(b));
            }
            "--true-drive" => hardware["trueDrive"] = json!(true),
            "--rom" => roms.push(next()),
            "--press" => {
                let p = next();
                let w: Vec<&str> = p.split(':').collect();
                let at: f64 = w[0].parse().unwrap_or_else(fail);
                let keys: Vec<u8> = w.get(1).copied().unwrap_or("").split('+').map(|k| keys::named(k).unwrap_or_else(|| fail(format!("There’s no “{k}” key.")))).collect();
                presses.push((at, at + w.get(2).map_or(0.1, |s| s.parse().unwrap_or_else(fail)), keys));
            }
            o if o.starts_with("--") => fail(format!("There’s no {o} option.")),
            f => file = Some(f.to_string()),
        }
    }
    let mut s = machine();
    s.rewind.enabled = false;
    if !roms.is_empty() {
        hardware["roms"] = json!(roms);
    }
    command(&mut s, "set_machine", hardware);
    match (&file, from) {
        (_, Some(f)) => s.load_state(&std::fs::read(f).unwrap_or_else(fail)).unwrap_or_else(fail),
        (Some(f), _) => {
            command(&mut s, "open", json!({"path": f}));
        }
        _ => {
            let hz = s.vic.bus.hz() as u64;
            s.vic.run(hz * 3, false);
        }
    }
    if let Some(t) = typed {
        command(&mut s, "type", json!({"text": t}));
    }
    for l in logs {
        let (at, text) = l.split_once('=').unwrap_or_else(|| fail("A log point is ADDRESS=TEXT."));
        command(&mut s, "add_breakpoint", json!({"address": at, "log": text}));
    }
    let begin = s.vic.seconds();
    let start = std::time::Instant::now();
    let (mut sound, mut logged) = (Vec::new(), 0);
    while s.vic.seconds() < begin + seconds {
        let t = s.vic.seconds() - begin;
        let mut rows = NO_KEYS;
        for k in presses.iter().filter(|p| t >= p.0 && t < p.1).flat_map(|p| &p.2) {
            rows[*k as usize >> 4] |= 1 << (k & 7);
        }
        s.input(rows);
        if s.run(100_000) == Stop::Debugger {
            break;
        }
        s.vic.bus.catch_up();
        if wav.is_some() {
            sound.append(&mut s.vic.bus.sound.output);
        } else {
            s.vic.bus.sound.output.clear();
        }
        for l in s.debug.log.iter().filter(|l| l.number > logged) {
            println!("{:10.4}  {}", l.at as f64 / s.vic.bus.hz() as f64, l.text);
        }
        logged = s.debug.log_total;
    }
    let took = start.elapsed().as_secs_f64();
    if bench.is_some() {
        println!("{seconds:.0} emulated seconds in {took:.2}: {:.1} times a real one’s speed.", seconds / took);
    }
    if let Some(p) = shot {
        std::fs::write(p, png::encode(&s.vic.bus.video.frame[..if s.vic.bus.hardware.ntsc { video::NTSC_HEIGHT } else { video::HEIGHT } * video::WIDTH], video::WIDTH, 3, 2)).unwrap_or_else(fail);
    }
    if text {
        println!("{}", command(&mut s, "screen_text", json!({}))["text"].as_str().unwrap());
    }
    if let Some(p) = wav {
        let n = sound.len() as u32 * 2;
        let mut o = b"RIFF".to_vec();
        o.extend((n + 36).to_le_bytes());
        o.extend(b"WAVEfmt \x10\0\0\0\x01\0\x01\0\x44\xAC\0\0\x88\x58\x01\0\x02\0\x10\0data");
        o.extend(n.to_le_bytes());
        o.extend(sound.iter().flat_map(|v| v.to_le_bytes()));
        std::fs::write(p, o).unwrap_or_else(fail);
    }
    if let Some(p) = state {
        std::fs::write(p, s.vic.save_state()).unwrap_or_else(fail);
    }
}
