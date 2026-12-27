//! How a 1541 keeps bytes on a disc: five bits for every four, in sectors behind sync marks.

const CODE: [u8; 16] = [0x0A, 0x0B, 0x12, 0x13, 0x0E, 0x0F, 0x16, 0x17, 0x09, 0x19, 0x1A, 0x1B, 0x0D, 0x1D, 0x1E, 0x15];

/// How many bytes go round in a track, by how fast it's written.
pub const LENGTHS: [usize; 4] = [6250, 6666, 7142, 7692];

pub fn zone(track: usize) -> u8 {
    match track {
        ..=17 => 3,
        18..=24 => 2,
        25..=30 => 1,
        _ => 0,
    }
}

fn encode(out: &mut Vec<u8>, d: &[u8]) {
    for c in d.chunks(4) {
        let mut v = 0u64;
        for b in c {
            v = v << 10 | (CODE[*b as usize >> 4] as u64) << 5 | CODE[*b as usize & 15] as u64;
        }
        out.extend(&v.to_be_bytes()[3..]);
    }
}

fn nibble(c: u8) -> Option<u8> {
    CODE.iter().position(|x| *x == c).map(|n| n as u8)
}

pub fn header(track: u8, sector: u8, id: [u8; 2]) -> [u8; 8] {
    [8, sector ^ track ^ id[0] ^ id[1], sector, track, id[1], id[0], 0xF, 0xF]
}

/// A data block's 260 bytes. An error from a D64's list can be put in it.
fn block(d: &[u8], error: u8) -> Vec<u8> {
    let mut b = vec![if error == 4 { 0 } else { 7 }];
    b.extend(d);
    b.push(d.iter().fold(0, |a, x| a ^ x) ^ if error == 5 { 0xFF } else { 0 });
    b.extend([0, 0]);
    b
}

/// A whole track, from its sectors (each with its error code from a D64, 1 for none).
pub fn track(number: u8, sectors: &[(&[u8], u8)], id: [u8; 2]) -> Vec<u8> {
    let length = LENGTHS[zone(number as usize) as usize];
    let gap = (length.saturating_sub(sectors.len() * 354) / sectors.len()).clamp(4, 24);
    let mut out = Vec::with_capacity(length);
    for (i, (d, error)) in sectors.iter().enumerate() {
        let mut h = header(number, i as u8, id);
        match error {
            2 => h[0] = 0,
            9 => h[1] ^= 0xFF,
            11 => (h[1], h[4], h[5]) = (h[1], h[4] ^ 0xFF, h[5] ^ 0xFF),
            _ => {}
        }
        let mark = if *error == 3 { 0x55 } else { 0xFF };
        out.extend([mark; 5]);
        encode(&mut out, &h);
        out.extend([0x55; 9]);
        out.extend([mark; 5]);
        encode(&mut out, &block(d, *error));
        out.extend(std::iter::repeat_n(0x55, gap));
    }
    out.resize(length.max(out.len()), 0x55);
    out
}

/// Reads a track a bit at a time, round and round.
struct Bits<'a> {
    d: &'a [u8],
    at: usize,
}
impl Bits<'_> {
    fn bit(&mut self) -> u32 {
        let v = self.d[self.at / 8] >> (7 - self.at % 8) & 1;
        self.at = (self.at + 1) % (self.d.len() * 8);
        v as u32
    }
    /// Past the next sync mark: how many bits it took, or none if there isn't one.
    fn sync(&mut self) -> Option<usize> {
        let (mut ones, mut n) = (0, 0);
        loop {
            let b = self.bit();
            n += 1;
            if b != 0 {
                ones += 1;
            } else if ones >= 10 {
                // (That was the first bit of what follows.)
                self.at = (self.at + self.d.len() * 8 - 1) % (self.d.len() * 8);
                return Some(n - 1);
            } else {
                ones = 0;
            }
            if n > self.d.len() * 8 + 6000 {
                return None;
            }
        }
    }
    fn bytes(&mut self, n: usize) -> Vec<Option<u8>> {
        let five = |s: &mut Self| nibble((0..5).fold(0, |v, _| v << 1 | s.bit() as u8));
        (0..n).map(|_| { let (h, l) = (five(self), five(self)); Some(h? << 4 | l?) }).collect()
    }
}

/// Where each sector's data block is, in bits, by looking all the way round.
fn blocks(d: &[u8], track: Option<u8>) -> Vec<(u8, usize, [u8; 2])> {
    let mut out: Vec<(u8, usize, [u8; 2])> = vec![];
    if d.is_empty() {
        return out;
    }
    let mut b = Bits { d, at: 0 };
    let mut gone = 0;
    let mut pending = None;
    while gone < d.len() * 8 + 3000 {
        let Some(n) = b.sync() else { break };
        gone += n;
        let at = b.at;
        let h = b.bytes(8);
        match h[0] {
            Some(8) => {
                if let [_, Some(sum), Some(s), Some(t), Some(i2), Some(i1), ..] = h[..] {
                    let good = sum == s ^ t ^ i1 ^ i2 && track.is_none_or(|x| x == t);
                    pending = good.then_some((s, [i1, i2]));
                }
            }
            Some(7) => {
                if let Some((s, id)) = pending.take() {
                    if !out.iter().any(|x| x.0 == s) {
                        out.push((s, at, id));
                    }
                }
            }
            _ => {}
        }
        b.at = at;
    }
    out
}

/// The sectors that can be read from a track, and its disc's identity.
pub fn sectors(d: &[u8], track: u8) -> Vec<(u8, Vec<u8>, [u8; 2])> {
    blocks(d, Some(track))
        .into_iter()
        .filter_map(|(s, at, id)| {
            let v: Vec<u8> = Bits { d, at }.bytes(258).into_iter().collect::<Option<_>>()?;
            (v[1..257].iter().fold(0, |a, b| a ^ b) == v[257]).then(|| (s, v[1..257].to_vec(), id))
        })
        .collect()
}

/// Replaces a sector's data where it is.
pub fn write(d: &mut [u8], track: u8, sector: u8, data: &[u8]) -> bool {
    let Some(&(_, at, _)) = blocks(d, Some(track)).iter().find(|b| b.0 == sector) else { return false };
    let mut g = vec![];
    encode(&mut g, &block(data, 1));
    let n = d.len() * 8;
    for i in 0..g.len() * 8 {
        let to = (at + i) % n;
        let bit = g[i / 8] >> (7 - i % 8) & 1;
        d[to / 8] = d[to / 8] & !(0x80 >> (to % 8)) | bit << (7 - to % 8);
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn there_and_back() {
        let d: Vec<Vec<u8>> = (0..21).map(|s| (0..256).map(|i| (i * 7 + s * 31) as u8).collect()).collect();
        let l: Vec<(&[u8], u8)> = d.iter().map(|x| (&x[..], 1)).collect();
        let mut t = track(5, &l, *b"AB");
        assert_eq!(t.len(), 7692);
        t.rotate_left(1234);
        let s = sectors(&t, 5);
        assert_eq!(s.len(), 21);
        assert!(s.iter().all(|x| x.1 == d[x.0 as usize] && x.2 == *b"AB"));
        assert!(write(&mut t, 5, 9, &[0x5A; 256]));
        assert_eq!(sectors(&t, 5).iter().find(|x| x.0 == 9).unwrap().1, vec![0x5A; 256]);
    }
}
