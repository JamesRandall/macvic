//! Names for addresses: assemblers' symbol files, the KERNAL's own, and where source lines are.

use std::collections::{BTreeMap, HashMap};
use std::path::Path;

/// The KERNAL's jump table, which every Vic program knows, and the vectors and chips.
const KNOWN: &str = "FF8A RESTOR FF8D VECTOR FF90 SETMSG FF93 SECOND FF96 TKSA FF99 MEMTOP FF9C MEMBOT FF9F SCNKEY FFA2 SETTMO FFA5 ACPTR FFA8 CIOUT FFAB UNTLK FFAE UNLSN \
FFB1 LISTEN FFB4 TALK FFB7 READST FFBA SETLFS FFBD SETNAM FFC0 OPEN FFC3 CLOSE FFC6 CHKIN FFC9 CHKOUT FFCC CLRCHN FFCF CHRIN FFD2 CHROUT FFD5 LOAD FFD8 SAVE FFDB SETTIM FFDE RDTIM FFE1 STOP FFE4 GETIN FFE7 CLALL FFEA UDTIM FFED SCREEN FFF0 PLOT FFF3 IOBASE \
0314 CINV 0316 CBINV 0318 NMINV FFFA NMI_VECTOR FFFC RESET_VECTOR FFFE IRQ_VECTOR E518 CINT FD22 START FD52 RESTORE_VECTORS FD8D RAMTAS FDF9 IOINIT EABF IRQ_HANDLER \
9000 VIC_X 9001 VIC_Y 9002 VIC_COLUMNS 9003 VIC_ROWS 9004 VIC_RASTER 9005 VIC_MEMORY 9006 VIC_PEN_X 9007 VIC_PEN_Y 9008 VIC_PADDLE_X 9009 VIC_PADDLE_Y \
900A VIC_BASS 900B VIC_ALTO 900C VIC_SOPRANO 900D VIC_NOISE 900E VIC_VOLUME 900F VIC_COLOURS 9400 COLOUR_RAM 9600 COLOUR_RAM_UPPER \
9110 VIA1_PB 9111 VIA1_PA 9112 VIA1_DDRB 9113 VIA1_DDRA 9114 VIA1_T1CL 9115 VIA1_T1CH 9118 VIA1_T2CL 9119 VIA1_T2CH 911A VIA1_SR 911B VIA1_ACR 911C VIA1_PCR 911D VIA1_IFR 911E VIA1_IER 911F VIA1_PA_QUIET \
9120 VIA2_PB 9121 VIA2_PA 9122 VIA2_DDRB 9123 VIA2_DDRA 9124 VIA2_T1CL 9125 VIA2_T1CH 9126 VIA2_T1LL 9127 VIA2_T1LH 9128 VIA2_T2CL 9129 VIA2_T2CH 912A VIA2_SR 912B VIA2_ACR 912C VIA2_PCR 912D VIA2_IFR 912E VIA2_IER 912F VIA2_PA_QUIET";

pub struct Symbols {
    /// Several can be at one address: the last named wins.
    by_address: BTreeMap<u16, String>,
    by_name: HashMap<String, u16>,
    known: BTreeMap<u16, &'static str>,
    pub files: Vec<String>,
    /// Address, file, line; in order. Line 0 ends some code.
    lines: Vec<(u16, u32, u32)>,
}
impl Default for Symbols {
    fn default() -> Self {
        let words: Vec<&'static str> = KNOWN.split_whitespace().collect();
        let known = words.chunks(2).map(|w| (u16::from_str_radix(w[0], 16).unwrap(), w[1])).collect();
        Symbols { by_address: BTreeMap::new(), by_name: HashMap::new(), known, files: vec![], lines: vec![] }
    }
}

impl Symbols {
    pub fn len(&self) -> usize {
        self.by_name.len()
    }
    pub fn is_empty(&self) -> bool {
        self.by_name.is_empty()
    }
    pub fn clear(&mut self) {
        *self = Symbols::default();
    }
    pub fn add(&mut self, name: &str, address: u16) {
        self.by_name.insert(name.to_lowercase(), address);
        self.by_address.insert(address, name.into());
    }
    pub fn address(&self, name: &str) -> Option<u16> {
        let l = name.to_lowercase();
        self.by_name.get(&l).copied().or_else(|| self.known.iter().find(|f| f.1.eq_ignore_ascii_case(name)).map(|f| *f.0))
    }
    pub fn exact(&self, a: u16) -> Option<&str> {
        self.by_address.get(&a).map(|s| s.as_str()).or_else(|| self.known.get(&a).copied())
    }
    /// The symbol an address is in, and how far.
    pub fn at(&self, a: u16) -> Option<(&str, u16)> {
        if let Some(n) = self.exact(a) {
            return Some((n, 0));
        }
        let (from, n) = self.by_address.range(..=a).next_back()?;
        (a - from < 0x400).then_some((n, a - from))
    }
    /// "main", "main+$14".
    pub fn describe(&self, a: u16) -> Option<String> {
        self.at(a).map(|(s, off)| if off == 0 { s.into() } else { format!("{s}+${off:X}") })
    }
    pub fn name(&self, a: u16) -> String {
        self.describe(a).unwrap_or(format!("${a:04X}"))
    }

    pub fn search(&self, text: &str, max: usize) -> Vec<(&str, u16)> {
        let t = text.to_lowercase();
        let mut v: Vec<(&str, u16)> = self.by_address.iter().map(|(a, n)| (n.as_str(), *a)).chain(self.known.iter().map(|(a, n)| (*n, *a))).filter(|s| s.0.to_lowercase().contains(&t)).collect();
        v.sort_by_key(|s| (s.0.to_lowercase() != t, !s.0.to_lowercase().starts_with(&t), s.1));
        v.truncate(max);
        v
    }

    pub fn line(&self, a: u16) -> Option<(&str, u32)> {
        let i = self.lines.partition_point(|l| l.0 <= a);
        let l = self.lines[..i].last()?;
        (l.2 != 0).then(|| (self.files[l.1 as usize].as_str(), l.2))
    }
    /// The first address of a line, or the next with any code.
    pub fn line_address(&self, file: &str, line: u32) -> Option<(u16, u32)> {
        let tail = |p: &str| Path::new(p).file_name().map(|f| f.to_string_lossy().to_lowercase());
        let exact: Vec<u32> = (0..self.files.len() as u32).filter(|&i| self.files[i as usize] == file).collect();
        let files = if exact.is_empty() { (0..self.files.len() as u32).filter(|&i| tail(&self.files[i as usize]) == tail(file)).collect() } else { exact };
        self.lines.iter().filter(|l| files.contains(&l.1) && l.2 >= line && l.2 < line + 20).min_by_key(|l| (l.2, l.0)).map(|l| (l.0, l.2))
    }

    /// Takes in what the assembler found.
    pub fn take(&mut self, p: &crate::asm::Program) {
        // (A constant, from `=`, has a value but isn't the name of a place.)
        let places: std::collections::HashSet<u16> = p.lines.iter().map(|l| l.address).collect();
        for (n, a) in &p.labels {
            if places.contains(a) {
                self.add(n, *a);
            } else {
                self.by_name.insert(n.to_lowercase(), *a);
            }
        }
        let base = self.files.len() as u32;
        self.files.extend(p.files.iter().cloned());
        let mut end = None;
        for l in p.lines.iter().filter(|l| !l.bytes.is_empty()) {
            if let Some(e) = end.filter(|e| *e != l.address) {
                self.lines.push((e, 0, 0));
            }
            self.lines.push((l.address, base + l.file as u32, l.line));
            end = Some(l.address.wrapping_add(l.bytes.len() as u16));
        }
        if let Some(e) = end {
            self.lines.push((e, 0, 0));
        }
        self.lines.sort_by_key(|l| (l.0, l.2 != 0));
        self.lines.dedup_by_key(|l| (l.0, l.2 == 0));
    }

    /// Reads a symbol file: VICE's label files, or what ACME, 64tass, ca65 and Kick Assembler write.
    pub fn load(&mut self, path: &Path) -> Result<usize, String> {
        let b = std::fs::read(path).map_err(|e| e.to_string())?;
        let before = self.len();
        for l in String::from_utf8_lossy(&b).lines() {
            if let Some((n, a)) = parse(l) {
                self.add(&n, a);
            }
        }
        if self.len() == before && before == 0 {
            return Err("There are no symbols in it.".into());
        }
        Ok(self.len() - before)
    }
}

/// A line with a name and an address, however it's put.
fn parse(l: &str) -> Option<(String, u16)> {
    let l = l.split(';').next()?.trim();
    let w: Vec<&str> = l.split([' ', '\t', '=', ',']).filter(|w| !w.is_empty()).collect();
    let marked = |w: &str| {
        let t = w.trim_end_matches(':');
        let h = t.strip_prefix('$').or(t.strip_prefix("0x"))?;
        u32::from_str_radix(h, 16).ok().filter(|v| *v < 0x10000).map(|v| v as u16)
    };
    let bare = |w: &str| w.strip_prefix("C:").or(Some(w)).and_then(|w| if (4..=6).contains(&w.len()) { u32::from_str_radix(w, 16).ok().filter(|v| *v < 0x10000).map(|v| v as u16) } else { None });
    let named = |w: &str| {
        let n = w.trim_end_matches(':').trim_start_matches(['.', '@']);
        (n.starts_with(|c: char| c.is_ascii_alphabetic() || "_@".contains(c)) && !matches!(n.to_lowercase().as_str(), "al" | "label" | "export" | "const")).then(|| n.to_string())
    };
    let i = w.iter().position(|w| marked(w).is_some()).or_else(|| w.iter().rposition(|w| bare(w).is_some()))?;
    let a = marked(w[i]).or_else(|| bare(w[i]))?;
    let n = w.iter().enumerate().filter(|(k, _)| *k != i).find_map(|(_, w)| named(w))?;
    Some((n, a))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reads_symbol_files() {
        for l in ["al 008000 .main", "al C:8000 .main", "main = $8000", "main\t= $8000 ; ?", ".label main=$8000", "main 8000", "8000 main", "main = 0x8000"] {
            let (n, a) = parse(l).unwrap_or_else(|| panic!("{l}"));
            assert_eq!((n.to_lowercase().as_str(), a), ("main", 0x8000), "{l}");
        }
        let s = Symbols::default();
        assert_eq!((s.address("chrout"), s.exact(0xFFE4), s.address("VIC_COLOURS")), (Some(0xFFD2), Some("GETIN"), Some(0x900F)));
    }
}
