#!/usr/bin/env node
// The browser's build, without a browser: every included program starts, draws, makes a sound,
// and does the same again from a saved state.
//
//   Tests/scripts/wasm.mjs WEBSITE [MODULE]
//
// WEBSITE is the site's folder, whose own loader (src/player) is used as it is.
import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const root = path.resolve(import.meta.dirname, "../..");
const [website, file = path.join(root, "build/wasm/vic.wasm")] = process.argv.slice(2);
if (!website) {
  console.error("Usage: Tests/scripts/wasm.mjs WEBSITE [MODULE]");
  process.exit(2);
}
const { Core } = await import(pathToFileURL(path.resolve(website, "src/player/core.js")));
const module = new WebAssembly.Module(fs.readFileSync(file));
const programs = path.join(root, "resources/programs");
const rom = new Uint8Array(fs.readFileSync(path.join(root, "resources/roms/vic.rom")));

let failed = 0;
for (const name of fs.readdirSync(programs).filter((f) => /\.(asm|bas)$/.test(f))) {
  try {
    const core = await Core.load(module, "vic_");
    for (const f of fs.readdirSync(programs, { recursive: true })) {
      const p = path.join(programs, f);
      if (fs.statSync(p).isFile()) core.files.put("programs/" + f, new Uint8Array(fs.readFileSync(p)));
    }
    const s = core.create((e) => core.with(rom, (p, n) => core.call("new", p, n, e)));
    core.command(s, "open", { path: "/programs/" + name });
    const hz = core.call("hz", s), frame = core.call("frame_cycles", s);
    // The picture and the sound of so many seconds, and what they come to.
    const run = (seconds, keys = []) => {
      const hash = crypto.createHash("sha256"), end = Number(core.call("now", s)) + seconds * hz, colours = new Set();
      let loudest = 0;
      while (Number(core.call("now", s)) < end) {
        const held = new Uint8Array(16).fill(0, 0, 12).fill(255, 12);
        for (const k of keys) held[k >> 3] |= 1 << (k & 7);
        core.with(held, (p) => core.call("keys", s, p));
        core.call("run", s, BigInt(frame));
        const n = core.call("audio", s, core.sound, 16384), sound = core.bytes(core.sound, n * 2).slice();
        for (const v of new Int16Array(sound.buffer)) loudest = Math.max(loudest, Math.abs(v));
        const picture = core.bytes(core.call("frame", s, core.scratch), 224 * 284 * 4).slice();
        for (const c of new Uint32Array(picture.buffer)) colours.add(c);
        hash.update(sound).update(picture);
      }
      return { hash: hash.digest("hex"), colours: colours.size, loudest };
    };
    run(5);
    // Fire, on the joystick: some of them wait for it.
    const played = [run(0.2, [8 * 8 + 4]), run(4), run(0.2, [8 * 8 + 4]), run(3)];
    assert.ok(Math.max(...played.map((p) => p.colours)) > 2, "it’s drawn something");
    assert.ok(Math.max(...played.map((p) => p.loudest)) > 500, "it makes a sound");
    const state = core.saveState(s), once = run(1);
    core.loadState(s, state);
    assert.equal(run(1).hash, once.hash, "the same again from a saved state");
    console.log(`pass  ${name}  (${Math.max(...played.map((p) => p.colours))} colours)`);
  } catch (e) {
    failed++;
    console.log(`FAIL  ${name}  ${e.message}`);
  }
}
process.exit(failed ? 1 : 0);
