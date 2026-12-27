//! What's inside the machine, for the debugger's windows and for agents: as JSON, and as the text on the screen.

use crate::cart::Cart;
use crate::disc::{self, Disc, KINDS};
use crate::machine::{Bus, Place, Vic};
use crate::tape::Tape;
use crate::video::{self, Video};
use crate::{basic, debug, keys, roms};
use serde_json::{json, Value};

pub fn registers(c: &Vic) -> Value {
    let z = &c.cpu;
    let flags: String = "NV-BDIZC".chars().enumerate().map(|(i, n)| if z.p & 0x80 >> i != 0 { n } else { '·' }).collect();
    json!({"pc": z.pc, "a": z.a, "x": z.x, "y": z.y, "sp": z.s, "p": z.p, "flags": flags, "jammed": z.jammed})
}

pub const COLOURS: [&str; 16] = ["Black", "White", "Red", "Cyan", "Purple", "Green", "Blue", "Yellow", "Orange", "Light orange", "Pink", "Light cyan", "Light purple", "Light green", "Light blue", "Light yellow"];

pub fn colour(n: u8) -> Value {
    let n = n as usize & 15;
    json!({"number": n, "name": COLOURS[n], "rgb": video::PALETTE[n].to_le_bytes()[..3].iter().fold(0u32, |v, b| v << 8 | *b as u32)})
}

const REGISTERS: [&str; 16] = ["Left edge", "Top edge", "Columns", "Rows and height", "Raster line", "Screen and characters", "Light pen X", "Light pen Y", "Paddle X", "Paddle Y", "Bass", "Alto", "Soprano", "Noise", "Volume and auxiliary", "Colours"];

/// Where the picture comes from, now, as the processor would find it.
pub struct Picture {
    pub screen: u16,
    pub colour: u16,
    pub characters: u16,
    pub columns: usize,
    pub rows: usize,
    /// Lines in a character: 8, or 16.
    pub height: usize,
    /// The characters are the ROM's.
    pub rom: bool,
}
impl Picture {
    pub fn mode(&self) -> &'static str {
        if self.height == 16 { "Tall characters" } else { "Characters" }
    }
}
pub fn picture(c: &Vic) -> Picture {
    let v = &c.bus.video;
    let r = &v.regs;
    let characters = Video::address((r[5] as u16 & 15) << 10);
    Picture {
        screen: Video::address(v.screen()), colour: 0x9400 | v.screen() & 0x200, characters, columns: (r[2] as usize & 0x7F).min(if v.ntsc { 31 } else { 32 }), rows: r[3] as usize >> 1 & 0x3F,
        height: if v.tall() { 16 } else { 8 }, rom: (0x8000..0x9000).contains(&characters),
    }
}
/// What the VIC-I would read, counting on from an address in its own way.
pub fn seen(b: &Bus, a: u16) -> u8 {
    match Video::address(a) {
        a @ (0..=0x3FF | 0x1000..=0x1FFF) => b.ram[a as usize],
        a @ 0x8000..=0x8FFF => b.roms.characters[a as usize & 0xFFF],
        _ => 0xFF,
    }
}

const VOICES: [&str; 4] = ["Bass", "Alto", "Soprano", "Noise"];

pub fn hardware(c: &Vic) -> Value {
    let b = &c.bus;
    let (v, p, s) = (&b.video, picture(c), &b.sound);
    let r = &v.regs;
    json!({
        "vic": {
            "model": if v.ntsc { "6560" } else { "6561" }, "registers": (0..16).map(|i| json!({"address": 0x9000 + i, "name": REGISTERS[i as usize], "value": v.peek(i)})).collect::<Vec<_>>(),
            "line": v.line, "cycle": v.cycle, "lines": v.lines(), "cyclesPerLine": v.cycles(), "raster": v.raster(), "row": v.row, "rowLine": v.row_line, "counter": v.pointer,
            "mode": p.mode(), "left": r[0] & 0x7F, "top": r[1], "interlace": r[0] & 0x80 != 0, "columns": p.columns, "rows": p.rows, "height": p.height,
            "screen": p.screen, "colourMemory": p.colour, "characters": p.characters, "charactersInROM": p.rom, "border": colour(r[15] & 7), "background": colour(r[15] >> 4), "auxiliary": colour(r[14] >> 4), "reversed": r[15] & 8 == 0,
            "lightPen": [v.peek(6), v.peek(7)], "paddles": [r[8], r[9]],
        },
        "sound": {
            "volume": s.volume,
            "voices": s.voices.iter().enumerate().map(|(i, x)| json!({"name": VOICES[i], "value": x.reg, "on": x.reg & 128 != 0, "frequency": x.reg & 127, "hertz": s.hertz(i)})).collect::<Vec<_>>(),
        },
        "via": b.via.iter().enumerate().map(|(i, x)| {
            let shift = ["off", "in, by timer 2", "in, every cycle", "in, by CB1", "out for ever, by timer 2", "out, by timer 2", "out, every cycle", "out, by CB1"][x.acr as usize >> 2 & 7];
            json!({"timer1": {"value": x.t1, "latch": x.latch1, "once": x.acr & 0x40 == 0, "onPB7": x.acr & 0x80 != 0}, "timer2": {"value": x.t2, "latch": x.latch2, "pulses": x.acr & 0x20 != 0},
                "shift": x.sr, "shifting": shift, "control": x.acr, "peripheral": x.pcr, "flags": x.ifr & 0x7F, "enabled": x.ier, "flagged": flags(x.ifr), "wanted": flags(x.ier), "interrupt": x.irq(),
                "portA": b.peek(0x911F + 16 * i as u16), "portB": b.peek(0x9110 + 16 * i as u16), "directionA": x.ddra, "directionB": x.ddrb, "ca2": x.ca2(), "cb2": x.cb2(), "interrupts": if i == 0 { "NMI" } else { "IRQ" }})
        }).collect::<Vec<_>>(),
        "memory": regions(b), "cartridge": b.cart.as_ref().map(cartridge),
        "keyboard": &b.keys[..8], "joystick": b.keys[8], "mutedChannels": s.muted,
        "tape": tape_deck(c),
        "drives": (0..2).map(|i| drive(c, i)).collect::<Vec<_>>(),
        "machine": machine(c),
    })
}

/// A VIA's interrupts, by name.
fn flags(f: u8) -> Vec<&'static str> {
    ["CA2", "CA1", "shift register", "CB2", "CB1", "timer 2", "timer 1"].iter().enumerate().filter(|(i, _)| f >> i & 1 != 0).map(|x| *x.1).collect()
}

/// What's in the address space, from end to end.
pub fn regions(b: &Bus) -> Vec<Value> {
    let mut v: Vec<(u16, u16, String)> = vec![];
    for i in 0..64u16 {
        let (from, to) = (i << 10, i << 10 | 0x3FF);
        let name = match (b.place(from), i) {
            (Place::Ram, 1..4) => "3K expansion".into(),
            (Place::Ram, 8..) => format!("8K expansion, block {}", i >> 3),
            (Place::Nothing, 1..4 | 8..32 | 40..48) => "Nothing: room for memory".into(),
            (Place::Nothing, _) => "Nothing: room for a cartridge’s registers".into(),
            (p, _) => place_name(p).to_string(),
        };
        match v.last_mut() {
            Some(l) if l.2 == name => l.1 = to,
            _ => v.push((from, to, name)),
        }
    }
    v.into_iter().map(|(a, b, n)| json!({"from": a, "to": b, "what": n})).collect()
}

pub fn place_name(p: Place) -> &'static str {
    match p {
        Place::Ram => "RAM",
        Place::Basic => "BASIC",
        Place::Kernal => "KERNAL",
        Place::Characters => "Characters",
        Place::Chips => "VIC-I and VIAs",
        Place::Colour => "Colour",
        Place::Cart => "Cartridge",
        Place::Nothing => "Nothing",
    }
}

/// Whether a drive's light is on, its motor's going, and it's writing.
pub fn drive_lights(c: &Vic, i: usize) -> (bool, bool, bool) {
    let d = &c.bus.drives[i];
    match &d.real {
        Some(r) => (r.led(), r.motor(), r.writing()),
        None => {
            let busy = c.bus.now < c.bus.busy_until && d.dos.busy();
            (busy, busy, busy && d.dos.writing())
        }
    }
}

fn drive(c: &Vic, i: usize) -> Value {
    let d = &c.bus.drives[i];
    let (led, motor, _) = drive_lights(c, i);
    json!({"number": 8 + i, "on": c.bus.hardware.drives[i], "real": d.real.is_some(), "track": d.real.as_ref().map(|r| r.track()), "motor": motor, "light": led, "status": if d.real.is_none() { json!(d.dos.status()) } else { Value::Null }, "disc": d.disc.as_ref().map(|x| disc::text(&x.title().0)), "writes": d.disc.as_ref().map(|d| d.writes)})
}

pub fn machine(c: &Vic) -> Value {
    let (h, b) = (&c.bus.hardware, &c.bus);
    let own = b.own.marks();
    let one = |i: usize, d: &[u8]| {
        let r = roms::identify(d);
        json!({"name": if roms::crc(d) == own[i] { "MacVic’s own" } else { &r.name }, "bundled": roms::crc(d) == own[i], "known": r.known, "crc": r.crc})
    };
    json!({
        "standard": if h.ntsc { "NTSC" } else { "PAL" }, "hz": b.hz(), "memory": memory_name(h.blocks), "blocks": (0..6).filter(|i| h.blocks >> i & 1 != 0).collect::<Vec<_>>(), "extra": h.extra(), "drives": h.drives, "trueDrive": h.true_drive, "printer": h.printer,
        "roms": {"basic": one(0, &b.roms.basic), "kernal": one(1, &b.roms.kernal), "characters": one(2, &b.roms.characters), "drive": b.roms.drive.as_ref().map(|d| one(3, d))},
        "cartridge": b.cart.as_ref().map(cartridge),
    })
}

/// The usual names for amounts of extra memory.
pub const MEMORIES: [(&str, u8); 6] = [("unexpanded", 0), ("3K", 1), ("8K", 0b10), ("16K", 0b110), ("24K", 0b1110), ("35K", 0b10_1111)];
pub fn memory_name(blocks: u8) -> String {
    MEMORIES.iter().find(|m| m.1 == blocks).map_or_else(|| format!("blocks {}", (0..6).filter(|i| blocks >> i & 1 != 0).map(|i| i.to_string()).collect::<Vec<_>>().join(", ")), |m| m.0.into())
}

pub fn cartridge(c: &Cart) -> Value {
    json!({"kind": "cartridge", "name": c.name, "type": c.kind_name(), "size": c.size() >> 10, "banks": c.banks(), "bank": c.bank, "button": c.has_button(), "writes": c.writes, "flash": c.is_flash(), "starts": c.starts(), "places": c.places().iter().map(|p| json!({"from": p.0, "to": p.1})).collect::<Vec<_>>()})
}

pub fn tape_deck(c: &Vic) -> Value {
    let d = &c.bus.tape;
    let hz = crate::tape::HZ as f64;
    json!({
        "tape": d.tape.is_some(), "motor": d.motor, "playing": d.playing, "recording": d.recording, "seconds": d.at as f64 / hz,
        "length": d.tape.as_ref().map_or(0.0, |t| t.length as f64 / hz), "recorded": d.recorded_time() as f64 / hz,
        "block": d.tape.as_ref().map(|t| t.blocks.iter().rposition(|b| b.at <= d.at)),
    })
}

pub fn tape(t: &Tape) -> Value {
    let hz = crate::tape::HZ as f64;
    let files = if t.programs.is_empty() { t.files() } else { t.programs.clone() };
    json!({
        "kind": "tape", "seconds": t.length as f64 / hz,
        "blocks": t.blocks.iter().map(|b| json!({"name": b.name, "seconds": b.at as f64 / hz, "bytes": b.data.len()})).collect::<Vec<_>>(),
        "files": files.iter().map(|f| json!({"name": f.name, "kind": f.kind_name(), "load": f.load, "length": f.data.len(), "seconds": f.at as f64 / hz})).collect::<Vec<_>>(),
    })
}

pub fn disc(d: &Disc) -> Value {
    let (title, id) = d.title();
    let files = d.files();
    json!({
        "kind": "disc", "format": format!("{:?}", d.kind), "title": disc::text(&title), "id": disc::text(&id), "free": d.free(), "tracks": d.tracks, "protected": d.protected, "start": start_command(d),
        "files": files.iter().map(|f| {
            let b = d.read(f);
            let program = f.kind == 2 && b.len() >= 2;
            json!({"name": f.text(), "kind": KINDS[f.kind as usize % 5], "blocks": f.blocks, "size": b.len(), "readOnly": f.locked, "open": f.open, "load": program.then(|| u16::from_le_bytes([b[0], b[1]]))})
        }).collect::<Vec<_>>(),
    })
}

/// What to type to start a disc: nothing, if it hasn't a program on.
pub fn start_command(d: &Disc) -> Option<String> {
    d.files().iter().any(|f| f.kind == 2).then(|| "LOAD\"*\",8,1\nRUN".into())
}

/// The characters on the screen, by their codes.
pub fn screen_text(c: &Vic) -> Vec<String> {
    let (b, p) = (&c.bus, picture(c));
    let small = p.rom && p.characters & 0x800 != 0;
    let at = b.video.screen();
    (0..p.rows).map(|y| {
        (0..p.columns).map(|x| match seen(b, at.wrapping_add((y * p.columns + x) as u16)) {
            0xA0 => '█',
            code => keys::shown(code & 0x7F, small),
        }).collect::<String>().trim_end().to_string()
    }).collect()
}

/// BASIC's program, wherever it's been put.
pub fn program(c: &Vic) -> (u16, Vec<basic::Line>) {
    let at = u16::from_le_bytes([c.bus.ram[basic::START as usize], c.bus.ram[basic::START as usize + 1]]);
    // (Before BASIC's started, that's nothing.)
    let at = if (0x300..0x7FFF).contains(&at) { at } else { basic::places(c.bus.hardware.blocks).0 };
    (at, basic::list(&c.bus.ram[at as usize..0x8000]))
}

pub fn listing(c: &Vic) -> Value {
    let (at, lines) = program(c);
    json!({"lines": lines.iter().map(|l| json!({"number": l.number, "address": at as usize + l.at, "text": l.text})).collect::<Vec<_>>(), "current": debug::basic_line(c)})
}
