//! Pictures as PNG files.

use flate2::{write::ZlibEncoder, Compression, Crc};
use std::io::Write;

/// RGBA pixels, each repeated across and down.
pub fn encode(px: &[u32], width: usize, across: usize, down: usize) -> Vec<u8> {
    let height = px.len() / width;
    let mut z = ZlibEncoder::new(Vec::new(), Compression::fast());
    for y in 0..height {
        let mut line = vec![0u8];
        for p in &px[y * width..(y + 1) * width] {
            for _ in 0..across {
                line.extend(&p.to_le_bytes()[..3]);
            }
        }
        for _ in 0..down {
            let _ = z.write_all(&line);
        }
    }
    let mut out = b"\x89PNG\r\n\x1a\n".to_vec();
    let mut chunk = |name: &[u8; 4], d: &[u8]| {
        out.extend((d.len() as u32).to_be_bytes());
        let mut c = Crc::new();
        c.update(name);
        c.update(d);
        out.extend(name);
        out.extend(d);
        out.extend(c.sum().to_be_bytes());
    };
    let mut head = ((width * across) as u32).to_be_bytes().to_vec();
    head.extend(((height * down) as u32).to_be_bytes());
    head.extend([8, 2, 0, 0, 0]);
    chunk(b"IHDR", &head);
    chunk(b"IDAT", &z.finish().unwrap_or_default());
    chunk(b"IEND", &[]);
    out
}
