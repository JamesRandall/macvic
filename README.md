# MacVic

A Commodore VIC-20 for your Mac, or for Linux: a native app in Swift for each (SwiftUI and Metal, or GTK 4 and libadwaita), around an emulator in Rust.

![The welcome screen](docs/welcome.jpg)

- **The machine.** The 6502 with its undocumented instructions, a PAL or NTSC VIC-I and both VIAs, all timed to the cycle. Expand its memory by 3K, 8K, 16K, 24K or 35K, or any mix of blocks; MacVic works out what each program needs, and you can overrule it. Plug in a second disc drive, a printer, paddles or a light pen.
- **Tapes, discs, cartridges and the rest.** TAP, T64, D64, D71, D81, G64, CRT, raw cartridge images (`.a0`, `.20`, `.40`, `.60` and so on, alone or in sets), PRG, P00, BASIC as text or tokens and 6502 source, or a ZIP of any. They start themselves, and load in seconds. Record to new tapes; what's saved to a disc goes into its file, and the disc window copies files in and out.
- **The Game Library.** Your own games, four programs written for MacVic, and a list of 25 classics to look out. No commercial games are included.
- **Rewind**, save states, screenshots and movies.
- **The debugger.** Goes forwards and backwards, through 6502, your source or BASIC. Breakpoints on code, memory, interrupts, crashes, lines of the picture and lines of BASIC, with conditions and log messages; a profiler and a trace; the hardware's insides, with voices you can silence; and the screen and characters taken apart.
- **BASIC.** Edit the program in the Vic in a window of its own, and watch its variables.
- **Agents and editors.** An MCP server and a debug adapter, for the Vic in the window or a hidden one.

![The included demo, Skyline](docs/console.jpg)

*Skyline*, above, runs on a Vic with nothing plugged in: its raster bars, scroller, town and tune fit in the 3,583 bytes there are for a program. So do *Lamplighter*, a game, and *Quilt*, in BASIC. *Ripples* wants 24K more.

![The debugger](docs/debugger.png)

## ROMs

Commodore's ROMs aren't free, so they aren't here. MacVic comes with free ones instead:

- **BASIC** is Microsoft's own 6502 BASIC, which they published in 2025, fitted to the Vic. It's the whole of BASIC V2, with the same tokens, variables and page zero.
- **The KERNAL** was written for MacVic, from what's published about the machine. Commodore's was never looked at.
- **The characters** are from the [MEGA65 Open ROMs](https://github.com/MEGA65/open-roms).

What they can't do:

- The documented calls, vectors and variables are where they should be, but the code between them is different. Programs that jump into the middle of Commodore's, or count on how long it takes, won't work.
- There's no RS-232.
- The tape's routines don't run on interrupts, so programs that load from tape with tricks of their own may not work.
- The letters are a slightly different shape.

If you have your own Vic's ROMs, drop them on *Machine ▸ ROMs*, in files with any names, and MacVic knows them by what's in them. With a 1541's as well, it emulates the whole drive, for discs with fast loaders of their own.

## Building

It needs macOS 26, Xcode 26 or later and Rust.

```sh
scripts/build-app.sh          # build/MacVic.app
DEV=1 scripts/build-app.sh    # quicker to build, a little slower to run
scripts/build-wasm.sh         # the core for browsers, build/wasm/vic.wasm
```

If the build says `actool isn't working`, run `xcodebuild -runFirstLaunch` once. Until then the app has a plain icon, not a layered one.

### On Linux

MacVic is a GNOME app on Linux, with the same core, library, debugger and agent tools. Releases have a `.deb` for Ubuntu and Debian (26.04's libraries or later) and a `.tar.xz` with an installer for others, for Intel and Arm. To build it you need Swift 6.2, Rust, GTK 4 and libadwaita:

```sh
scripts/linux-deps.sh           # what it builds against
scripts/install-linux.sh        # builds it, and installs it in ~/.local
```

Shortcuts use Alt where this page has ⌘, as Ctrl is the Vic's. [docs/linux.md](docs/linux.md) has the rest.

## Keys

Type as you always do; or, in Settings, have each key where it was on a Vic. The Commodore key is Option, RUN/STOP is Escape, and RESTORE is Page Up or F12. ⌘J makes the cursor keys and Space a joystick; game controllers just work. ⌘V types what's on the clipboard, and ⌘C copies the words on the screen.

On Linux, the Commodore key is right Ctrl (and right Alt, where that isn't AltGr), CTRL is Ctrl, and left Alt does what ⌘ does here.

## Agents, and VS Code

```sh
claude mcp add macvic -- /Applications/MacVic.app/Contents/MacOS/macvic-mcp --attach
```

*MCP ▸ Connect an AI Agent…* has this with the right path. Without `--attach`, the server has a hidden Vic of its own. The VS Code extension is in [Tools/vscode](Tools/vscode).

## What's where

| | |
|---|---|
| `core` | The emulator, debugger, assembler and file formats. No clocks, threads or windows: the same input always gives the same result |
| `ffi`, `Apps/VicKit` | The core for C, and that for Swift |
| `cli` | `macvic-cli`, for scripts: runs things, takes pictures, lists BASIC, looks in tapes and discs |
| `Apps/MacVic` | The app; its Linux interface is in `Linux/` |
| `Apps/System` | The libraries it uses on Linux |
| `Tools/VicAgent`, `Tools/macvic-mcp` | The MCP server and debug adapter |
| `resources/programs` | The included programs |
| `resources/roms` | The free ROMs, with the source of BASIC and the KERNAL |

## Testing

```sh
cargo test --release --workspace
swift test
Tests/scripts/agents.py mcp .build/debug/macvic-mcp resources/programs/Skyline.asm    # and dap
MACVIC_SELFTEST=/tmp/test build/MacVic.app/Contents/MacOS/MacVic    # results.txt, and a picture of each window
Tests/scripts/wasm.mjs ../website    # the browser's build, with the website's own loader
```

Four public suites say how well it's doing:

- [SingleStepTests' 6502 tests](https://github.com/SingleStepTests/65x02): all 2,560,000 pass, cycle by cycle. A sample of them is included; `MACVIC_SINGLESTEP` says where the rest are.
- [Klaus Dormann's functional test](https://github.com/Klaus2m5/6502_65C02_functional_tests), which is included, and his decimal test pass.
- Wolfgang Lorenz's suite, in VICE's collection: all 222 programs that are about the processor pass. The other 81 are about a different computer's chips.
- [VICE's VIC-20 test programs](https://svn.code.sf.net/p/vice-emu/code/testprogs), which `MACVIC_VICE_TESTS` says where to find: all 69 that judge themselves pass. Of the rest, 2 are meant to fail, 16 need a person to look, and 3 need hardware MacVic hasn't got.

## What it doesn't do yet

- **Without a 1541's ROM**, MacVic answers for the drive itself. Loading, saving, commands and reading blocks work, but not REL files, nor programs that send the drive code of their own.
- **Drives** are 1541s to a program: D71 and D81 discs work only when MacVic's answering for the drive.
- **Cartridges** are plain ones, Mega-Cart, Behr Bonz, Vic Flash Plugin, UltiMem and Final Expansion 3. Others are turned down.
- **The picture**, if a program moves it halfway through a row of characters, may be a line out from the real one's below that.
- States can't be swapped with other emulators.

## Licensing

This project is publicly distributed under the GNU General Public License, version 3 or later.

James Randall, as copyright holder, retains the right to distribute and license his original code under alternative terms, including incorporation into proprietary commercial products published under the Playable Things brand.

Third-party components remain subject to their respective licences. This statement does not alter the rights granted to recipients under the GNU General Public License.

GPL 3. BASIC is © Microsoft, under the MIT licence, and the characters are the Open ROMs project's, under the LGPL 3: see [Licences](Licences). [VICE](https://vice-emu.sourceforge.io)'s source settled several questions of timing.
