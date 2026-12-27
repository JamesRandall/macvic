//! The session: what the app, the agent and the command line use.

use vic_core::machine::Stop;
use vic_core::session::{lone_command, Session};
use serde_json::{json, Value};

fn session() -> Session {
    let mut s = Session::new(include_bytes!("../../resources/roms/vic.rom")).unwrap();
    run(&mut s, 3.0);
    s
}
/// Whether the debugger stopped it.
fn run(s: &mut Session, seconds: f64) -> bool {
    let end = s.vic.bus.now + (seconds * s.vic.bus.hz() as f64) as u64;
    while s.vic.bus.now < end {
        if s.run(end - s.vic.bus.now) == Stop::Debugger {
            return true;
        }
    }
    false
}
fn ask(s: &mut Session, n: &str, a: Value) -> Value {
    s.command(n, &a).unwrap_or_else(|e| panic!("{n} {a}: {e}"))
}
fn screen(s: &mut Session) -> String {
    ask(s, "screen_text", json!({}))["text"].as_str().unwrap().to_string()
}
/// Runs until the screen says something.
fn wait(s: &mut Session, seconds: f64, text: &str) {
    for _ in 0..(seconds * 5.0) as u32 {
        if screen(s).contains(text) {
            return;
        }
        run(s, 0.2);
    }
    panic!("no “{text}” in {seconds} seconds:\n{}", screen(s));
}
fn file(name: &str, d: &[u8]) -> String {
    let dir = std::env::temp_dir().join(format!("macvic-test-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let p = dir.join(name);
    std::fs::write(&p, d).unwrap();
    p.to_string_lossy().into_owned()
}

#[test]
fn reads_the_screen() {
    let mut s = session();
    let t = screen(&mut s);
    assert!(t.contains("MACVIC BASIC") && t.contains("3583 BYTES FREE") && t.contains("READY."), "{t}");
    ask(&mut s, "type", json!({"text": "print \"hello, £5!\"\n"}));
    wait(&mut s, 5.0, "\nHELLO, £5!");
    // Tall characters, in a screen that's been made smaller, moved, and given characters copied to RAM.
    ask(&mut s, "set_listing", json!({"run": true, "text": "10 for i=0 to 511:poke 6144+i,peek(32768+i):next\n20 poke 36869,254:poke 36866,144:poke 36867,18\n30 for i=0 to 143:poke 7680+i,1+i-26*int(i/26):next\n40 goto 40"}));
    run(&mut s, 20.0);
    let t = ask(&mut s, "screen_text", json!({}));
    assert_eq!((t["columns"].as_u64(), t["rows"].as_u64()), (Some(16), Some(9)));
    assert!(screen(&mut s).starts_with("ABCDEFGHIJKLMNOP\nQRSTUVWXYZABCDEF"), "{t}");
}

#[test]
fn debugs_a_source_file() {
    let mut s = session();
    let p = file("count.asm", b"; counts\n * = $1800\nstart: ldx #5\nloop: txa\n jsr show\n dex\n bne loop\n rts\nshow:\n clc\n adc #'0'\n jsr $FFD2\n rts\n");
    let a = ask(&mut s, "open", json!({"path": p, "stopAtStart": true}));
    assert_eq!((a["kind"].as_str(), a["entry"].as_u64()), (Some("source"), Some(0x1800)));
    assert!(run(&mut s, 2.0));
    assert_eq!(s.vic.cpu.pc, 0x1800);
    let line = |s: &mut Session| ask(s, "source_line", json!({"address": "pc"}))["line"].as_u64().unwrap();
    assert_eq!(line(&mut s), 3);
    let step = |s: &mut Session, k: &str| {
        ask(s, "step", json!({"kind": k}));
        assert!(run(s, 1.0), "{k}");
    };
    step(&mut s, "line");
    step(&mut s, "line");
    assert_eq!(line(&mut s), 5);
    step(&mut s, "line_over");
    assert_eq!(line(&mut s), 6);
    ask(&mut s, "add_breakpoint", json!({"file": p, "line": 11, "condition": "x == 3"}));
    assert!(run(&mut s, 1.0));
    assert_eq!((line(&mut s), s.vic.cpu.x), (11, 3));
    let stack = ask(&mut s, "call_stack", json!({}));
    assert_eq!((stack[1]["line"].as_u64(), stack[0]["called"].as_str()), (Some(5), Some("show")), "{stack:#}");
    step(&mut s, "out");
    assert_eq!(line(&mut s), 6);
    // Back over it all.
    let now = s.vic.bus.now;
    let r = ask(&mut s, "reverse_continue", json!({}));
    assert_eq!((r["line"].as_u64(), s.vic.cpu.x), (Some(11), 3));
    ask(&mut s, "back", json!({"count": 2}));
    assert_eq!(line(&mut s), 5);
    assert!(s.vic.bus.now < now);
    // And it goes the same way again.
    ask(&mut s, "delete_breakpoint", json!({"all": true}));
    wait(&mut s, 1.0, "54321");
}

#[test]
fn watches_memory_interrupts_and_the_beam() {
    let mut s = session();
    ask(&mut s, "add_breakpoint", json!({"kind": "write", "address": "$9000", "length": 4}));
    ask(&mut s, "type", json!({"text": "poke 36866,77\n"}));
    assert!(run(&mut s, 5.0));
    let r = ask(&mut s, "stop_reason", json!({}));
    assert!(r["text"].as_str().unwrap().contains("wrote $4D to VIC_COLUMNS"), "{r}");
    let at = s.vic.bus.now;
    run(&mut s, 0.5);
    ask(&mut s, "reverse_continue", json!({}));
    assert_eq!(s.vic.bus.now, at);
    ask(&mut s, "delete_breakpoint", json!({"all": true}));

    ask(&mut s, "add_breakpoint", json!({"kind": "interrupt", "source": "irq", "log": "at {pc} line {scanline:d}"}));
    assert!(!run(&mut s, 0.5));
    let n = ask(&mut s, "log", json!({}))["lines"].as_array().unwrap().len();
    // (The KERNAL's sixty times a second.)
    assert!((29..=31).contains(&n), "{n}");
    ask(&mut s, "delete_breakpoint", json!({"all": true}));

    ask(&mut s, "add_breakpoint", json!({"kind": "scanline", "line": 100}));
    assert!(run(&mut s, 0.1) && s.vic.bus.video.line == 100);
    let first = s.vic.bus.now;
    assert!(run(&mut s, 0.1) && s.vic.bus.video.line == 100);
    assert!((s.vic.bus.now - first).abs_diff(312 * 71) < 12);
    ask(&mut s, "reverse_continue", json!({}));
    assert_eq!(s.vic.bus.now, first);
    ask(&mut s, "delete_breakpoint", json!({"all": true}));

    ask(&mut s, "add_breakpoint", json!({"kind": "crash"}));
    ask(&mut s, "poke", json!({"address": 7168, "value": 2}));
    ask(&mut s, "type", json!({"text": "sys 7168\n"}));
    assert!(run(&mut s, 5.0) && s.vic.cpu.jammed);
    assert!(ask(&mut s, "stop_reason", json!({}))["text"].as_str().unwrap().contains("at $1C00"));
    for bad in [json!({"address": "nowhere"}), json!({"address": 0, "condition": "1+"}), json!({"kind": "odd", "address": 0}), json!({"kind": "scanline", "line": 312})] {
        assert!(s.command("add_breakpoint", &bad).is_err(), "{bad}");
    }
}

#[test]
fn debugs_basic() {
    let mut s = session();
    ask(&mut s, "set_listing", json!({"text": "10 n%=3:t$=\"vic\":DIM a(2,1)\n20 a(1,1)=1.5\n30 FOR i=1 TO 3\n40 x=x+i\n50 NEXT\n60 PRINT \"total\";x\n", "run": true}));
    ask(&mut s, "add_breakpoint", json!({"kind": "basic", "line": 40}));
    assert!(run(&mut s, 2.0));
    assert_eq!(ask(&mut s, "listing", json!({}))["current"], 40);
    for want in [50, 40] {
        ask(&mut s, "step", json!({"kind": "basic"}));
        assert!(run(&mut s, 1.0));
        assert_eq!(ask(&mut s, "listing", json!({}))["current"], want);
    }
    let v = ask(&mut s, "variables", json!({}));
    let get = |n: &str| v.as_array().unwrap().iter().find(|x| x["name"] == n).map(|x| x["value"].as_str().unwrap().to_string()).unwrap_or_else(|| panic!("{n}: {v:#}"));
    assert_eq!((get("n%"), get("t$"), get("x"), get("i")), ("3".into(), "\"vic\"".into(), "1".into(), "2".into()));
    assert!(get("a(2,1)").contains("1.5"), "{v:#}");
    // Back to the first time round.
    let r = ask(&mut s, "reverse_continue", json!({}));
    assert_eq!((r["basicLine"].as_u64(), ask(&mut s, "evaluate", json!({"expression": "basicline"}))["value"].as_u64()), (Some(40), Some(40)));
    ask(&mut s, "delete_breakpoint", json!({"all": true}));
    wait(&mut s, 2.0, "TOTAL 6");
    run(&mut s, 0.2);
    assert_eq!(ask(&mut s, "listing", json!({}))["current"], 0);
    assert!(s.command("step", &json!({"kind": "basic"})).is_err());
}

#[test]
fn opens_programs_and_tapes() {
    let mut s = session();
    let bas = file("hello.bas", b"10 PRINT \"FROM A FILE\"\n20 OPEN 4,4:PRINT#4,\"PRINTED\":CLOSE 4\n");
    ask(&mut s, "open", json!({"path": bas}));
    wait(&mut s, 3.0, "\nFROM A FILE");
    run(&mut s, 1.0);
    assert_eq!(ask(&mut s, "printer", json!({}))["text"].as_str().unwrap().trim(), "PRINTED");

    // A tape of it, made by the machine, started by itself.
    ask(&mut s, "tape", json!({"do": "record"}));
    ask(&mut s, "type", json!({"text": "save\"hello\"\n"}));
    run(&mut s, 45.0);
    let tap = file("hello.tap", b"");
    ask(&mut s, "tape", json!({"do": "finish", "path": tap}));
    let a = ask(&mut s, "open", json!({"path": tap}));
    assert_eq!(a["files"][0]["name"], "HELLO", "{a:#}");
    wait(&mut s, 90.0, "\nFROM A FILE");

    // One that isn't BASIC, and one that starts itself.
    ask(&mut s, "open", json!({"path": file("code.prg", &[0, 0x1C, 0xA9, 65, 0x20, 0xD2, 0xFF, 0x60])}));
    wait(&mut s, 3.0, "SYS7168\nA");
    let mut own = vec![0x02, 0x03, 0x0B, 0x03];
    own.extend([0; 7]);
    own.extend([0xA9, 66, 0x20, 0xD2, 0xFF, 0x4C, 0x10, 0x03]);
    let a = ask(&mut s, "open", json!({"path": file("own.prg", &own)}));
    assert_eq!((a["kind"].as_str(), a["load"].as_u64()), (Some("binary"), Some(0x302)));
    run(&mut s, 8.0);
    let t = screen(&mut s);
    assert_eq!(s.vic.cpu.pc, 0x310, "{t}");
    assert!(s.command("open", &json!({"path": file("odd.xyz", b"what")})).is_err());
}

#[test]
fn opens_discs_and_states() {
    let mut s = session();
    let bas = file("hi.bas", b"10 PRINT \"FROM A DISC\"\n");
    for format in ["d64", "d71", "d81", "g64"] {
        let d = file(&format!("hi.{format}"), b"");
        lone_command("new_disc", &json!({"path": d, "format": format, "name": "TESTING"})).unwrap();
        let l = lone_command("add", &json!({"path": d, "from": bas})).unwrap();
        assert_eq!((l["files"][0]["name"].as_str(), l["title"].as_str(), l["files"][0]["kind"].as_str()), (Some("HI"), Some("TESTING"), Some("prg")), "{l:#}");
        assert_eq!(lone_command("extract", &json!({"path": d, "file": "HI", "text": true})).unwrap()["text"], "10 PRINT \"from a disc\"\n");
        ask(&mut s, "open", json!({"path": d, "drive": 8}));
        wait(&mut s, 15.0, "\nFROM A DISC");
    }
    // In a ZIP, in the other drive.
    let (d, z) = (file("hi.d64", &std::fs::read(file("x", b"")).unwrap()), file("hi.zip", b""));
    lone_command("new_disc", &json!({"path": d})).unwrap();
    lone_command("add", &json!({"path": d, "from": bas})).unwrap();
    std::fs::remove_file(&z).unwrap();
    assert!(std::process::Command::new("zip").args(["-qj", &z, &d]).status().unwrap().success());
    assert_eq!(lone_command("look", &json!({"path": z})).unwrap()["kind"], "disc");
    ask(&mut s, "open", json!({"path": z, "drive": 9}));
    wait(&mut s, 15.0, "\nFROM A DISC");
    assert!(screen(&mut s).contains(",9,1"));

    let state = file("now.vicstate", b"");
    ask(&mut s, "save_snapshot", json!({"path": state}));
    ask(&mut s, "keep", json!({}));
    for back in ["open", "restore"] {
        ask(&mut s, "type", json!({"text": "print chr$(147)\n"}));
        run(&mut s, 3.0);
        assert!(!screen(&mut s).contains("FROM A DISC"));
        ask(&mut s, back, json!({"path": state}));
        run(&mut s, 0.1);
        assert!(screen(&mut s).contains("FROM A DISC"));
    }
}

#[test]
fn changes_the_machine() {
    let mut s = session();
    let m = ask(&mut s, "set_machine", json!({"standard": "ntsc", "memory": "35K", "drives": [true, true]}));
    assert_eq!((m["standard"].as_str(), m["memory"].as_str(), m["blocks"].clone(), m["automaticMemory"].as_bool(), m["hz"].as_u64()), (Some("NTSC"), Some("35K"), json!([0, 1, 2, 3, 5]), Some(false), Some(1_022_727)));
    wait(&mut s, 4.0, "READY.");
    assert!(screen(&mut s).contains("28159 BYTES FREE"));
    ask(&mut s, "poke", json!({"address": 0xA100, "text": "expanded"}));
    ask(&mut s, "poke", json!({"address": 0x400, "text": "expanded"}));
    assert_eq!(ask(&mut s, "search", json!({"text": "expanded"}))["addresses"], json!([0x400, 0xA100]));
    let m = ask(&mut s, "set_machine", json!({"memory": [1, 5]}));
    assert_eq!(m["memory"], "blocks 1, 5");
    assert!(s.command("set_machine", &json!({"memory": [4]})).is_err() && s.command("set_machine", &json!({"memory": "64K"})).is_err());
    ask(&mut s, "set_machine", json!({"memory": "automatic"}));
    // Characters of someone's own, that are the same but for the A.
    let mut rom = include_bytes!("../../resources/roms/vic.rom")[0x4000..].to_vec();
    rom[8..16].fill(0x55);
    let p = file("mine.rom", &rom);
    assert_eq!(lone_command("rom", &json!({"path": p})).unwrap()["kind"], "characters");
    let m = ask(&mut s, "set_machine", json!({"roms": [p]}));
    assert_eq!((m["roms"]["characters"]["bundled"].as_bool(), m["roms"]["kernal"]["bundled"].as_bool()), (Some(false), Some(true)));
    assert_eq!(ask(&mut s, "peek", json!({"address": 0x8008, "length": 2}))["hex"], "5555");
    // A state from it isn't for a machine without them.
    let state = s.vic.save_state();
    ask(&mut s, "set_machine", json!({"roms": []}));
    assert!(s.load_state(&state).unwrap_err().contains("character ROM"));
    let folder = std::env::temp_dir().join(format!("macvic-roms-{}", std::process::id()));
    let r = lone_command("add_roms", &json!({"paths": [p, file("not.rom", b"no")], "folder": folder})).unwrap();
    assert_eq!((r["found"][0]["file"].as_str(), r["rejected"][0]["name"].as_str()), (Some("mine.rom"), Some("not.rom")));
}

/// What's opened says how much memory it needs, unless someone's said.
#[test]
fn finds_the_memory_for_a_program() {
    let mut s = session();
    let basic = |at: u16, more: usize| {
        let mut d = at.to_le_bytes().to_vec();
        d.extend(vic_core::basic::tokenise("10 print\"here i am\"", at).unwrap());
        d.resize(d.len() + more, 0);
        file(&format!("{at}-{more}.prg"), &d)
    };
    for (path, memory, start) in [(basic(0x1001, 0), "unexpanded", 0x1001), (basic(0x401, 0), "3K", 0x401), (basic(0x1201, 0), "24K", 0x1201), (basic(0x1001, 6000), "24K", 0x1201)] {
        assert_eq!(ask(&mut s, "open", json!({"path": path}))["memory"], memory, "{path}");
        wait(&mut s, 5.0, "\nHERE I AM");
        assert_eq!(u16::from_le_bytes([s.vic.bus.ram[43], s.vic.bus.ram[44]]), start);
    }
    // Code goes where it's for, and what's there is found.
    let code = file("code-4000.prg", &[0, 0x40, 0xA9, 65, 0x20, 0xD2, 0xFF, 0x60]);
    assert_eq!(ask(&mut s, "open", json!({"path": code}))["memory"], "blocks 2");
    wait(&mut s, 5.0, "SYS16384\nA");
    // Someone's own choice is kept, and BASIC's programs are moved to fit it.
    ask(&mut s, "set_machine", json!({"memory": "8K"}));
    assert_eq!(ask(&mut s, "open", json!({"path": basic(0x1001, 0)}))["memory"], "8K");
    wait(&mut s, 5.0, "\nHERE I AM");
    assert_eq!(ask(&mut s, "open", json!({"path": basic(0x1001, 0), "memory": "3K"}))["memory"], "3K");
    wait(&mut s, 5.0, "\nHERE I AM");
}

#[test]
fn traces_and_profiles() {
    let mut s = session();
    ask(&mut s, "trace", json!({"on": true}));
    ask(&mut s, "profile", json!({"on": true}));
    run(&mut s, 0.1);
    let t = ask(&mut s, "trace", json!({"on": false, "count": 10}));
    assert_eq!(t["lines"].as_array().unwrap().len(), 10);
    let p = ask(&mut s, "profile", json!({"on": false}));
    assert!(p["cycles"].as_u64().unwrap() > 90_000);
    let d = ask(&mut s, "disassemble", json!({"address": "CHROUT", "count": 6, "before": 2}));
    assert_eq!(d[2]["symbol"], "CHROUT", "{d:#}");
    let a = ask(&mut s, "assemble", json!({"address": "$1C00", "source": "lda #1\nx: jmp x", "write": true}));
    assert_eq!((a["bytes"].as_u64(), a["labels"]["x"].as_u64()), (Some(5), Some(0x1C02)));
    assert_eq!(ask(&mut s, "peek", json!({"address": 0x1C00, "length": 5}))["hex"], "A9014C021C");
    let f = ask(&mut s, "search", json!({"hex": "A9014C021C"}));
    assert_eq!(f["addresses"], json!([0x1C00]));
}


#[test]
fn included_programs() {
    let folder = concat!(env!("CARGO_MANIFEST_DIR"), "/../resources/programs");
    let mut seen = vec![];
    for f in std::fs::read_dir(folder).unwrap().map(|f| f.unwrap().path()).filter(|f| f.is_file()) {
        let name = f.file_name().unwrap().to_string_lossy().into_owned();
        for standard in ["pal", "ntsc"] {
            let mut s = session();
            s.command("set_machine", &json!({"standard": standard})).unwrap();
            let r = s.command("open", &json!({"path": f})).unwrap();
            assert_eq!(r["memory"], if name == "Ripples.asm" { "24K" } else { "unexpanded" }, "{name}");
            let (mut loud, mut pictures) = (false, std::collections::HashSet::new());
            for i in 0..500 {
                if name == "Lamplighter.asm" {
                    s.command("keys", &json!({"keys": if i % 100 == 99 { vec!["fire"] } else { vec!["left"; (i > 105) as usize].iter().map(|_| "joy left").collect() }})).unwrap();
                }
                let end = s.vic.bus.now + 20000;
                while s.vic.bus.now < end {
                    s.run(end - s.vic.bus.now);
                }
                loud |= s.vic.bus.sound.peaks.iter().any(|p| *p > 0.02);
                if i % 20 == 0 {
                    pictures.insert(s.vic.bus.video.frame.clone());
                }
            }
            assert!(loud && pictures.len() > 8, "{name} in {standard}: {loud}, {} pictures", pictures.len());
        }
        seen.push(name);
    }
    seen.sort();
    assert_eq!(seen, ["Lamplighter.asm", "Quilt.bas", "Ripples.asm", "Skyline.asm"]);
}
