//! The 6502's instructions as text, the undocumented ones included.

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Mode {
    Imp,
    Acc,
    Imm,
    Zp,
    ZpX,
    ZpY,
    Abs,
    AbsX,
    AbsY,
    Ind,
    IndX,
    IndY,
    Rel,
}
use Mode::*;
impl Mode {
    pub fn length(self) -> usize {
        match self {
            Imp | Acc => 1,
            Abs | AbsX | AbsY | Ind => 3,
            _ => 2,
        }
    }
}

const NAMES: &str = "\
brk ora jam slo nop ora asl slo php ora asl anc nop ora asl slo bpl ora jam slo nop ora asl slo clc ora nop slo nop ora asl slo \
jsr and jam rla bit and rol rla plp and rol anc bit and rol rla bmi and jam rla nop and rol rla sec and nop rla nop and rol rla \
rti eor jam sre nop eor lsr sre pha eor lsr alr jmp eor lsr sre bvc eor jam sre nop eor lsr sre cli eor nop sre nop eor lsr sre \
rts adc jam rra nop adc ror rra pla adc ror arr jmp adc ror rra bvs adc jam rra nop adc ror rra sei adc nop rra nop adc ror rra \
nop sta nop sax sty sta stx sax dey nop txa xaa sty sta stx sax bcc sta jam sha sty sta stx sax tya sta txs tas shy sta shx sha \
ldy lda ldx lax ldy lda ldx lax tay lda tax lxa ldy lda ldx lax bcs lda jam lax ldy lda ldx lax clv lda tsx las ldy lda ldx lax \
cpy cmp nop dcp cpy cmp dec dcp iny cmp dex sbx cpy cmp dec dcp bne cmp jam dcp nop cmp dec dcp cld cmp nop dcp nop cmp dec dcp \
cpx sbc nop isc cpx sbc inc isc inx sbc nop sbc cpx sbc inc isc beq sbc jam isc nop sbc inc isc sed sbc nop isc nop sbc inc isc";

pub fn name(op: u8) -> &'static str {
    &NAMES[op as usize * 4..op as usize * 4 + 3]
}

pub fn mode(op: u8) -> Mode {
    match op {
        0x20 | 0x4C => return Abs,
        0x6C => return Ind,
        0x00 | 0x40 | 0x60 => return Imp,
        0x0A | 0x2A | 0x4A | 0x6A => return Acc,
        0x96 | 0x97 | 0xB6 | 0xB7 => return ZpY,
        0x9E | 0x9F | 0xBE | 0xBF => return AbsY,
        _ => {}
    }
    match op & 0x1F {
        0x00 | 0x02 if op >= 0x80 => Imm,
        0x02 | 0x12 | 0x08 | 0x0A | 0x18 | 0x1A => Imp,
        0x01 | 0x03 => IndX,
        0x04..=0x07 => Zp,
        0x09 | 0x0B => Imm,
        0x0C..=0x0F => Abs,
        0x10 => Rel,
        0x11 | 0x13 => IndY,
        0x14..=0x17 => ZpX,
        0x19 | 0x1B => AbsY,
        0x1C..=0x1F => AbsX,
        _ => Imp,
    }
}

/// Whether MOS never wrote about it.
pub fn undocumented(op: u8) -> bool {
    op & 3 == 3 || matches!(name(op), "jam") || name(op) == "nop" && op != 0xEA
}

pub struct Instruction {
    pub text: String,
    pub bytes: Vec<u8>,
    /// Where it can jump or call.
    pub target: Option<u16>,
    /// It comes back after going somewhere.
    pub is_call: bool,
}

pub fn disassemble(at: u16, peek: &dyn Fn(u16) -> u8, label: &dyn Fn(u16) -> Option<String>) -> Instruction {
    let op = peek(at);
    let m = mode(op);
    let bytes: Vec<u8> = (0..m.length() as u16).map(|i| peek(at.wrapping_add(i))).collect();
    let lo = bytes.get(1).copied().unwrap_or(0);
    let v = lo as u16 | (bytes.get(2).copied().unwrap_or(0) as u16) << 8;
    let relative = at.wrapping_add(2).wrapping_add(lo as i8 as u16);
    let zp = || label(lo as u16).unwrap_or_else(|| format!("${lo:02X}"));
    let ab = |v: u16| label(v).unwrap_or_else(|| format!("${v:04X}"));
    let n = name(op);
    let operand = match m {
        Imp => String::new(),
        Acc => "a".into(),
        Imm => format!("#${lo:02X}"),
        Zp => zp(),
        ZpX => zp() + ",x",
        ZpY => zp() + ",y",
        Abs => ab(v),
        AbsX => ab(v) + ",x",
        AbsY => ab(v) + ",y",
        Ind => format!("({})", ab(v)),
        IndX => format!("({},x)", zp()),
        IndY => format!("({}),y", zp()),
        Rel => ab(relative),
    };
    let target = match op {
        0x20 | 0x4C => Some(v),
        _ if m == Rel => Some(relative),
        _ => None,
    };
    Instruction { text: if operand.is_empty() { n.into() } else { format!("{n} {operand}") }, bytes, target, is_call: matches!(op, 0x20 | 0x00) }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reads() {
        let show = |b: &[u8]| disassemble(0xC000, &|a| b.get((a - 0xC000) as usize).copied().unwrap_or(0), &|_| None).text;
        for (b, t) in [(&[0xA9, 1][..], "lda #$01"), (&[0x20, 0xD2, 0xFF], "jsr $FFD2"), (&[0xD0, 0xFE], "bne $C000"), (&[0x91, 0xFB], "sta ($FB),y"), (&[0x6C, 0, 3], "jmp ($0300)"), (&[0x0A], "asl a"), (&[0xB6, 5], "ldx $05,y"), (&[0xBE, 5, 4], "ldx $0405,y"), (&[0xA2, 1], "ldx #$01"), (&[0x80, 1], "nop #$01"), (&[0x02], "jam"), (&[0xC7, 9], "dcp $09"), (&[0x8A], "txa"), (&[0x0B, 1], "anc #$01"), (&[0x9A], "txs"), (&[0x1A], "nop")] {
            assert_eq!(show(b), t);
        }
    }
}
