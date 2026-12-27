//! The KERNAL that comes with MacVic does what the Programmer's Reference Guide says one does: every call in its
//! table, the screen editor, and what BASIC gets from both.

use serde_json::{Value, json};
use std::sync::Arc;
use vic_core::disc::{Disc, Kind};
use vic_core::session::{Session, lone_command};

fn session() -> Session {
    let mut s = Session::new(include_bytes!("../../resources/roms/vic.rom")).unwrap();
    run(&mut s, 2.0);
    s
}
fn run(s: &mut Session, seconds: f64) {
    let end = s.vic.bus.now + (seconds * s.vic.bus.hz() as f64) as u64;
    while s.vic.bus.now < end {
        s.run(end - s.vic.bus.now);
    }
}
fn ask(s: &mut Session, n: &str, a: Value) -> Value {
    s.command(n, &a).unwrap_or_else(|e| panic!("{n} {a}: {e}"))
}
fn screen(s: &mut Session) -> String {
    ask(s, "screen_text", json!({}))["text"].as_str().unwrap().to_string()
}
fn typed(s: &mut Session, t: &str, seconds: f64) -> String {
    ask(s, "type", json!({"text": t}));
    while s.vic.bus.is_typing() {
        run(s, 0.1);
    }
    run(s, seconds);
    screen(s)
}

/// What a call leaves: A, X, Y and carry.
#[derive(Debug, PartialEq, Clone, Copy)]
struct Back(u8, u8, u8, bool);
/// Calls the ROM as a program would.
fn call(s: &mut Session, at: u16, a: u8, x: u8, y: u8, carry: bool) -> Back {
    const HOME: u16 = 0x02FE;
    let v = &mut s.vic;
    for (i, b) in (HOME - 1).to_be_bytes().into_iter().enumerate() {
        v.bus.ram[0x100 + v.cpu.s as usize - i] = b;
    }
    v.cpu.s -= 2;
    (v.cpu.a, v.cpu.x, v.cpu.y, v.cpu.pc) = (a, x, y, at);
    v.cpu.p = v.cpu.p & !0x0D | carry as u8;
    v.cpu.next = Default::default();
    let until = v.bus.now + 200_000_000;
    while v.cpu.pc != HOME {
        v.step();
        assert!(v.bus.now < until && !v.cpu.jammed, "${at:X} never came back from {:X}", v.cpu.pc);
    }
    Back(v.cpu.a, v.cpu.x, v.cpu.y, v.cpu.p & 1 != 0)
}
fn put(s: &mut Session, at: usize, d: &[u8]) {
    s.vic.bus.ram[at..at + d.len()].copy_from_slice(d);
}
fn print(s: &mut Session, d: &[u8]) {
    for b in d {
        // (It keeps every register.)
        assert_eq!(call(s, 0xFFD2, *b, 11, 22, true), Back(*b, 11, 22, false));
    }
}
/// SETNAM and SETLFS.
fn file(s: &mut Session, name: &str, n: u8, device: u8, second: u8) {
    put(s, 0x1D00, name.as_bytes());
    call(s, 0xFFBD, name.len() as u8, 0x00, 0x1D, false);
    call(s, 0xFFBA, n, device, second, false);
}
fn disc(s: &mut Session) {
    s.vic.insert_disc(0, Some(Arc::new(Disc::blank(Kind::D64, "work", "20"))));
}

const TABLE: [(u16, &str); 39] = [
    (0xFF8A, "RESTOR"), (0xFF8D, "VECTOR"), (0xFF90, "SETMSG"), (0xFF93, "SECOND"), (0xFF96, "TKSA"), (0xFF99, "MEMTOP"), (0xFF9C, "MEMBOT"), (0xFF9F, "SCNKEY"), (0xFFA2, "SETTMO"), (0xFFA5, "ACPTR"),
    (0xFFA8, "CIOUT"), (0xFFAB, "UNTLK"), (0xFFAE, "UNLSN"), (0xFFB1, "LISTEN"), (0xFFB4, "TALK"), (0xFFB7, "READST"), (0xFFBA, "SETLFS"), (0xFFBD, "SETNAM"), (0xFFC0, "OPEN"), (0xFFC3, "CLOSE"),
    (0xFFC6, "CHKIN"), (0xFFC9, "CHKOUT"), (0xFFCC, "CLRCHN"), (0xFFCF, "CHRIN"), (0xFFD2, "CHROUT"), (0xFFD5, "LOAD"), (0xFFD8, "SAVE"), (0xFFDB, "SETTIM"), (0xFFDE, "RDTIM"), (0xFFE1, "STOP"),
    (0xFFE4, "GETIN"), (0xFFE7, "CLALL"), (0xFFEA, "UDTIM"), (0xFFED, "SCREEN"), (0xFFF0, "PLOT"), (0xFFF3, "IOBASE"), (0xFFFA, "NMI"), (0xFFFC, "RESET"), (0xFFFE, "IRQ"),
];

#[test]
fn has_every_call_and_place() {
    let s = session();
    let word = |a: u16| u16::from_le_bytes([s.vic.bus.peek(a), s.vic.bus.peek(a + 1)]);
    for (a, n) in TABLE {
        if a < 0xFFFA {
            assert!(matches!(s.vic.bus.peek(a), 0x4C | 0x6C), "{n}");
        } else {
            assert!(word(a) >= 0xE000, "{n}");
        }
    }
    // Where the vectors go, as the memory map gives them, for programs that jump there themselves.
    let wanted = [0xEABF, 0xFED2, 0xFEAD, 0xF40A, 0xF34A, 0xF2C7, 0xF309, 0xF3F3, 0xF20E, 0xF27A, 0xF770, 0xF1F5, 0xF3EF, 0xFED2, 0xF549, 0xF685];
    for (i, w) in wanted.into_iter().enumerate() {
        assert_eq!(word(0x314 + 2 * i as u16), w);
    }
    assert_eq!((word(0xC000), word(0xFFFC), word(0xFFFA), word(0xFFFE)), (0xE378, 0xFD22, 0xFEA9, 0xFF72));
}

#[test]
fn memory_time_and_small_things() {
    let mut s = session();
    assert_eq!(call(&mut s, 0xFFED, 0, 0, 0, false), Back(0, 22, 23, false));
    let b = call(&mut s, 0xFFF3, 0, 0, 0, false);
    assert_eq!((b.1, b.2), (0x10, 0x91));
    let ends = |s: &mut Session| [0xFF9C, 0xFF99].map(|a| { let b = call(s, a, 0, 0, 0, true); u16::from_le_bytes([b.1, b.2]) });
    assert_eq!(ends(&mut s), [0x1000, 0x1E00]);
    call(&mut s, 0xFF9C, 0, 0x34, 0x12, false);
    call(&mut s, 0xFF99, 0, 0x78, 0x1C, false);
    assert_eq!(ends(&mut s), [0x1234, 0x1C78]);
    // The clock: set, read, and moved on; and back to nothing at the end of a day.
    call(&mut s, 0xFFDB, 3, 2, 1, false);
    let b = call(&mut s, 0xFFDE, 0, 0, 0, false);
    assert_eq!((b.0, b.1, b.2), (3, 2, 1));
    s.vic.cpu.p |= 4;
    put(&mut s, 0xA0, &[0x4F, 0x19, 0xFF]);
    call(&mut s, 0xFFEA, 0, 0, 0, false);
    assert_eq!(s.vic.bus.ram[0xA0..0xA3], [0; 3]);
    s.vic.cpu.p &= !4;
    call(&mut s, 0xFFDB, 0, 0, 0, false);
    run(&mut s, 10.0);
    let b = call(&mut s, 0xFFDE, 0, 0, 0, false);
    assert!((b.1 as u32 * 256 + b.0 as u32).abs_diff(600) <= 2, "{b:?}");
    // The vectors, out and in, and put back.
    call(&mut s, 0xFF8D, 0, 0x00, 0x1C, true);
    assert_eq!(s.vic.bus.ram[0x1C00..0x1C20], s.vic.bus.ram[0x314..0x334]);
    s.vic.bus.ram[0x1C18] = 0x77;
    call(&mut s, 0xFF8D, 0, 0x00, 0x1C, false);
    assert_eq!(s.vic.bus.ram[0x32C], 0x77);
    call(&mut s, 0xFF8A, 0, 0, 0, false);
    assert_eq!(s.vic.bus.ram[0x32C], 0xEF);
    call(&mut s, 0xFF90, 0xC0, 0, 0, false);
    call(&mut s, 0xFFA2, 0x12, 0, 0, false);
    assert_eq!((s.vic.bus.ram[0x9D], s.vic.bus.ram[0x285]), (0xC0, 0x12));
    s.vic.bus.ram[0x90] = 0x40;
    assert_eq!(call(&mut s, 0xFFB7, 0, 0, 0, false).0, 0x40);
    // STOP, and GETIN with keys and without.
    assert_eq!((call(&mut s, 0xFFE1, 0, 0, 0, false).0, s.vic.cpu.p & 2), (0xFF, 0));
    s.vic.bus.set_keys({ let mut k = vic_core::keys::NO_KEYS; k[3] = 1; k });
    run(&mut s, 0.1);
    call(&mut s, 0xFFE1, 0, 0, 0, false);
    assert_ne!(s.vic.cpu.p & 2, 0);
    s.vic.bus.set_keys(vic_core::keys::NO_KEYS);
    run(&mut s, 0.1);
    s.vic.cpu.p |= 4;
    s.vic.bus.ram[0xC6] = 0;
    assert_eq!(call(&mut s, 0xFFE4, 0, 0, 0, false), Back(0, 0, 0, false));
    put(&mut s, 0x277, b"HI");
    s.vic.bus.ram[0xC6] = 2;
    assert_eq!([call(&mut s, 0xFFE4, 0, 0, 0, false).0, call(&mut s, 0xFFE4, 0, 0, 0, false).0], *b"HI");
}

#[test]
fn files_on_a_disc() {
    let mut s = session();
    disc(&mut s);
    // Written, and read back until it says that's all.
    file(&mut s, "THING,S,W", 5, 8, 5);
    assert!(!call(&mut s, 0xFFC0, 0, 0, 0, false).3);
    assert!(!call(&mut s, 0xFFC9, 0, 5, 0, false).3);
    print(&mut s, b"HELLO\rTHERE");
    call(&mut s, 0xFFCC, 0, 0, 0, false);
    assert!(!call(&mut s, 0xFFC3, 5, 0, 0, false).3);
    file(&mut s, "THING,S,R", 6, 8, 6);
    call(&mut s, 0xFFC0, 0, 0, 0, false);
    assert!(!call(&mut s, 0xFFC6, 0, 6, 0, false).3);
    let mut got = vec![];
    while call(&mut s, 0xFFB7, 0, 0, 0, false).0 == 0 {
        got.push(call(&mut s, 0xFFCF, 0, 0, 0, false).0);
        assert!(got.len() < 20);
    }
    assert_eq!(got, b"HELLO\rTHERE");
    call(&mut s, 0xFFE7, 0, 0, 0, false);
    assert_eq!((s.vic.bus.ram[0x98], s.vic.bus.ram[0x99], s.vic.bus.ram[0x9A]), (0, 0, 3));

    // SAVE, LOAD somewhere else, and compare.
    let d: Vec<u8> = (0..600).map(|i| (i * 7) as u8).collect();
    put(&mut s, 0x1400, &d);
    put(&mut s, 0xFB, &[0x00, 0x14]);
    file(&mut s, "BYTES", 1, 8, 1);
    assert!(!call(&mut s, 0xFFD8, 0xFB, 0x58, 0x16, false).3);
    file(&mut s, "BYTES", 1, 8, 0);
    let b = call(&mut s, 0xFFD5, 0, 0x00, 0x18, false);
    assert_eq!((b.1, b.2, b.3), (0x58, 0x1A, false));
    assert!(s.vic.bus.ram[0x1800..0x1A58] == d);
    file(&mut s, "BYTES", 1, 8, 1);
    let b = call(&mut s, 0xFFD5, 1, 0, 0, false);
    assert_eq!((b.1, b.2, b.3, s.vic.bus.ram[0x90] & 0x10), (0x58, 0x16, false, 0));
    s.vic.bus.ram[0x1500] ^= 1;
    call(&mut s, 0xFFD5, 1, 0, 0, false);
    assert_eq!(s.vic.bus.ram[0x90] & 0x10, 0x10);

    // The bus by itself: the drive's own account of how things are.
    call(&mut s, 0xFFB4, 8, 0, 0, false);
    call(&mut s, 0xFF96, 0x6F, 0, 0, false);
    let mut said = String::new();
    s.vic.bus.ram[0x90] = 0;
    while s.vic.bus.ram[0x90] == 0 {
        said.push(call(&mut s, 0xFFA5, 0, 0, 0, false).0 as char);
    }
    call(&mut s, 0xFFAB, 0, 0, 0, false);
    assert!(said.starts_with("00"), "{said}");
    call(&mut s, 0xFFB1, 8, 0, 0, false);
    call(&mut s, 0xFF93, 0x6F, 0, 0, false);
    for b in b"S0:BYTES" {
        call(&mut s, 0xFFA8, *b, 0, 0, false);
    }
    call(&mut s, 0xFFAE, 0, 0, 0, false);
    run(&mut s, 1.0);
    file(&mut s, "BYTES", 1, 8, 1);
    assert_eq!(call(&mut s, 0xFFD5, 0, 0, 0, false), Back(4, s.vic.cpu.x, s.vic.cpu.y, true));
}

#[test]
fn says_what_went_wrong() {
    let mut s = session();
    let open = |s: &mut Session, n, d| {
        file(s, "", n, d, 0);
        call(s, 0xFFC0, 0, 0, 0, false)
    };
    let wrong = |b: Back| if b.3 { b.0 } else { 0 };
    assert_eq!(wrong(open(&mut s, 0, 3)), 6);
    assert_eq!(wrong(open(&mut s, 9, 2)), 5);
    for i in 1..=10 {
        assert_eq!(wrong(open(&mut s, i, (i & 1) * 3)), 0);
    }
    assert_eq!(wrong(open(&mut s, 11, 3)), 1);
    assert_eq!(wrong(open(&mut s, 3, 3)), 2);
    assert_eq!(wrong(call(&mut s, 0xFFC6, 0, 40, 0, false)), 3);
    assert_eq!(wrong(call(&mut s, 0xFFC9, 0, 2, 0, false)), 7);
    call(&mut s, 0xFFE7, 0, 0, 0, false);
    let load = |s: &mut Session, name: &str, d| {
        file(s, name, 1, d, 1);
        wrong(call(s, 0xFFD5, 0, 0, 0, false))
    };
    assert_eq!((load(&mut s, "X", 0), load(&mut s, "X", 3), load(&mut s, "", 8), load(&mut s, "X", 5)), (9, 9, 8, 5));
    // With everything to be said out loud.
    call(&mut s, 0xFF90, 0xC0, 0, 0, false);
    load(&mut s, "X", 3);
    assert!(screen(&mut s).contains("I/O ERROR #9"), "{}", screen(&mut s));
}

#[test]
fn the_screen_editor() {
    let mut s = session();
    let at = |s: &mut Session| { let b = call(s, 0xFFF0, 0, 0, 0, true); (b.1, b.2) };
    print(&mut s, b"\x93");
    assert_eq!((screen(&mut s).trim(), at(&mut s)), ("", (0, 0)));
    // Moving about, and PLOT.
    print(&mut s, b"ONE\x11\x1D\x1DTWO\x91\x9D\x9DUP");
    assert_eq!(screen(&mut s).trim_end(), "ONE   UP\n     TWO");
    call(&mut s, 0xFFF0, 0, 10, 5, false);
    assert_eq!(at(&mut s), (10, 5));
    print(&mut s, b"\x1CR\x12E\x92\x13\x14");
    let (row, b) = (0x1E00 + 10 * 22 + 5, &s.vic.bus);
    assert_eq!((b.ram[row], b.ram[row + 1], b.colour[0x200 + 225] & 15, b.ram[0xC7]), (18, 0x85, 2, 0));
    // DEL and INST. After INST, controls are only shown; and after a quote, but not DEL.
    print(&mut s, b"\x1F\x93ABCDE\x9D\x9D\x14X\x9D\x94Y\x0D\"\x11\x14\x12\"\x11\x0D");
    assert_eq!(screen(&mut s).lines().next(), Some("ABYXE"));
    assert_eq!(s.vic.bus.ram[0x1E00 + 22..0x1E00 + 25], [0x22, 0x92, 0x22]);
    // A line of up to 88 is one line, and makes room for itself.
    print(&mut s, b"\x93\x0D\x0DBELOW\x13");
    print(&mut s, &[b'A'; 30]);
    assert_eq!((at(&mut s), screen(&mut s).lines().nth(3)), ((1, 30), Some("BELOW")));
    print(&mut s, &[b'B'; 58]);
    assert_eq!((at(&mut s), screen(&mut s).lines().nth(5)), ((4, 0), Some("BELOW")));
    print(&mut s, b"C");
    assert_eq!(at(&mut s), (4, 1));
    // Off the bottom, long lines go up whole.
    print(&mut s, b"\x93");
    print(&mut s, &[b'A'; 30]);
    for i in 0..22 {
        print(&mut s, format!("\r{i}").as_bytes());
    }
    assert_eq!((screen(&mut s).lines().next(), at(&mut s)), (Some("0"), (21, 2)));
    // The other letters, and not if they're kept from it.
    print(&mut s, b"\x0E");
    assert_eq!(s.vic.bus.video.regs[5], 0xF2);
    print(&mut s, b"\x8E");
    assert_eq!(s.vic.bus.video.regs[5], 0xF0);
    // CHRIN from the screen: a whole line, and then a RETURN.
    print(&mut s, b"\x93FROM HERE\xC1\xA6\x0D\x13");
    file(&mut s, "", 1, 3, 0);
    call(&mut s, 0xFFC0, 0, 0, 0, false);
    call(&mut s, 0xFFC6, 0, 1, 0, false);
    let line: Vec<u8> = (0..23).map(|_| call(&mut s, 0xFFCF, 0, 0, 0, false).0).collect();
    assert_eq!(line, b"FROM HERE\xC1\xA6           \x0D");
}

#[test]
fn types_and_edits() {
    let mut s = session();
    // Every character that has a key comes back as itself.
    let all = "abcdefghijklmnopqrstuvwxyz0123456789+-£*/=:;,.@!#$%&'()<>?[]";
    let t = typed(&mut s, &format!("\n?\"{}\"\n?\"{}\"\n", &all[..37], &all[37..]), 0.5);
    let whole = t.replace('\n', "").to_lowercase();
    assert!(whole.matches(&all[..19]).count() == 2 && whole.matches(&all[38..]).count() == 2, "{t}");
    // Back up to a line, to change it.
    typed(&mut s, "10 print 11\n20 print 22\n", 0.2);
    for k in ["cursor up", "cursor up"] {
        press(&mut s, k);
    }
    typed(&mut s, "3\n", 0.2);
    assert!(typed(&mut s, "list\n", 0.5).contains("30 PRINT 11"));
    // Both ways of holding a key: the cursor's and space again and again, others only once until told.
    for (key, repeat, least, most) in [("space", 0, 5, 40), ("a", 0, 1, 1), ("a", 0x80, 5, 40), ("space", 0x40, 1, 1)] {
        s.vic.bus.ram[0x28A] = repeat;
        press(&mut s, "home");
        ask(&mut s, "keys", json!({"keys": [key]}));
        run(&mut s, 1.0);
        ask(&mut s, "keys", json!({"keys": []}));
        run(&mut s, 0.1);
        let n = s.vic.bus.ram[0xD3];
        assert!((least..=most).contains(&n), "{key} {repeat:X} {n}");
    }
    s.vic.bus.ram[0x28A] = 0;
    // The Commodore key and SHIFT: the other letters. CTRL and 3: red.
    ask(&mut s, "keys", json!({"keys": ["commodore", "shift"]}));
    run(&mut s, 0.1);
    ask(&mut s, "keys", json!({"keys": []}));
    run(&mut s, 0.1);
    assert_eq!(s.vic.bus.video.regs[5] & 15, 2);
    ask(&mut s, "keys", json!({"keys": ["control", "3"]}));
    run(&mut s, 0.1);
    ask(&mut s, "keys", json!({"keys": []}));
    run(&mut s, 0.1);
    assert_eq!(s.vic.bus.ram[0x286], 2);
    // STOP and RESTORE: everything as it was, but the program.
    press(&mut s, "clear");
    typed(&mut s, "new\n10 poke36879,8\n20 goto20\nrun\n", 0.5);
    let t = screen(&mut s);
    assert_eq!(s.vic.bus.video.regs[15], 8, "{t}");
    ask(&mut s, "keys", json!({"keys": ["run/stop", "restore"]}));
    run(&mut s, 0.1);
    ask(&mut s, "keys", json!({"keys": []}));
    run(&mut s, 0.5);
    assert_eq!((s.vic.bus.video.regs[15], s.vic.bus.ram[0x286]), (0x1B, 6));
    assert!(typed(&mut s, "list\n", 0.5).contains("20 GOTO20"));
    // INPUT takes what's typed after its question, wherever the line began.
    typed(&mut s, "new\n10 input\"who\";a$\n20 print\"[\"a$\"]\"\nrun\n", 0.5);
    let t = typed(&mut s, "vic\n", 0.5);
    assert!(t.contains("WHO? VIC\n[VIC]"), "{t}");
}
fn press(s: &mut Session, k: &str) {
    let keys = match k {
        "cursor up" => json!(["shift", "cursor down"]),
        "clear" => json!(["shift", "home"]),
        k => json!([k]),
    };
    ask(s, "keys", json!({"keys": keys}));
    run(s, 0.06);
    ask(s, "keys", json!({"keys": []}));
    run(s, 0.06);
}

/// SHIFT and STOP load the first program on a tape and run it.
#[test]
fn tape_there_and_back() {
    let mut s = session();
    let path = |n: &str| std::env::temp_dir().join(format!("macvic-kernal-{}-{n}", std::process::id())).to_string_lossy().into_owned();
    for (standard, memory) in [("pal", "unexpanded"), ("ntsc", "8K")] {
        ask(&mut s, "set_machine", json!({"standard": standard, "memory": memory}));
        run(&mut s, 2.0);
        typed(&mut s, "10 print\"off a tape\"\n", 0.2);
        ask(&mut s, "tape", json!({"do": "record"}));
        // SAVE that asks for the program's own address, and an end to the tape.
        typed(&mut s, "save\"mine\",1,3\n", 45.0);
        ask(&mut s, "tape", json!({"do": "finish", "path": path("a.tap")}));
        let t = lone_command("look", &json!({"path": path("a.tap")})).unwrap();
        assert_eq!((t["files"][0]["name"].as_str(), t["files"][0]["length"].as_u64()), (Some("MINE"), Some(20)), "{t}");
        ask(&mut s, "power_cycle", json!({}));
        run(&mut s, 2.0);
        ask(&mut s, "open", json!({"path": path("a.tap"), "start": false, "memory": memory}));
        run(&mut s, 2.0);
        ask(&mut s, "tape", json!({"do": "play"}));
        ask(&mut s, "keys", json!({"keys": ["shift", "run/stop"]}));
        run(&mut s, 0.1);
        ask(&mut s, "keys", json!({"keys": []}));
        run(&mut s, 30.0);
        let t = screen(&mut s);
        assert!(t.contains("FOUND MINE") && t.contains("\nOFF A TAPE"), "{standard}: {t}");
        // It's not there, and the tape's end says so.
        ask(&mut s, "tape", json!({"do": "rewind"}));
        ask(&mut s, "tape", json!({"do": "play"}));
        assert!(typed(&mut s, "load\"other\"\n", 60.0).contains("FILE NOT FOUND"), "{}", screen(&mut s));
    }
}

/// VERIFY, files of data on a tape, and the screen as a file.
#[test]
fn tape_data_and_the_screen() {
    let mut s = session();
    let play = |s: &mut Session| {
        ask(s, "tape", json!({"do": "rewind"}));
        ask(s, "tape", json!({"do": "play"}));
    };
    run(&mut s, 2.0);
    typed(&mut s, "10 open1,1,1,\"facts\":fori=1to60:print#1,i*i:next:print#1,\"end\":close1\n", 0.3);
    ask(&mut s, "tape", json!({"do": "record"}));
    typed(&mut s, "save\"it\"\n", 40.0);
    ask(&mut s, "tape", json!({"do": "finish"}));
    play(&mut s);
    let t = typed(&mut s, "verify\"it\"\n", 40.0);
    assert!(t.contains("VERIFYING\nOK"), "{t}");
    typed(&mut s, "20 rem\n", 0.2);
    play(&mut s);
    let t = typed(&mut s, "verify\"it\"\n", 40.0);
    assert!(t.replace('\n', "").contains("?VERIFY  ERROR"), "{t}");

    ask(&mut s, "tape", json!({"do": "record"}));
    typed(&mut s, "run\n", 60.0);
    ask(&mut s, "tape", json!({"do": "finish"}));
    typed(&mut s, "new\n10 open1,1,0,\"facts\":fori=1to60:input#1,a:t=t+a:next\n20 input#1,a$:printchr$(147)t;a$;st:close1\n", 0.5);
    play(&mut s);
    let t = typed(&mut s, "run\n", 60.0);
    assert!(t.contains(" 73810 END 64"), "{t}");

    typed(&mut s, "new\n10 printchr$(147)\"hello\":open3,3:printchr$(19);:input#3,a$:close3:print:print\"[\"a$\"]\"\n", 0.5);
    let t = typed(&mut s, "run\n", 1.0);
    assert!(t.contains("[HELLO"), "{t}");
}

/// A program for a PET that's nothing but BASIC works here as well.
#[test]
fn basic_adds_up() {
    let mut s = session();
    // (2 isn't found: a loop always goes round once.)
    ask(&mut s, "set_listing", json!({"run": true, "text": "10 dim p%(30):n=0:for i=2 to 100:for j=2 to sqr(i):if i/j=int(i/j) then 30\n20 next:p%(n)=i:n=n+1\n30 next i\n40 print n;p%(n-1);\n50 a$=\"\":for i=0 to 24 step 6:a$=a$+mid$(\"vicxxxxx20xx\",i/6+1,1):next:print left$(a$,3);len(a$)\n60 print usr(1)\n"}));
    run(&mut s, 12.0);
    let t = screen(&mut s);
    assert!(t.contains("24  97 VIC 5") && t.replace('\n', "").contains("?ILLEGAL QUANTITY  ERROR IN 60"), "{t}");
    // USR goes where 1 and 2 say.
    ask(&mut s, "set_listing", json!({"run": true, "text": "10 for i=0 to 6:read a:poke 7168+i,a:next:poke 1,0:poke 2,28:print usr(3)\n20 data 169,7,160,0,76,145,211\n"}));
    run(&mut s, 3.0);
    assert!(screen(&mut s).contains("1792"));
}
