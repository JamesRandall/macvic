//! The VIC-I: a 6561 in Europe's machines, or a 6560 in America's. It's the picture, four pixels a cycle, and
//! it also has the sound (which is in sound.rs) and the light pen and paddles.
//!
//! When it looks at its registers, and what a change to one does to a line that's being drawn, follows what
//! VICE's authors and the people on the Denial forum have measured.

use crate::state::{State, Sync};

/// The part of the picture a television shows. A 6560's has fewer lines, and the rest is black.
pub const WIDTH: usize = 224;
pub const HEIGHT: usize = 284;
pub const NTSC_HEIGHT: usize = 233;
const TOP: u16 = 28;

const fn rgb(c: u32) -> u32 {
    0xFF00_0000 | (c & 0xFF) << 16 | c & 0xFF00 | c >> 16
}
/// Its sixteen colours, as RGBA. The border and characters have only the first eight.
pub const PALETTE: [u32; 16] = [
    rgb(0x000000), rgb(0xFFFFFF), rgb(0xA8322B), rgb(0x68D6E0), rgb(0xA845B9), rgb(0x55B846), rgb(0x2E3BB9), rgb(0xDCDC58),
    rgb(0xC4702C), rgb(0xE8B478), rgb(0xE49490), rgb(0xA6EEF2), rgb(0xDD9CE6), rgb(0x9CE090), rgb(0x8E98EE), rgb(0xEDEBA2),
];
/// The same on a green screen.
pub fn green() -> [u32; 16] {
    PALETTE.map(|c| {
        let l = ((c & 255) * 30 + (c >> 8 & 255) * 59 + (c >> 16 & 255) * 11) / 100;
        0xFF00_0000 | (l * 60 / 255) << 16 | l << 8 | l * 40 / 255
    })
}

/// What it can see.
pub struct Memory<'a> {
    pub ram: &'a [u8],
    pub characters: &'a [u8],
    pub colour: &'a [u8],
}

#[derive(Clone, Copy, PartialEq)]
#[repr(u8)]
enum Area {
    Above,
    /// The screen's started, as soon as there's a line with an edge on it.
    Ready,
    Screen,
    Below,
}
#[derive(Clone, Copy, PartialEq)]
#[repr(u8)]
enum Fetch {
    Idle,
    Starting,
    Matrix,
    Shape,
    Done,
}

/// A character's line on its way to the screen.
#[derive(Clone, Copy, Default)]
struct Cell {
    on: bool,
    shape: u8,
    colour: u8,
}

pub struct Video {
    pub ntsc: bool,
    pub regs: [u8; 16],
    pub line: u16,
    pub cycle: u8,
    area: Area,
    fetch: Fetch,
    /// The line within the characters, and which row they are.
    pub row_line: u8,
    pub row: u8,
    /// Where it's got to in screen memory.
    pub pointer: u16,
    advance: u16,
    n: u8,
    columns: u8,
    next_columns: u8,
    rows: u8,
    was_blank: bool,
    blank: bool,
    /// The character it's just read, and its colour.
    code: u8,
    ink: u8,
    /// The last thing on its side of the data bus, and on colour memory's four bits: what's read from nowhere.
    pub bus: u8,
    pub high: u8,
    // Drawing.
    coming: [Cell; 2],
    cell: Cell,
    half: u8,
    drawn: [u8; 2],
    // The 6560 can interlace.
    interlaced: bool,
    field: bool,
    // The light pen.
    pen: bool,
    pen_taken: bool,
    pen_at: [u8; 2],
    pen_more: u8,
    pen_wait: u8,
    pub frame: Vec<u32>,
    drawing: Vec<u32>,
    pub palette: [u32; 16],
    pub frames: u32,
    pub frame_ready: bool,
}

impl Video {
    pub fn new(ntsc: bool) -> Video {
        Video {
            ntsc, regs: [0; 16], line: 0, cycle: 0, area: Area::Above, fetch: Fetch::Idle, row_line: 0, row: 0, pointer: 0, advance: 0, n: 0, columns: 0, next_columns: 0, rows: 0, was_blank: true, blank: true, code: 0, ink: 0, bus: 0xFF, high: 0xF,
            coming: Default::default(), cell: Cell::default(), half: 0, drawn: [0; 2], interlaced: false, field: false, pen: false, pen_taken: false, pen_at: [0; 2], pen_more: 0, pen_wait: 0,
            frame: vec![rgb(0); WIDTH * HEIGHT], drawing: vec![rgb(0); WIDTH * HEIGHT], palette: PALETTE, frames: 0, frame_ready: false,
        }
    }

    /// Cycles in a line, and lines in this frame.
    pub fn cycles(&self) -> u8 {
        if self.ntsc { 65 } else { 71 }
    }
    pub fn lines(&self) -> u16 {
        match (self.ntsc, self.interlaced, self.field) {
            (false, ..) => 312,
            (_, false, _) => 261,
            (_, _, false) => 263,
            _ => 262,
        }
    }
    pub fn tall(&self) -> bool {
        self.regs[3] & 1 != 0
    }

    #[inline(always)]
    pub fn cycle(&mut self, m: &Memory) {
        if self.area == Area::Above && self.regs[1] == (self.line >> 1) as u8 {
            self.area = if self.rows == 0 { Area::Below } else { Area::Ready };
        }
        self.cycle += 1;
        if self.cycle == self.cycles() {
            self.end_line();
        }
        if matches!(self.area, Area::Ready | Area::Screen) {
            if self.fetch == Fetch::Idle && self.regs[0] & 0x7F == self.cycle {
                (self.fetch, self.n, self.area, self.advance) = (Fetch::Starting, 4, Area::Screen, 0);
                self.columns = self.next_columns;
            }
            if self.area == Area::Screen && self.cycle == 0 {
                self.next_row();
            }
        }
        if self.cycle == 1 {
            self.next_columns = (self.regs[2] & 0x7F).min(if self.ntsc { 31 } else { 32 });
        } else if self.cycle == 2 && self.line == 0 {
            self.rows = self.regs[3] >> 1 & 0x3F;
        }
        if (self.line, self.cycle) == if self.ntsc { (self.lines() - 1, 62) } else { (0, 1) } {
            // A new frame, as it counts them. A pen that's still held to it goes again.
            self.pen_taken = false;
            if self.pen {
                self.pen_wait = 2;
            }
        }
        if self.pen_wait > 0 {
            self.pen_wait -= 1;
            if self.pen_wait == 0 {
                self.pen_now();
            }
        }
        let next = self.look(m);
        self.draw(next);
    }

    #[cold]
    fn end_line(&mut self) {
        self.was_blank = self.blank;
        self.cycle = 0;
        if self.area == Area::Screen {
            self.row_line += 1;
        }
        (self.fetch, self.blank) = (Fetch::Idle, true);
        self.line += 1;
        if self.line < self.lines() {
            return;
        }
        let wanted = self.ntsc && self.regs[0] & 0x80 != 0;
        if self.interlaced {
            self.field = !self.field && wanted;
            self.interlaced = wanted;
        } else {
            (self.interlaced, self.field) = (wanted, false);
        }
        (self.line, self.area, self.row, self.row_line, self.pointer, self.advance) = (0, Area::Above, 0, 0, 0, 0);
        std::mem::swap(&mut self.frame, &mut self.drawing);
        self.frames = self.frames.wrapping_add(1);
        self.frame_ready = true;
    }

    fn next_row(&mut self) {
        let height = if self.tall() { 16 } else { 8 };
        if self.row_line == height || self.row_line == height * 2 {
            self.row_line = 0;
            self.advance = if self.was_blank { 0 } else { self.columns as u16 };
            self.row += 1;
            if self.row == self.rows {
                self.area = Area::Below;
            }
        }
        self.pointer = self.pointer.wrapping_add(self.advance);
        self.advance = 0;
    }

    /// Where the processor would find one of its 14-bit addresses.
    pub fn address(a: u16) -> u16 {
        a & 0x1FFF | if a & 0x2000 == 0 { 0x8000 } else { 0 }
    }
    #[inline(always)]
    fn fetch(&mut self, m: &Memory, a: u16) -> (u8, u8) {
        let at = Video::address(a);
        let colour = m.colour[at as usize & 0x3FF] & 15;
        let v = match at >> 10 {
            0 | 4..=7 => m.ram[at as usize],
            32..=35 => m.characters[at as usize & 0xFFF],
            37 => colour | self.bus & 0xF0,
            // (Nobody's there, so it's whatever was there last.)
            _ => self.bus & (0xF0 | self.high),
        };
        (self.bus, self.high) = (v, colour);
        (v, colour)
    }

    #[inline(always)]
    fn look(&mut self, m: &Memory) -> Cell {
        match self.fetch {
            Fetch::Idle | Fetch::Done => {}
            Fetch::Starting => {
                self.n -= 1;
                if self.n == 0 {
                    self.columns = self.next_columns;
                    if self.columns > 0 {
                        (self.blank, self.fetch) = (false, Fetch::Matrix);
                    } else {
                        self.fetch = Fetch::Done;
                    }
                }
            }
            Fetch::Matrix => {
                let a = self.screen().wrapping_add(self.pointer).wrapping_add(self.n as u16);
                (self.code, self.ink) = self.fetch(m, a);
                self.fetch = Fetch::Shape;
            }
            Fetch::Shape => {
                let height = if self.tall() { 16u16 } else { 8 };
                let a = (self.regs[5] as u16 & 15) << 10;
                let a = a.wrapping_add(self.code as u16 * height + (self.row_line as u16 & (height >> 1 | 7)));
                let (shape, _) = self.fetch(m, a);
                self.n += 1;
                if self.row_line as u16 == height - 1 {
                    self.advance = self.n as u16;
                }
                self.fetch = if self.n >= self.columns { Fetch::Done } else { Fetch::Matrix };
                return Cell { on: true, shape, colour: self.ink };
            }
        }
        Cell::default()
    }
    /// Where the screen starts, in its own addresses.
    pub fn screen(&self) -> u16 {
        (self.regs[5] as u16 & 0xF0) << 6 | (self.regs[2] as u16 & 0x80) << 2
    }

    /// Four pixels: a new colour shows from the second of them, and reversing from the last.
    #[inline(always)]
    fn draw(&mut self, next: Cell) {
        let e = self.coming[0];
        self.coming = [self.coming[1], next];
        if e.on {
            (self.cell, self.half) = (e, 0);
        } else if self.half == 0 {
            self.half = 1;
        } else {
            self.cell.on = false;
        }
        let was = std::mem::replace(&mut self.drawn, [self.regs[14], self.regs[15]]);
        let now = self.drawn;
        // The first text's 24 pixels in, with its edge where the KERNAL puts it.
        let x = (self.cycle as usize).wrapping_sub(if self.ntsc { 6 } else { 13 }) * 4;
        let y = self.line.wrapping_sub(TOP) as usize;
        if x >= WIDTH || y >= HEIGHT {
            return;
        }
        let palette = &self.palette;
        let out = &mut self.drawing[y * WIDTH + x..][..4];
        if !self.cell.on {
            let (a, b) = (palette[was[1] as usize & 7], palette[now[1] as usize & 7]);
            out.copy_from_slice(&[a, b, b, b]);
            return;
        }
        let (c, shape) = (self.cell.colour, self.cell.shape << (self.half * 4));
        for (i, p) in out.iter_mut().enumerate() {
            let r = if i == 0 { was } else { now };
            let n = if c & 8 != 0 {
                match shape >> (6 - (i & 2)) & 3 {
                    0 => r[1] >> 4,
                    1 => r[1] & 7,
                    2 => c & 7,
                    _ => r[0] >> 4,
                }
            } else {
                let turned = if i == 3 { now[1] } else { was[1] } & 8 == 0;
                if (shape >> (7 - i) & 1 != 0) != turned { c & 7 } else { r[1] >> 4 }
            };
            *p = palette[n as usize];
        }
    }

    // MARK: The light pen

    pub fn light_pen(&mut self, down: bool) {
        if down && !self.pen {
            self.pen_wait = 1;
        }
        self.pen = down;
    }
    fn pen_now(&mut self) {
        if std::mem::replace(&mut self.pen_taken, true) || self.line == self.lines() - 1 && if self.ntsc { (30..63).contains(&self.cycle) } else { self.cycle > 1 } {
            return;
        }
        self.pen_at = [((self.cycle as u16 + 1) % self.cycles() as u16 * 2) as u8 + self.pen_more | 1, (self.raster() / 2) as u8];
        self.pen_more = 1;
    }

    // MARK: Registers

    /// The line, as it says it is: a 6560 counts them from the middle of ours, and its first and last are halves.
    pub fn raster(&self) -> u16 {
        if !self.ntsc {
            return self.line;
        }
        let t = self.line as u32 * 65 + self.cycle as u32 + 37;
        let part = t % 65 < 33;
        if self.interlaced {
            let y = (t / 65) as u16;
            return match self.field {
                false if y >= 263 => 0,
                true if y >= 262 => if part { 262 } else { 0 },
                _ => y,
            };
        }
        let y = (t / 65 % 261) as u16;
        if y == 0 && part { 261 } else { y }
    }
    pub fn peek(&self, r: u16) -> u8 {
        match r & 15 {
            3 => self.regs[3] & 0x7F | (self.raster() as u8) << 7,
            4 => (self.raster() >> 1) as u8,
            6 => self.pen_at[0],
            7 => self.pen_at[1],
            r => self.regs[r as usize],
        }
    }
    pub fn write(&mut self, r: u16, v: u8) {
        // (The raster, the pen and the paddles are only for reading.)
        if !matches!(r & 15, 4 | 6..=9) {
            self.regs[r as usize & 15] = v;
        }
    }

    /// Whether a state that's been loaded is one it could have been in.
    pub fn sound(&self) -> bool {
        self.cycle < self.cycles() && self.line < self.lines() && self.row_line < 64 && self.half < 2
    }
}

impl Sync for Cell {
    fn sync(&mut self, s: &mut State) {
        self.on.sync(s);
        self.shape.sync(s);
        self.colour.sync(s);
    }
}
impl Sync for Video {
    fn sync(&mut self, s: &mut State) {
        self.ntsc.sync(s);
        s.bytes(&mut self.regs);
        for x in [&mut self.line, &mut self.pointer, &mut self.advance] {
            x.sync(s);
        }
        let (mut a, mut f) = (self.area as u8, self.fetch as u8);
        for x in [&mut a, &mut f, &mut self.cycle, &mut self.row_line, &mut self.row, &mut self.n, &mut self.columns, &mut self.next_columns, &mut self.rows, &mut self.code, &mut self.ink, &mut self.bus, &mut self.high, &mut self.half, &mut self.pen_more, &mut self.pen_wait] {
            x.sync(s);
        }
        self.area = [Area::Above, Area::Ready, Area::Screen, Area::Below][a as usize & 3];
        self.fetch = [Fetch::Idle, Fetch::Starting, Fetch::Matrix, Fetch::Shape, Fetch::Done][f.min(4) as usize];
        for x in [&mut self.was_blank, &mut self.blank, &mut self.interlaced, &mut self.field, &mut self.pen, &mut self.pen_taken] {
            x.sync(s);
        }
        self.coming.sync(s);
        self.cell.sync(s);
        self.drawn.sync(s);
        self.pen_at.sync(s);
        self.frames.sync(s);
    }
}
