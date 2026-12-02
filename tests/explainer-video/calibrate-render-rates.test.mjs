// The maintainer render-rate calibration through its process door: a copy of
// render-rates.json, the canned backend, and the table it writes back.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { calls, fixture, skill, temps } from "./render-lib.mjs";
import { dest } from "../../skills/explainer-video/scripts/lib/tools.mjs";

const script = path.join(skill, "maintainer", "calibrate-render-rates.mjs");

// A fixture machine whose HyperFrames reads 9.9.9, and a copy of the table.
function machine(extra = {}) {
  const fx = fixture();
  const pkg = path.join(
    dest({ kind: "npm" }, fx.dirs),
    "node_modules",
    "hyperframes",
  );
  fs.mkdirSync(pkg, { recursive: true });
  fs.writeFileSync(
    path.join(pkg, "package.json"),
    JSON.stringify({ name: "hyperframes", version: "9.9.9" }),
  );
  const table = path.join(fx.tmp, "render-rates.json");
  fs.copyFileSync(path.join(skill, "render-rates.json"), table);
  const calibrate = (...args) =>
    spawnSync(process.execPath, [script, table, ...args], {
      env: { ...fx.env, ...extra },
      encoding: "utf8",
    });
  return { fx, table, calibrate };
}
const stack3d = { EXPLAINER_VIDEO_FAKE_GPU: "7.5" };
const read = (f) => JSON.parse(fs.readFileSync(f, "utf8"));
// A calibration renders four videos a run, so the cases that make the same
// call on the same machine read one run of it rather than each making their own.
const calibration = (runs) => {
  let made;
  return () => {
    if (!made) {
      const m = machine(stack3d);
      made = { ...m, r: m.calibrate("--runs", runs) };
    }
    return made;
  };
};
const oneRun = calibration("1");
const twoRuns = calibration("2");

test("calibration writes the five rates and the HyperFrames version it measured, and names that version in its output", () => {
  const { table, r } = oneRun();
  assert.equal(r.status, 0, r.stdout + r.stderr);
  const t = read(table);
  assert.equal(t.hyperframes, "9.9.9");
  // no ace-step row on this machine: its rate is not written
  assert.deepEqual(Object.keys(t.rates), [
    "base",
    "texture",
    "live3d",
    "gates",
    "score",
  ]);
  for (const v of Object.values(t.rates))
    assert.ok(Number.isFinite(v) && v >= 0, String(v));
  assert.match(
    r.stdout,
    /^calibrate-render: HyperFrames 9\.9\.9: base \S+, texture \S+, live3d \S+, gates \S+, score \S+ render s per video s$/m,
  );
});

test("every timed run renders its video afresh, for a flat, a textured, a scored and a live 3D video", () => {
  const { fx, r } = twoRuns();
  assert.equal(r.status, 0, r.stdout + r.stderr);
  // 4 videos x 2 runs: the render cache is cleared before each run, so the
  // timed work is the render, never a cache hit
  const videos = calls(fx).filter((c) => c.args.includes("looks"));
  assert.equal(videos.length, 8, JSON.stringify(videos.map((c) => c.args)));
  assert.equal(
    (r.stdout.match(/^calibrate-render \w+ run \d\/2: /gm) ?? []).length,
    8,
  );
  assert.equal(
    (r.stdout.match(/^calibrate-render scored run \d\/2: /gm) ?? []).length,
    2,
  );
});

test("every timed run cuts the critic's contact sheets afresh, so a rate carries that cost", () => {
  const { fx, r } = twoRuns();
  assert.equal(r.status, 0, r.stdout + r.stderr);
  // one sheet per scene: 3 + 3 + 3 + 4 scenes over the four videos, in each of 2 runs
  assert.equal(calls(fx, "sheet").length, 2 * (3 + 3 + 3 + 4));
});

// The ace-step row as setup leaves it: its stamp in the folder the render
// stage looks in for this machine's device.
async function installAce(fx) {
  const { catalogue, torchDevice } =
    await import("../../skills/explainer-video/scripts/lib/tools.mjs");
  const row = catalogue().find((r) => r.id === "ace-step");
  const device = torchDevice(+stack3d.EXPLAINER_VIDEO_FAKE_GPU);
  const d = dest(row, fx.dirs, device);
  fs.mkdirSync(d, { recursive: true });
  fs.writeFileSync(path.join(d, ".stamp"), "");
}

test("a machine without the ace-step row skips it by name, exits 0 and writes a table with no ace-step rate", () => {
  const { fx, table, r } = oneRun();
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(
    r.stdout,
    /^calibrate-render: ace-step skipped: the ace-step row is not installed \(\/explainer-video setup, asking for ace-step\)$/m,
  );
  assert.ok(!("aceStep" in read(table).rates));
  assert.equal(calls(fx, "aceStep").length, 0);
});

test("a machine with the ace-step row times it cold on every run and writes its rate", async () => {
  const { fx, table, calibrate } = machine(stack3d);
  await installAce(fx);
  const r = calibrate("--runs", "2");
  assert.equal(r.status, 0, r.stdout + r.stderr);
  // the score cache is cleared before each run, so each one builds the music
  assert.equal(calls(fx, "aceStep").length, 2);
  const { aceStep } = read(table).rates;
  assert.ok(Number.isFinite(aceStep) && aceStep >= 0, String(aceStep));
  assert.doesNotMatch(r.stdout, /ace-step skipped/);
  assert.match(r.stdout, /^calibrate-render acestep run 2\/2: /m);
  assert.match(r.stdout, /, score \S+, aceStep \S+ render s per video s$/m);
});

test("the live 3D lines name the stack scene's seconds, so its rate can be recomputed from the output", () => {
  const { r } = oneRun();
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(
    r.stdout,
    /^calibrate-render live3d run 1\/1: .* s of video, \d+(\.\d+)? s of it the stack scene$/m,
  );
  assert.doesNotMatch(r.stdout, /^calibrate-render (flat|textured) .*stack/m);
});

test("the stack scene's seconds are its voiced length, the amount the live 3D video grows over the textured one", () => {
  const { r } = oneRun();
  assert.equal(r.status, 0, r.stdout + r.stderr);
  const video = (name) =>
    Number(
      r.stdout.match(new RegExp(`${name} run .* over (\\S+) s of video`))[1],
    );
  const stack = Number(r.stdout.match(/, (\S+) s of it the stack scene/)[1]);
  // the closing hold moves from the last scene to the stack scene, so it is in
  // neither the growth nor the voiced length; the timeline's duration for the
  // stack scene, which adds it, is a second off
  assert.ok(
    Math.abs(stack - (video("live3d") - video("textured"))) < 0.2,
    `${stack} s against a growth of ${video("live3d") - video("textured")} s`,
  );
});

test("a measurement that cannot run leaves the table alone and says why", () => {
  // no NVIDIA card: the live 3D video is refused by the render stage
  const { table, calibrate } = machine();
  const before = fs.readFileSync(table, "utf8");
  const r = calibrate("--runs", "1");
  assert.equal(r.status, 1);
  assert.match(r.stderr, /^calibrate-render: .*live3d.*gpu-3d/m);
  assert.equal(fs.readFileSync(table, "utf8"), before);
});

test("a live 3D video with no voiced stack scene leaves the table alone and names the file and scene", () => {
  const { fx, table } = machine(stack3d);
  // A copy of the skill whose calibration names its stack scene otherwise, so
  // voice.json holds no scene `stack`
  const copy = fs.mkdtempSync(path.join(os.tmpdir(), "calibrate-nostack-"));
  temps.push(copy);
  fs.cpSync(skill, copy, { recursive: true });
  const file = path.join(copy, "maintainer", "calibrate-render-rates.mjs");
  fs.writeFileSync(
    file,
    fs
      .readFileSync(file, "utf8")
      .replace("## Scene stack ·", "## Scene pile ·"),
  );
  const before = fs.readFileSync(table, "utf8");
  const r = spawnSync(process.execPath, [file, table, "--runs", "1"], {
    env: { ...fx.env, ...stack3d },
    encoding: "utf8",
  });
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(r.stderr, /^calibrate-render: live3d: voice\.json: .*stack/m);
  assert.equal(fs.readFileSync(table, "utf8"), before);
});

test("calibration refuses a bad command line", () => {
  const { calibrate } = machine();
  for (const args of [
    ["--runs"],
    ["--runs", "0"],
    ["--runs", "two"],
    ["--x"],
  ]) {
    const r = calibrate(...args);
    assert.equal(r.status, 2, args.join(" "));
    assert.match(
      r.stderr,
      /^usage: node calibrate-render-rates\.mjs /,
      args.join(" "),
    );
  }
});
