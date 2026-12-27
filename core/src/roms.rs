//! The Vic's ROMs: the free ones MacVic comes with, or someone's own, told apart by what's in them.

use crate::zip;
use flate2::Crc;
use std::path::{Path, PathBuf};
use std::sync::Arc;

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Kind {
    Basic,
    Kernal,
    Characters,
    /// A 1541's 16K, or one of its two chips.
    Drive,
    DriveLow,
    DriveHigh,
    /// BASIC and then the KERNAL in one 16K file.
    Both,
    Unknown,
}
impl Kind {
    pub fn name(self) -> &'static str {
        match self {
            Kind::Basic => "basic",
            Kind::Kernal => "kernal",
            Kind::Characters => "characters",
            Kind::Drive => "drive",
            Kind::DriveLow | Kind::DriveHigh => "drive half",
            Kind::Both => "basic and kernal",
            Kind::Unknown => "unknown",
        }
    }
}

const KNOWN: [(u32, Kind, &str); 20] = [
    (0xDB4C_43C1, Kind::Basic, "Commodore BASIC V2"),
    (0xE5E7_C174, Kind::Kernal, "Commodore KERNAL, NTSC"),
    (0x4BE0_7CB4, Kind::Kernal, "Commodore KERNAL, PAL"),
    (0x3369_00D7, Kind::Kernal, "Commodore KERNAL, Japanese (VIC-1001)"),
    (0x83E0_32A6, Kind::Characters, "Commodore’s characters"),
    (0xFCFD_8A4B, Kind::Characters, "Commodore’s characters, Japanese (VIC-1001)"),
    (0x29AE_9752, Kind::DriveLow, "Commodore 1541, first half"),
    (0x9A48_D3F0, Kind::DriveHigh, "Commodore 1541, second half, revision 1"),
    (0xB29B_AB75, Kind::DriveHigh, "Commodore 1541, second half, revision 2"),
    (0x9126_E74A, Kind::DriveHigh, "Commodore 1541, second half, revision 3"),
    (0x361C_9F37, Kind::DriveHigh, "Commodore 1541, second half, revision 5"),
    (0x3A23_5039, Kind::DriveHigh, "Commodore 1541, second half, revision 6"),
    (0x1B3C_A08D, Kind::Drive, "Commodore 1541C, revision 1"),
    (0x2D86_2D20, Kind::Drive, "Commodore 1541C, revision 2"),
    (0x899F_A3C5, Kind::Drive, "Commodore 1541-II"),
    (0x5722_4CDE, Kind::Drive, "Commodore 1541-II, revision 2"),
    // The same sizes, and the likeliest to be mistaken for a Vic's.
    (0xF833_D117, Kind::Unknown, "A Commodore 64’s BASIC, which a VIC-20 can’t use"),
    (0xDBE3_E7C7, Kind::Unknown, "A Commodore 64’s KERNAL, which a VIC-20 can’t use"),
    (0xA5C6_87B3, Kind::Unknown, "A Commodore 64’s KERNAL, which a VIC-20 can’t use"),
    (0xEC42_72EE, Kind::Unknown, "A Commodore 64’s characters, which a VIC-20 can’t use"),
];

#[derive(Clone, Debug)]
pub struct Info {
    pub kind: Kind,
    pub name: String,
    pub crc: u32,
    /// It's one that's on the list.
    pub known: bool,
}

pub fn crc(d: &[u8]) -> u32 {
    let mut c = Crc::new();
    c.update(d);
    c.sum()
}

/// What a file is: from the list, or failing that from how it's laid out.
pub fn identify(d: &[u8]) -> Info {
    let c = crc(d);
    if let Some(k) = KNOWN.iter().find(|k| k.0 == c) {
        return Info { kind: k.1, name: k.2.into(), crc: c, known: true };
    }
    let word = |at: usize| u16::from_le_bytes([d[at], d[at + 1]]);
    let jumps = |at: usize| d[at..at + 9].iter().step_by(3).all(|b| matches!(b, 0x4C | 0x6C));
    let is_kernal = |d: &[u8]| word(d.len() - 4) >= 0xE000 && jumps(d.len() - 0x76) && !jumps(d.len() - 0x7F);
    let glyph = |at: usize| d[at..at + 8].iter().map(|b| b.count_ones()).sum::<u32>();
    let (kind, name) = match d.len() {
        0x2000 if (0xC000..0xE600).contains(&word(0)) && (0xC000..0xE600).contains(&word(2)) => (Kind::Basic, "A BASIC of its own"),
        0x2000 if is_kernal(d) => (Kind::Kernal, "A KERNAL of its own"),
        // (A space with nothing in it, and its opposite.)
        0x1000 if glyph(32 * 8) == 0 && glyph(160 * 8) == 64 => (Kind::Characters, "A character set of its own"),
        0x4000 if word(0x3FFC) >= 0xE000 && is_kernal(d) && (0xC000..0xE600).contains(&word(0)) => (Kind::Both, "A BASIC and KERNAL of their own"),
        0x4000 if word(0x3FFC) >= 0xC000 => {
            // (Its first chip is often known, and its second more often changed.)
            let half = KNOWN.iter().find(|k| k.1 == Kind::DriveHigh && k.0 == crc(&d[0x2000..]));
            if let (Some(h), true) = (half, crc(&d[..0x2000]) == 0x29AE_9752) {
                return Info { kind: Kind::Drive, name: h.2.replace(", second half", ""), crc: c, known: true };
            }
            (Kind::Drive, "A 1541 ROM of its own")
        }
        _ => (Kind::Unknown, "Not one MacVic knows"),
    };
    Info { kind, name: name.into(), crc: c, known: false }
}

/// The set in a machine.
#[derive(Clone, PartialEq)]
pub struct Roms {
    pub basic: Arc<Vec<u8>>,
    pub kernal: Arc<Vec<u8>>,
    pub characters: Arc<Vec<u8>>,
    pub drive: Option<Arc<Vec<u8>>>,
}
impl Roms {
    /// The ones MacVic comes with: BASIC, the KERNAL and the characters one after another.
    pub fn bundled(d: &[u8]) -> Result<Roms, String> {
        if d.len() != 0x5000 {
            return Err("The Vic’s ROMs should be 20K: BASIC, the KERNAL, then the characters.".into());
        }
        let part = |a: usize, b: usize| Arc::new(d[a..b].to_vec());
        Ok(Roms { basic: part(0, 0x2000), kernal: part(0x2000, 0x4000), characters: part(0x4000, 0x5000), drive: None })
    }
    /// Puts one of someone's own in.
    pub fn fit(&mut self, d: &[u8]) -> Result<Info, String> {
        let i = identify(d);
        match i.kind {
            Kind::Basic => self.basic = Arc::new(d.to_vec()),
            Kind::Kernal => self.kernal = Arc::new(d.to_vec()),
            Kind::Characters => self.characters = Arc::new(d.to_vec()),
            Kind::Both => (self.basic, self.kernal) = (Arc::new(d[..0x2000].to_vec()), Arc::new(d[0x2000..].to_vec())),
            Kind::Drive => self.drive = Some(Arc::new(d.to_vec())),
            Kind::DriveLow | Kind::DriveHigh => return Err("That’s only half of a 1541’s ROM: add both halves together.".into()),
            Kind::Unknown if i.known => return Err(format!("That’s {}.", i.name.replacen('A', "a", 1))),
            Kind::Unknown => return Err("That isn’t a Vic ROM that MacVic knows.".into()),
        }
        Ok(i)
    }
    pub fn marks(&self) -> [u32; 4] {
        [crc(&self.basic), crc(&self.kernal), crc(&self.characters), self.drive.as_ref().map_or(0, |d| crc(d))]
    }
}

pub struct Found {
    pub info: Info,
    pub origin: String,
    /// Its file in the folder.
    pub file: String,
    pub had: bool,
}
#[derive(Default)]
pub struct Report {
    pub found: Vec<Found>,
    pub rejected: Vec<(String, String)>,
}

/// A name in the folder that isn't taken.
fn free(folder: &Path, name: &str) -> PathBuf {
    let (stem, ext) = name.rsplit_once('.').unwrap_or((name, "rom"));
    let clean = |s: &str| s.chars().map(|c| if matches!(c, '/' | ':' | '\\') || c.is_control() { '-' } else { c }).collect::<String>();
    let (stem, ext) = (clean(stem.trim_start_matches('.')), clean(ext));
    (1..).map(|n| folder.join(if n == 1 { format!("{stem}.{ext}") } else { format!("{stem} {n}.{ext}") })).find(|p| !p.exists()).unwrap()
}

/// Finds ROMs among files, folders and ZIPs, and copies them into `folder`. A 1541's two halves are put together.
pub fn add(paths: &[String], folder: &Path) -> Result<Report, String> {
    let mut r = Report::default();
    let mut all: Vec<(String, String, Vec<u8>, bool)> = vec![];
    fn walk(p: &Path, depth: u32, all: &mut Vec<(String, String, Vec<u8>, bool)>, r: &mut Report) {
        let name = p.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
        if p.is_dir() {
            let mut l: Vec<PathBuf> = std::fs::read_dir(p).map(|d| d.filter_map(|e| e.ok().map(|e| e.path())).collect()).unwrap_or_default();
            l.sort();
            for x in l.into_iter().filter(|x| !x.is_symlink() && !x.file_name().is_some_and(|n| n.to_string_lossy().starts_with('.'))) {
                if all.len() < 5000 && (depth < 4 || !x.is_dir()) {
                    walk(&x, depth + 1, all, r);
                }
            }
            return;
        }
        if depth > 0 && std::fs::metadata(p).is_ok_and(|m| m.len() > 16 << 20) {
            return;
        }
        match std::fs::read(p) {
            Ok(d) if zip::is(&d) => match zip::files(&d) {
                Ok(l) => all.extend(l.into_iter().filter(|f| !f.0.starts_with("__MACOSX")).map(|f| (f.0.rsplit('/').next().unwrap_or("").to_string(), format!("{name}: {}", f.0), f.1, false))),
                Err(e) => r.rejected.push((name, e)),
            },
            Ok(d) => all.push((name.clone(), name, d, depth == 0)),
            Err(e) if depth == 0 => r.rejected.push((name, format!("It can’t be read: {e}."))),
            Err(_) => {}
        }
    }
    for p in paths {
        walk(Path::new(p), 0, &mut all, &mut r);
    }
    // The two halves of a drive's.
    let half = |k: Kind, all: &[(String, String, Vec<u8>, bool)]| all.iter().filter(|f| identify(&f.2).kind == k).map(|f| (f.1.clone(), f.2.clone())).collect::<Vec<_>>();
    let (low, high) = (half(Kind::DriveLow, &all), half(Kind::DriveHigh, &all));
    if let Some(l) = low.first() {
        for h in &high {
            all.push(("1541.rom".into(), format!("{} and {}", l.0, h.0), [&l.1[..], &h.1].concat(), false));
        }
    }
    let whole = !low.is_empty() && !high.is_empty();
    std::fs::create_dir_all(folder).map_err(|e| e.to_string())?;
    let mut there: Vec<(String, u32)> = std::fs::read_dir(folder).map(|d| d.filter_map(|e| e.ok()).filter_map(|e| Some((e.file_name().to_string_lossy().into_owned(), crc(&std::fs::read(e.path()).ok()?)))).collect()).unwrap_or_default();
    for (name, origin, d, alone) in all {
        let info = identify(&d);
        match info.kind {
            Kind::Unknown if alone => {
                let why = if info.known { &info.name } else if matches!(d.len(), 0x1000 | 0x2000 | 0x4000) { "It isn’t a ROM MacVic knows." } else { "It isn’t the size of a Vic ROM." };
                let why = why.trim_end_matches('.');
                r.rejected.push((origin, format!("{why}.")));
            }
            Kind::Unknown => {}
            Kind::DriveLow | Kind::DriveHigh if whole => {}
            Kind::DriveLow | Kind::DriveHigh => r.rejected.push((origin, "It’s only half of a 1541’s ROM: add both halves together.".into())),
            _ if r.found.iter().any(|f| f.info.crc == info.crc) => {}
            _ => {
                if let Some((file, _)) = there.iter().find(|t| t.1 == info.crc) {
                    r.found.push(Found { info, origin, file: file.clone(), had: true });
                    continue;
                }
                let to = free(folder, &name);
                std::fs::write(&to, &d).map_err(|e| format!("“{name}” couldn’t be copied: {e}."))?;
                let file = to.file_name().unwrap().to_string_lossy().into_owned();
                there.push((file.clone(), info.crc));
                r.found.push(Found { info, origin, file, had: false });
            }
        }
    }
    Ok(r)
}
