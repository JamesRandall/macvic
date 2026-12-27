//! ZIP files, as tapes and discs often come.

use flate2::read::DeflateDecoder;
use std::io::Read;

pub fn is(d: &[u8]) -> bool {
    d.starts_with(b"PK\x03\x04")
}

/// Each file's name and bytes.
pub fn files(d: &[u8]) -> Result<Vec<(String, Vec<u8>)>, String> {
    let bad = || "That ZIP file’s damaged.".to_string();
    let n = |at: usize, k: usize| d.get(at..at + k).map(|b| b.iter().rev().fold(0usize, |v, b| v << 8 | *b as usize)).ok_or_else(bad);
    let end = (0..d.len().saturating_sub(21)).rev().take(70_000).find(|i| d[*i..].starts_with(b"PK\x05\x06")).ok_or_else(bad)?;
    let (count, mut at) = (n(end + 10, 2)?, n(end + 16, 4)?);
    let mut out = vec![];
    for _ in 0..count {
        if !d.get(at..).is_some_and(|d| d.starts_with(b"PK\x01\x02")) {
            return Err(bad());
        }
        let (flags, how, packed, size) = (n(at + 8, 2)?, n(at + 10, 2)?, n(at + 20, 4)?, n(at + 24, 4)?);
        let (name, extra, comment, local) = (n(at + 28, 2)?, n(at + 30, 2)?, n(at + 32, 2)?, n(at + 42, 4)?);
        let title = String::from_utf8_lossy(d.get(at + 46..at + 46 + name).ok_or_else(bad)?).into_owned();
        at += 46 + name + extra + comment;
        if title.ends_with('/') || title.starts_with("__MACOSX") {
            continue;
        }
        if flags & 1 != 0 {
            return Err("That ZIP file has a password.".into());
        }
        let from = local + 30 + n(local + 26, 2)? + n(local + 28, 2)?;
        let body = d.get(from..from + packed).ok_or_else(bad)?;
        let data = match how {
            0 => body.to_vec(),
            8 => {
                let mut o = vec![];
                DeflateDecoder::new(body).take(size.min(1 << 28) as u64).read_to_end(&mut o).map_err(|_| bad())?;
                o
            }
            _ => continue,
        };
        out.push((title, data));
    }
    Ok(out)
}
