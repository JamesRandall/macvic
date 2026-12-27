//! The C API: see include/vic.h.
//!
//! A session isn't thread-safe: whoever has it uses it from one thread at a time.

use vic_core::rewind::THUMB;
use vic_core::session::{lone_command, Session};
use vic_core::video::{HEIGHT, WIDTH};
use vic_core::{inspect, Stop};
use serde_json::{json, Value};
use std::ffi::{c_char, CStr, CString};
use std::slice;

fn string(s: String) -> *mut c_char {
    CString::new(s.replace('\0', "")).unwrap().into_raw()
}

unsafe fn bytes<'a>(p: *const u8, n: usize) -> &'a [u8] {
    if p.is_null() || n == 0 { &[] } else { unsafe { slice::from_raw_parts(p, n) } }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_new(roms: *const u8, length: usize, error: *mut *mut c_char) -> *mut Session {
    match Session::new(unsafe { bytes(roms, length) }) {
        Ok(s) => Box::into_raw(Box::new(s)),
        Err(e) => {
            if !error.is_null() {
                unsafe { *error = string(e) };
            }
            std::ptr::null_mut()
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_free(s: *mut Session) {
    if !s.is_null() {
        drop(unsafe { Box::from_raw(s) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_string_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn vic_run(s: &mut Session, cycles: u64) -> i32 {
    match s.run(cycles) {
        Stop::Done => 0,
        Stop::Frame => 1,
        Stop::Debugger => 2,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn vic_now(s: &Session) -> u64 {
    s.vic.bus.now
}

#[unsafe(no_mangle)]
pub extern "C" fn vic_hz(s: &Session) -> u32 {
    s.vic.bus.hz()
}

#[unsafe(no_mangle)]
pub extern "C" fn vic_frame_cycles(s: &Session) -> u32 {
    s.vic.bus.video.lines() as u32 * s.vic.bus.video.cycles() as u32
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_frame(s: &Session, number: *mut u64) -> *const u32 {
    const { assert!(WIDTH == 224 && HEIGHT == 284 && THUMB.0 == 96 && THUMB.1 == 72) };
    unsafe { *number = s.vic.bus.video.frames as u64 };
    s.vic.bus.video.frame.as_ptr()
}

/// (There's one sound, so it's the same on both sides.)
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_audio(s: &mut Session, out: *mut i16, max: usize) -> usize {
    s.vic.bus.catch_up();
    let o = &mut s.vic.bus.sound.output;
    let n = o.len().min(max / 2);
    let out = unsafe { slice::from_raw_parts_mut(out, n * 2) };
    for (to, v) in out.chunks_exact_mut(2).zip(o.iter()) {
        to.fill(*v);
    }
    o.clear();
    n * 2
}

/// How loud each voice has been since last asked, 0 to 1.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_levels(s: &mut Session, out: *mut f32) {
    let l = std::mem::take(&mut s.vic.bus.sound.peaks);
    unsafe { std::ptr::copy_nonoverlapping(l.as_ptr(), out, 4) };
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_keys(s: &mut Session, keys: *const u8) {
    if let Ok(k) = unsafe { bytes(keys, 16) }.try_into() {
        s.input(k);
    }
}

/// Bits: 0 the tape's running, 1 it's recording, 2 drive 8, 3 drive 9, 4 a drive's writing, 5 typing, 6 a drive's motor, 7 something's loading.
#[unsafe(no_mangle)]
pub extern "C" fn vic_lights(s: &Session) -> u32 {
    let (c, b) = (&s.vic, &s.vic.bus);
    let d = [0, 1].map(|i| inspect::drive_lights(c, i));
    b.tape.running() as u32
        | ((b.tape.recording && b.tape.motor) as u32) << 1
        | (d[0].0 as u32) << 2
        | (d[1].0 as u32) << 3
        | ((d[0].2 || d[1].2) as u32) << 4
        | (b.is_typing() as u32) << 5
        | ((d[0].1 || d[1].1) as u32) << 6
        | (c.is_loading() as u32) << 7
}

#[unsafe(no_mangle)]
pub extern "C" fn vic_disc_writes(s: &Session, drive: u32) -> u64 {
    if drive == 2 {
        return s.vic.bus.cart.as_ref().map_or(0, |c| c.writes as u64);
    }
    s.vic.bus.drives.get(drive as usize).and_then(|d| d.disc.as_ref()).map_or(0, |d| d.writes)
}

#[unsafe(no_mangle)]
pub extern "C" fn vic_printed(s: &Session) -> u64 {
    s.vic.bus.printed_total
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_command(s: *mut Session, name: *const c_char, arguments: *const c_char) -> *mut c_char {
    let word = |p: *const c_char| if p.is_null() { String::new() } else { unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned() };
    let a: Value = serde_json::from_str(&word(arguments)).unwrap_or(Value::Null);
    let r = match unsafe { s.as_mut() } {
        Some(s) => s.command(&word(name), &a),
        None => lone_command(&word(name), &a),
    };
    string(match r {
        Ok(v) => json!({"ok": v}).to_string(),
        Err(e) => json!({"error": e}).to_string(),
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_peek(s: &Session, address: u32, out: *mut u8, length: usize) {
    s.peek(address, unsafe { slice::from_raw_parts_mut(out, length) });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_poke(s: &mut Session, address: u32, data: *const u8, length: usize) -> bool {
    s.write(address, unsafe { bytes(data, length) })
}

fn give(v: Vec<u8>, length: &mut usize) -> *mut u8 {
    *length = v.len();
    Box::into_raw(v.into_boxed_slice()) as *mut u8
}

#[unsafe(no_mangle)]
pub extern "C" fn vic_save_state(s: &mut Session, length: &mut usize) -> *mut u8 {
    give(s.vic.save_state(), length)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_bytes_free(p: *mut u8, length: usize) {
    if !p.is_null() {
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(p, length)) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_load_state(s: &mut Session, data: *const u8, length: usize) -> *mut c_char {
    match s.load_state(unsafe { bytes(data, length) }) {
        Ok(()) => std::ptr::null_mut(),
        Err(e) => string(e),
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn vic_thumbnail(s: &Session, index: usize, out: *mut u32) -> u64 {
    match s.rewind.snapshots.get(index) {
        Some(p) => {
            unsafe { std::ptr::copy_nonoverlapping(p.thumbnail.as_ptr(), out, THUMB.0 * THUMB.1) };
            p.at
        }
        None => 0,
    }
}

/// The screen as text. Free it with vic_string_free.
#[unsafe(no_mangle)]
pub extern "C" fn vic_screen_text(s: &Session) -> *mut c_char {
    string(inspect::screen_text(&s.vic).join("\n"))
}
