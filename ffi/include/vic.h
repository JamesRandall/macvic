// The emulator core (Rust) as C: see ffi/src/lib.rs.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/// A VIC-20 with its debugger and rewind. Use it from one thread at a time.
typedef struct VicSession VicSession;

#define VIC_WIDTH 224
#define VIC_HEIGHT 284
#define VIC_THUMB_WIDTH 96
#define VIC_THUMB_HEIGHT 72

/// `roms` is BASIC, the KERNAL and the characters: 20K. NULL if they aren't right, with why in `error` (free it with vic_string_free).
VicSession *vic_new(const uint8_t *roms, size_t length, char **error);
void vic_free(VicSession *s);
void vic_string_free(char *s);
void vic_bytes_free(uint8_t *p, size_t length);

/// Runs for at most `cycles`: 0 it did, 1 a frame ended, 2 the debugger stopped it.
int32_t vic_run(VicSession *s, uint64_t cycles);
uint64_t vic_now(const VicSession *s);
/// Cycles a second, and in a frame: they're different for PAL and NTSC.
uint32_t vic_hz(const VicSession *s);
uint32_t vic_frame_cycles(const VicSession *s);
/// The last whole frame: 224 x 284, RGBA, until it next runs. Pixels are wide: 5/3 as wide as they're high in PAL, and 3/2
/// in NTSC, which has only the first 233 lines, with black after them.
const uint32_t *vic_frame(const VicSession *s, uint64_t *number);
/// Takes the sound made since last time: 44.1 kHz, left and right (the same). Says how many numbers.
size_t vic_audio(VicSession *s, int16_t *out, size_t max);
/// How loud each of the four voices (bass, alto, soprano and noise) has been since last time, 0 to 1.
void vic_levels(VicSession *s, float *out);

/// What's held down, in 16 bytes: the keyboard's eight lines, the joystick (up, down, left, right, fire), a spare, RESTORE
/// (a bit set is a key down), another spare, then paddles X and Y as the VIC-I reads them (0xFF if there aren't any), and two more spares.
void vic_keys(VicSession *s, const uint8_t *keys);
/// Bits: 0 tape running, 1 recording, 2 drive 8 busy, 3 drive 9, 4 writing, 5 typing, 6 a drive's motor, 7 loading.
uint32_t vic_lights(const VicSession *s);
/// Goes up whenever the disc in drive 0 or 1 is written to, or for 2 the cartridge.
uint64_t vic_disc_writes(const VicSession *s, uint32_t drive);
/// How many characters have ever been printed.
uint64_t vic_printed(const VicSession *s);

/// Everything else, as JSON: {"ok": …} or {"error": "…"}. With no session, the few that don't need one.
char *vic_command(VicSession *s, const char *name, const char *arguments);
void vic_peek(const VicSession *s, uint32_t address, uint8_t *out, size_t length);
bool vic_poke(VicSession *s, uint32_t address, const uint8_t *data, size_t length);

uint8_t *vic_save_state(VicSession *s, size_t *length);
/// NULL if it worked, or why not.
char *vic_load_state(VicSession *s, const uint8_t *data, size_t length);

/// A rewind snapshot's picture, and when it was.
uint64_t vic_thumbnail(const VicSession *s, size_t index, uint32_t *out);
char *vic_screen_text(const VicSession *s);
