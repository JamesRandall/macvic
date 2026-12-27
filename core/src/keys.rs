//! The keyboard, and the Vic's own character codes.

/// Each key as the line of VIA 2's port B it's on (high digit) and of port A (low), then the joystick and RESTORE.
pub const KEYS: [(&str, u8); 70] = [
    ("1", 0x00), ("left arrow", 0x10), ("control", 0x20), ("run/stop", 0x30), ("space", 0x40), ("commodore", 0x50), ("q", 0x60), ("2", 0x70),
    ("3", 0x01), ("w", 0x11), ("a", 0x21), ("shift", 0x31), ("z", 0x41), ("s", 0x51), ("e", 0x61), ("4", 0x71),
    ("5", 0x02), ("r", 0x12), ("d", 0x22), ("x", 0x32), ("c", 0x42), ("f", 0x52), ("t", 0x62), ("6", 0x72),
    ("7", 0x03), ("y", 0x13), ("g", 0x23), ("v", 0x33), ("b", 0x43), ("h", 0x53), ("u", 0x63), ("8", 0x73),
    ("9", 0x04), ("i", 0x14), ("j", 0x24), ("n", 0x34), ("m", 0x44), ("k", 0x54), ("o", 0x64), ("0", 0x74),
    ("+", 0x05), ("p", 0x15), ("l", 0x25), (",", 0x35), (".", 0x45), (":", 0x55), ("@", 0x65), ("-", 0x75),
    ("£", 0x06), ("*", 0x16), (";", 0x26), ("/", 0x36), ("right shift", 0x46), ("=", 0x56), ("up arrow", 0x66), ("home", 0x76),
    ("del", 0x07), ("return", 0x17), ("cursor right", 0x27), ("cursor down", 0x37), ("f1", 0x47), ("f3", 0x57), ("f5", 0x67), ("f7", 0x77),
    ("joy up", 0x80), ("joy down", 0x81), ("joy left", 0x82), ("joy right", 0x83), ("joy fire", 0x84),
    ("restore", 0xA0),
];

/// What the host sets: the matrix's eight lines, the joystick, a spare, RESTORE (a bit set is a key down),
/// another spare, then the two paddles as the VIC-I reads them, and two more spares.
pub type Keys = [u8; 16];
pub const NO_KEYS: Keys = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF];

/// A key by its name, forgivingly.
pub fn named(n: &str) -> Option<u8> {
    let l = n.trim().to_lowercase();
    let l = match l.as_str() {
        "" if n == " " => "space",
        "" if n.contains('\n') => "return",
        "spacebar" => "space",
        "enter" => "return",
        "ctrl" => "control",
        "delete" | "backspace" | "inst/del" => "del",
        "c=" | "cbm" | "logo" => "commodore",
        "left shift" | "lshift" => "shift",
        "rshift" => "right shift",
        "stop" | "runstop" | "run stop" | "esc" | "escape" => "run/stop",
        "clr" | "clr/home" => "home",
        "right" => "cursor right",
        "down" => "cursor down",
        "^" | "↑" | "arrow up" => "up arrow",
        "_" | "←" | "arrow left" => "left arrow",
        "joystick up" => "joy up",
        "joystick down" => "joy down",
        "joystick left" => "joy left",
        "joystick right" => "joy right",
        "joystick fire" | "fire" => "joy fire",
        s => s,
    };
    KEYS.iter().find(|k| k.0 == l).map(|k| k.1)
}

/// The key that types a character, and the one to hold with it, if any.
pub fn for_character(c: char) -> Option<(u8, Option<u8>)> {
    const SHIFT: u8 = 0x31;
    let plain = |s: &str| KEYS.iter().find(|k| k.0 == s).map(|k| (k.1, None));
    let shifted = |s: &str| KEYS.iter().find(|k| k.0 == s).map(|k| (k.1, Some(SHIFT)));
    match c {
        '\n' | '\r' => plain("return"),
        ' ' | '\t' => plain("space"),
        '\u{8}' | '\u{7f}' => plain("del"),
        '\u{1b}' | '\u{3}' => plain("run/stop"),
        'A'..='Z' => shifted(&c.to_ascii_lowercase().to_string()),
        '!' => shifted("1"),
        '"' | '“' | '”' => shifted("2"),
        '#' => shifted("3"),
        '$' => shifted("4"),
        '%' => shifted("5"),
        '&' => shifted("6"),
        '\'' | '‘' | '’' => shifted("7"),
        '(' => shifted("8"),
        ')' => shifted("9"),
        '<' => shifted(","),
        '>' => shifted("."),
        '?' => shifted("/"),
        '[' => shifted(":"),
        ']' => shifted(";"),
        'π' | '~' => shifted("up arrow"),
        '^' | '↑' => plain("up arrow"),
        '_' | '←' => plain("left arrow"),
        _ => plain(&c.to_string()),
    }
}

/// The Vic's code for a character: small letters are the ones without SHIFT, which it first shows as capitals.
pub fn petscii(c: char) -> Option<u8> {
    Some(match c {
        ' '..='@' | '[' | ']' => c as u8,
        'a'..='z' => c as u8 - 32,
        'A'..='Z' => c as u8 + 128,
        '£' => 0x5C,
        '^' | '↑' => 0x5E,
        '_' | '←' => 0x5F,
        'π' | '~' => 0xFF,
        '\n' | '\r' => 13,
        '\u{a0}' => 0xA0,
        _ => return None,
    })
}

/// How a printed character is kept in screen memory.
pub fn screen_code(p: u8) -> u8 {
    match p {
        0x00..=0x1F => p + 0x80,
        0x20..=0x3F => p,
        0x40..=0x5F => p - 0x40,
        0x60..=0x7F => p - 0x20,
        0x80..=0x9F => p + 0x40,
        0xA0..=0xBF => p - 0x40,
        0xFF => 0x5E,
        _ => p - 0x80,
    }
}

/// The graphics on the keys, as near as Unicode has them.
const GRAPHICS: &str = "─♠│─▔🭶▁⎢⎥╮╰╯└╲╱┌┐●▂♥▏╭╳○♣▕♦┼⡆│π◥ ▌▄▔▁▏▒▕⣤◤▐├▗└┐▂┌┴┬┤▎▍🮇🮂▀▃🭿▖▝┘▘▚";

/// A character on the screen, in the set with capitals and graphics or the one with small letters.
pub fn shown(code: u8, small: bool) -> char {
    match code & 0x7F {
        0 => '@',
        c @ 1..=26 => (c + if small { 96 } else { 64 }) as char,
        27 => '[',
        28 => '£',
        29 => ']',
        30 => '↑',
        31 => '←',
        c @ 32..=63 => c as char,
        c @ 0x41..=0x5A if small => c as char,
        c => GRAPHICS.chars().nth(c as usize - 64).unwrap_or('?'),
    }
}

/// The same for a printed character: nothing for one that only does something.
pub fn printed(p: u8, small: bool) -> Option<char> {
    match p {
        13 => Some('\n'),
        0..=31 | 128..=159 => None,
        _ => Some(shown(screen_code(p), small)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn characters() {
        assert_eq!(GRAPHICS.chars().count(), 64);
        assert_eq!((screen_code(b'A'), petscii('a'), petscii('A')), (1, Some(0x41), Some(0xC1)));
        assert_eq!((for_character('"'), named("Run/Stop"), named(" ")), (Some((0x70, Some(0x31))), Some(0x30), Some(0x40)));
        assert_eq!((shown(1, false), shown(0x81, true), printed(0xC1, true), shown(0x53, false)), ('A', 'a', Some('A'), '♥'));
    }
}
