//! What plugs in: cartridges, memory, joysticks, and the whole 1541, with a ROM of our own; and what comes out.

use vic_core::asm;
use vic_core::disc::{Disc, Kind};
use vic_core::expr::Scope;
use vic_core::session::Session;
use serde_json::{json, Value};

fn session() -> Session {
    let mut s = Session::new(include_bytes!("../../resources/roms/vic.rom")).unwrap();
    run(&mut s, 3.0);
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
fn file(name: &str, d: &[u8]) -> String {
    let dir = std::env::temp_dir().join(format!("macvic-hardware-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let p = dir.join(name);
    std::fs::write(&p, d).unwrap();
    p.to_string_lossy().into_owned()
}
struct Nothing;
impl Scope for Nothing {
    fn name(&self, _: &str) -> Option<i64> {
        None
    }
    fn read(&self, _: u32, _: u32) -> u32 {
        0
    }
}
fn code(source: &str, at: u16) -> Vec<u8> {
    let p = asm::assemble(source, at, &Nothing).unwrap_or_else(|e| panic!("{e}"));
    let end = p.lines.iter().map(|l| l.address as usize + l.bytes.len()).max().unwrap();
    let mut b = vec![0; end - at as usize];
    for l in &p.lines {
        b[l.address as usize - at as usize..][..l.bytes.len()].copy_from_slice(&l.bytes);
    }
    b
}

/// A CRT file: its kind, and chips (bank, where, what's in them).
fn crt(kind: u16, chips: &[(u16, u16, Vec<u8>)]) -> Vec<u8> {
    let mut d = b"VIC20 CARTRIDGE \0\0\0\x40\x02\0".to_vec();
    d.extend(kind.to_be_bytes());
    d.resize(0x20, 0);
    d.extend(b"TEST");
    d.resize(0x40, 0);
    for (bank, at, b) in chips {
        d.extend(b"CHIP");
        d.extend((b.len() as u32 + 16).to_be_bytes());
        d.extend([0, 0]);
        d.extend(bank.to_be_bytes());
        d.extend(at.to_be_bytes());
        d.extend((b.len() as u16).to_be_bytes());
        d.extend(b);
    }
    d
}
/// 8K that starts itself.
fn starts(source: &str, size: usize) -> Vec<u8> {
    let mut b = code(&format!(" .org $A000\n .word start, start\n .byte $41,$30,$C3,$C2,$CD\nstart: sei\n{source}\nhere: jmp here"), 0xA000);
    b.resize(size, 0);
    b
}

#[test]
fn cartridges_start_as_files_and_as_sets() {
    let look = " lda $6000\n sta $1000\n lda $7FFF\n sta $1001\n lda $BFFF\n sta $1002\n sta $6000\n lda $6000\n sta $1003";
    let (mut high, mut low) = (starts(look, 0x2000), vec![0; 0x2000]);
    (high[0x1FFF], low[0], low[0x1FFF]) = (3, 1, 2);
    let with = |a: u16, d: &[u8]| [&a.to_le_bytes()[..], d].concat();
    let whole = [file("whole.crt", &crt(0, &[(0, 0x6000, low.clone()), (0, 0xA000, high.clone())])), file("Pair-6000.bin", &low), file("Other.a0", &with(0xA000, &high)), file("Third [a000].prg", &with(0xA000, &high))];
    file("Pair-a000.bin", &high);
    file("Other.60", &with(0x6000, &low));
    file("Third [6000].prg", &with(0x6000, &low));
    for p in whole {
        let mut s = session();
        let a = ask(&mut s, "open", json!({"path": p}));
        assert_eq!(a["kind"], "cartridge", "{a}");
        run(&mut s, 0.5);
        assert_eq!(s.vic.bus.ram[0x1000..0x1004], [1, 2, 3, 1], "{p}: {a}");
        // It comes back with a state.
        let state = s.vic.save_state();
        s.vic.load_state(&state).unwrap();
        run(&mut s, 0.1);
        assert_eq!(ask(&mut s, "machine", json!({}))["cartridge"].is_object(), true);
        ask(&mut s, "cartridge", json!({"do": "eject"}));
        run(&mut s, 3.0);
        assert!(ask(&mut s, "screen_text", json!({}))["text"].as_str().unwrap().contains("READY."));
    }
    // One part, with no name to go by but what starts it; and in a ZIP, with the other.
    let mut s = session();
    let lone = file("lone.bin", &high);
    ask(&mut s, "open", json!({"path": lone}));
    run(&mut s, 0.5);
    assert_eq!(s.vic.bus.ram[0x1002], 3);
    let zip = file("set.zip", b"");
    std::fs::remove_file(&zip).unwrap();
    assert!(std::process::Command::new("zip").args(["-qj", &zip, &file("Pair-6000.bin", &low), &file("Pair-a000.bin", &high)]).status().unwrap().success());
    ask(&mut s, "open", json!({"path": zip}));
    run(&mut s, 0.5);
    assert_eq!(s.vic.bus.ram[0x1000..0x1003], [1, 2, 3]);
}

#[test]
fn memory_goes_where_its_block_is() {
    let mut s = session();
    for (blocks, there) in [(json!([]), [false; 5]), (json!([0]), [true, false, false, false, false]), (json!([1, 5]), [false, true, false, false, true]), (json!([0, 1, 2, 3, 5]), [true; 5])] {
        ask(&mut s, "set_machine", json!({"memory": blocks}));
        run(&mut s, 3.0);
        for (at, is) in [0xFFFusize, 0x2000, 0x5FFF, 0x6000, 0xBFFF].into_iter().zip(there) {
            // (Through the processor: a program that writes it and reads it back, after reading something else.)
            let p = code(&format!(" lda #$42\n sta ${at:X}\n lda $1000\n lda ${at:X}\n sta $1D00\n lda #1\n sta $1D01\n rts"), 0x1C00);
            s.vic.bus.ram[0x1C00..0x1C00 + p.len()].copy_from_slice(&p);
            s.vic.bus.ram[0x1D01] = 0;
            ask(&mut s, "type", json!({"text": "sys7168\n"}));
            run(&mut s, 1.0);
            assert_eq!((s.vic.bus.ram[0x1D00] == 0x42, s.vic.bus.ram[0x1D01]), (is, 1), "{at:X} with {blocks}");
        }
    }
}

#[test]
fn banked_cartridges_switch() {
    // Final Expansion 3: its bank is in $9C02, with a mode that lets that choose. It starts with the first bank of its flash at $A000.
    // (Its registers answer once something's been written to block 5, until something's read there: so not to code in it.)
    let look = " ldx #end-copy\nmove: lda copy,x\n sta $1100,x\n dex\n bpl move\n jmp $1100\ncopy: sta $A000\n ldx #2\neach: sta $A000\n txa\n ora #$40\n sta $9C02\n lda $BFFF\n sta $1000,x\n dex\n bpl each\nstay: bmi stay\nend:";
    let mut flash = vec![0xFF; 0x8_0000];
    let b = starts(look, 0x2000);
    // (Block 5 is the last quarter of each 32K bank.)
    for bank in 0..16 {
        flash[bank * 0x8000 + 0x6000..][..0x2000].copy_from_slice(&b);
        flash[bank * 0x8000 + 0x7FFF] = 0x40 + bank as u8;
    }
    let mut s = session();
    let a = ask(&mut s, "open", json!({"path": file("fe3.bin", &flash)}));
    run(&mut s, 0.5);
    println!("{a} {:02X?}", &s.vic.bus.ram[0x1000..0x1003]);
    assert_eq!(s.vic.bus.ram[0x1000..0x1003], [0x40, 0x41, 0x42], "{a}");
}

#[test]
fn sounds_as_it_should() {
    // A square at the frequency the manual gives, near enough, and only when it's on.
    let mut s = session();
    let measure = |s: &mut Session, r: u16, v: u8, seconds: f64| {
        for (a, v) in [(0x900A, 0), (0x900B, 0), (0x900C, 0), (0x900D, 0), (0x900E, 15), (r, v)] {
            ask(s, "poke", json!({"address": a, "value": v}));
        }
        run(s, 0.2);
        s.vic.bus.sound.output.clear();
        run(s, seconds);
        let o = s.vic.bus.sound.output.clone();
        let n = o.windows(2).filter(|w| w[0] <= 0 && w[1] > 0).count() as f64 / (o.len() as f64 / 44100.0);
        (n, o.iter().map(|v| v.unsigned_abs() as u32).max().unwrap())
    };
    let hz = s.vic.bus.hz() as f64;
    for (r, by) in [(0x900Au16, 256.0), (0x900B, 128.0), (0x900C, 64.0)] {
        let (n, loud) = measure(&mut s, r, 0x80 | 100, 1.0);
        let wanted = hz / by / (127.0 - 100.0);
        println!("{r:X}: {n} Hz, {wanted}, {loud}");
        assert!((n - wanted).abs() < wanted * 0.01 + 1.5 && loud > 2000, "{r:X}: {n} not {wanted}, {loud}");
    }
    assert!(measure(&mut s, 0x900D, 0x80 | 100, 0.5).1 > 2000);
    assert!(measure(&mut s, 0x900C, 100, 0.5).1 < 200);
}

#[test]
fn sees_the_keyboard_the_joystick_and_the_paddles() {
    let mut s = session();
    let p = code("loop: sei\n lda #$7F\n sta $9122\n sta $9120\n lda $9120\n and #$80\n sta $1D00\n lda $9111\n and #$3C\n sta $1D01\n lda $9008\n sta $1D02\n lda $9009\n sta $1D03\n jmp loop", 0x1C00);
    s.vic.bus.ram[0x1C00..0x1C00 + p.len()].copy_from_slice(&p);
    ask(&mut s, "type", json!({"text": "sys7168\n"}));
    run(&mut s, 1.0);
    let mut keys = vic_core::keys::NO_KEYS;
    assert_eq!(s.vic.bus.ram[0x1D00..0x1D04], [0x80, 0x3C, 0xFF, 0xFF]);
    for (bit, right, rest) in [(0, 0x80, 0x38), (1, 0x80, 0x34), (2, 0x80, 0x2C), (3, 0, 0x3C), (4, 0x80, 0x1C)] {
        (keys[8], keys[12], keys[13]) = (1 << bit, 10, 200);
        s.input(keys);
        run(&mut s, 0.1);
        assert_eq!(s.vic.bus.ram[0x1D00..0x1D04], [right, rest, 10, 200], "bit {bit}");
    }
}

/// A ROM for a 1541 that isn't Commodore's: it reads the first sector of track 18, writes another in its
/// place, moves in a track, and then lets the Vic's clock line work its data line.
const FIRMWARE: &str = "
        .org $C000
start:  sei
        ldx #$FF
        txs
        lda #$6F
        sta $1C02
        lda #$1A
        sta $1802
        lda #$EE
        sta $1C0C
        lda #$4C                ; the motor and the light, the density for the middle, and the head where it is
        sta $1C00
        jsr header
        ldx #0
        jsr sync
one:    bvc one
        clv
        lda $1C01
        sta $0400,x
        inx
        bne one
two:    bvc two
        clv
        lda $1C01
        sta $0500,x
        inx
        cpx #69
        bne two
        jsr header              ; round to it again, to write
        ldx #9
gap:    bvc gap
        clv
        dex
        bne gap
        lda #$FF
        sta $1C03
        lda #$CE
        sta $1C0C
        lda #$FF
        sta $1C01
        ldx #5
        clv
marks:  bvc marks
        clv
        dex
        bne marks
out1:   lda data,x
        sta $1C01
w1:     bvc w1
        clv
        inx
        bne out1
out2:   lda data+256,x
        sta $1C01
w2:     bvc w2
        clv
        inx
        cpx #69
        bne out2
w3:     bvc w3
        lda #$EE
        sta $1C0C
        lda #0
        sta $1C03
        ldx $1C00               ; two half steps in
        inx
        jsr step
        inx
        jsr step
        lda #0
        jsr sync
        jsr header
        sty $0201
        inc $0200
listen: lda $1800
        and #4
        lsr
        sta $1800
        jmp listen

step:   stx $02
        lda $1C00
        eor $02
        and #3
        eor $1C00
        sta $1C00
        ldy #20
        ldx #0
wait:   dex
        bne wait
        dey
        bne wait
        ldx $02
        rts

; Past a sync mark. The byte that follows is on its way.
sync:   bit $1C00
        bmi sync
        lda $1C01
        clv
        rts
; To sector 0's header, by its first five bytes, on whatever track.
header: jsr sync
        ldy #0
same:   bvc same
        clv
        lda $1C01
        sta $0300,y
        iny
        cpy #10
        bne same
        lda $0300
        cmp #$52                ; the start of a header, and not of a block
        bne header
        lda $0302               ; the end of the checksum and the sector: 0 0
        and #$0F
        cmp #%0101
        bne header
        lda $0303
        and #$FC
        cmp #%00101000
        bne header
        rts
";

#[test]
fn a_whole_1541_reads_writes_and_steps() {
    let content: Vec<u8> = (0..256).map(|i| (i * 7) as u8 ^ 0x33).collect();
    let mut disc = Disc::blank(Kind::D64, "test", "ab");
    // The block to write, as it'll be on the disc: taken from another one.
    let mut other = disc.clone();
    other.put(18, 0, &content);
    let find = |d: &Disc| {
        let (t, _) = d.gcr(34);
        let at = (0..t.len()).filter(|i| t[*i] != 0xFF && *i >= 5 && t[i - 5..*i].iter().all(|b| *b == 0xFF)).nth(1).unwrap();
        t[at..at + 325].to_vec()
    };
    let (was, wanted) = (find(&disc), find(&other));
    let mut rom = code(&format!("{FIRMWARE}\n .org $D000\ndata: .byte {}", wanted.iter().map(|b| b.to_string()).collect::<Vec<_>>().join(",")), 0xC000);
    rom.resize(0x4000, 0xFF);
    rom[0x3FFC..0x3FFE].copy_from_slice(&[0, 0xC0]);
    let rom = file("ours.rom", &rom);

    let mut s = session();
    ask(&mut s, "set_machine", json!({"roms": [rom], "trueDrive": true}));
    disc.put(17, 0, &content);
    let path = file("real.d64", &disc.save());
    ask(&mut s, "open", json!({"path": path, "start": false}));
    run(&mut s, 5.0);
    let d = s.vic.bus.drives[0].real.as_ref().expect("a whole drive");
    assert_eq!(d.board.ram[0x200], 1, "it’s been through it all: pc {:04X}, half track {}", d.cpu.pc, d.board.half);
    let read: Vec<u8> = [&d.board.ram[0x400..0x500], &d.board.ram[0x500..0x545]].concat();
    assert!(read == was, "it read {:02X?}, and not {:02X?}", &read[..20], &was[..20]);
    assert_eq!((d.board.half, d.track()), (36, 19.0));
    assert!(d.motor() && d.led());
    let now = s.vic.bus.drives[0].disc.as_ref().unwrap();
    assert!(now.sector(18, 0) == Some(&content[..]), "{:02X?}", &now.sector(18, 0).map(|x| &x[..16]));
    assert!(now.sector(18, 1) == disc.sector(18, 1) && now.sector(17, 0) == Some(&content[..]));

    // The serial bus, there and back (once the drive’s been through all that again, as the Vic’s restarted); and all of it in a state.
    let state = s.vic.save_state();
    for _ in 0..2 {
        s.vic.load_state(&state).unwrap();
        ask(&mut s, "set_listing", json!({"run": true, "text": "5 for i=1 to 3000:next\n10 poke 37164,222:for i=1 to 9:next:a=peek(37151) and 2\n20 poke 37164,220:for i=1 to 9:next:b=peek(37151) and 2\n30 poke 7168,1+a+b*4"}));
        run(&mut s, 8.0);
        assert_eq!(s.vic.bus.ram[0x1C00], 1 + 8);
    }
}
