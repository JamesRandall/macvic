# MacVic on Linux

MacVic builds on Linux from the same package as on the Mac: the same core,
the same app logic, and a GNOME user interface (GTK 4 and libadwaita) in
place of SwiftUI and AppKit. It's developed on Ubuntu 26.04 (GTK 4.22,
libadwaita 1.9, SDL 3.4, GStreamer 1.28, Swift 6.4).

```sh
scripts/linux-deps.sh                        # the packages to build against (Ubuntu and Debian)
PROFILE=quick scripts/build-core.sh          # the core
swift build && .build/debug/MacVic
scripts/install-linux.sh                     # builds it optimised and installs it in ~/.local (--uninstall)
```

The installed app lives in `PREFIX/lib/macvic`, with `macvic-mcp`,
`macvic-cli`, the ROMs, its programs and its licences, linked from `PREFIX/bin`. Its
desktop entry, icon, file types and AppStream details are in
`PREFIX/share`. Swift's own libraries are linked in, so it runs without
Swift; GTK, libadwaita, SDL and GStreamer are the system's. Its files are in
`~/.local/share/MacVic`, where the Mac has `~/Library/Application
Support/MacVic`; states and saves are the same on both.

## Releases

When a release is published on GitHub, `.github/workflows/release-linux.yml`
runs `scripts/package-linux.sh VERSION` on Ubuntu 26.04, for Intel and Arm,
and attaches what it makes beside the Mac's disk image:

| File | For |
|---|---|
| `macvic_VERSION_amd64.deb`, `_arm64.deb` | Ubuntu and Debian: apt installs what it depends on |
| `MacVic-VERSION-linux-x86_64.tar.xz`, `-aarch64` | Other distributions: unpacked, `./install.sh` |

Run by hand (Actions ▸ Linux release ▸ Run workflow, with the tag), it makes
them again and replaces those attached. The script also runs here, into
`.build/releases/VERSION/linux`.

## How the code divides

| | |
|---|---|
| `core/`, `ffi/`, `cli/`, `Tools/` | Both |
| `Apps/VicKit` | Both; `Linux/` has a `CGImage` of its own, a PNG encoder, LZ4 in Apple's container and the printed page in Cairo |
| `Apps/MacVic/Services`, `Library`, `Debugger/DebuggerModel.swift` | The app's logic: both |
| `Apps/MacVic/UI`, `Audio`, `Rendering`, the rest of `Debugger` | The Mac's interface |
| `Apps/MacVic/Linux` | The Linux interface |
| `Apps/System` | GTK, SDL, GStreamer, Cairo and zlib, through pkg-config |

`Package.swift` picks between them by the platform it's built on. The shared
code asks for what only the platform can do through `Platform`: files to
open and save, the clipboard, pictures, the Trash. Where a type's named by
the shared code but each has its own, it goes by the same name on both:
`Renderer`, `AudioOutput`, `VideoRecorder`, `InputCenter`, `Updates`.

In `Apps/MacVic/Linux`:

- `App.swift`: the application, its windows, and every command and shortcut (`Commands`), which the menus are made from.
- `GTK/`: a thin Swift layer over GTK and libadwaita. GTK owns the widgets, and a wrapper just points at one. `track { … }` runs a closure again whenever the `@Observable` state it reads changes, for as long as the widget lives.
- `Services/`: the picture (the Mac's Metal shader, in GLSL), sound and controllers (SDL), recordings (GStreamer), printing, keys, and stand-ins for the few parts of Foundation that Linux hasn't got.
- `UI/`, `Debugger/`: the windows.

## What's different from the Mac

- **Shortcuts** use Alt where the Mac uses ⌘, as Ctrl is the Vic's CTRL: Alt+O, Alt+P, and Alt+Shift+H for Hardware. ⌥⌘ is Alt+Ctrl (menu ▸ Keyboard Shortcuts). They're left Alt's.
- **Keys.** The Commodore key is right Ctrl, and right Alt, where that isn't AltGr (it's ⌥ on the Mac). CTRL is left Ctrl, or Tab. F1 to F8 are the Vic's in its window; the Debugger's window has F5 to F9 for its steps. F11 is full screen, as Esc is RUN/STOP.
- **ROMs** are chosen as files or as a folder, with a button for each, as GTK has a dialog for each. Dropping takes either.
- **The toolbar** can't be rearranged. What isn't in it is in the menu.
- **Printing** is with GTK's print dialog, and the paper's drawn with Cairo.
- **Files and folders** are asked for separately by the library too. Copying several files off a disc asks where for one after another.
- **Updates.** There's no Sparkle, and nothing installs itself. Once a day the app asks GitHub for the latest release, and shows a notification if it's newer, which opens its page; Settings ▸ General turns that off. Check for Updates asks there and then.

## Testing it where no one sees

`scripts/linux-headless.sh` runs a private GNOME Shell with no screen:

```sh
scripts/linux-headless.sh macvic-test &
eval "$(scripts/linux-headless.sh --env macvic-test)"
SDL_AUDIODRIVER=dummy MACVIC_SELFTEST=/tmp/out .build/debug/MacVic
```

The app goes through its own windows, with settings and files apart from
yours, and leaves a picture of each and `results.txt` in the folder.
