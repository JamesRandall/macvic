//! The ROM that comes with MacVic is what its source says it is: the BASIC and the KERNAL here, assembled by the
//! core’s own assembler, and Open ROMs’ characters. MACVIC_WRITE_ROM=1 makes it again.

use std::path::Path;
use vic_core::asm;

struct Nothing;
impl vic_core::expr::Scope for Nothing {
    fn name(&self, _: &str) -> Option<i64> {
        None
    }
    fn read(&self, _: u32, _: u32) -> u32 {
        0
    }
}

#[test]
fn the_rom_is_its_source() {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../resources/roms");
    let mut rom = vec![0xFFu8; 0x4000];
    let mut used: Vec<Option<String>> = vec![None; 0x4000];
    let mut clashes = vec![];
    for name in ["basic.asm", "kernal.asm"] {
        let p = asm::assemble_file(&dir.join(name), &Nothing).unwrap();
        for l in &p.lines {
            for (i, b) in l.bytes.iter().enumerate() {
                let a = l.address as usize + i;
                assert!(a >= 0xC000 && (name == "kernal.asm") == (a >= 0xE4A0), "{a:X} isn’t in {name}: {}", l.source);
                match &used[a - 0xC000] {
                    Some(s) => clashes.push(format!("{a:X}: {} / {}", s, l.source)),
                    None => used[a - 0xC000] = Some(l.source.to_string()),
                }
                rom[a - 0xC000] = *b;
            }
        }
    }
    assert!(clashes.is_empty(), "two things in one place:\n{}", clashes.join("\n"));
    rom.extend(std::fs::read(dir.join("characters.bin")).unwrap());
    assert_eq!(rom.len(), 0x5000);
    if std::env::var("MACVIC_WRITE_ROM").is_ok() {
        std::fs::write(dir.join("vic.rom"), &rom).unwrap();
    }
    assert!(std::fs::read(dir.join("vic.rom")).unwrap() == rom);
}
