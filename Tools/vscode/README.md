# MacVic: VIC-20 debugger

Debug 6502 programs from VS Code, running in [MacVic](../../README.md)'s window.

Open an `.asm` file and press F5: MacVic assembles it, with its includes, and starts it. Or with a configuration like this in `launch.json`:

```json
{ "type": "macvic", "request": "launch", "name": "Run", "program": "${workspaceFolder}/main.asm" }
```

To debug something built by another assembler, make `program` the PRG, disc or cartridge and `symbols` its symbol file (VICE, ACME, 64tass, ca65 or KickAssembler). `"request": "attach"` joins whatever's running in the window.

There are breakpoints on lines, labels, instructions and data, with conditions, counts and log messages; stepping back and running backwards, over the last minute; registers (which you can change), BASIC's variables, memory and disassembly. What the program prints (`OPEN 4,4` and `PRINT#4`) is in the Debug Console.

To install it from here: `npx @vscode/vsce package` in this folder, then *Install from VSIX…* in VS Code.
