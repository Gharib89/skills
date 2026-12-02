// The synthesised scores one test file's render runs share. Synthesis was most
// of the CPU these tests spend (#1463), and the cases mostly render the same
// script, so each run starts with the scores earlier runs made already in its
// own .cache/score/. The render stage keys a score by its timings, roles,
// seed, level and the engine's source, so a score found there is the one it
// would have made. Only a synthesised score, whose record names its preset, is
// shared: an ACE-Step score's cases count the backend's calls.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

let store;

// <run dir> <stage>: the stage's result, run with the shared scores seeded
// into the run's score cache and the run's new synthesised scores kept. A run
// folder that does not exist is left so: a case asserts render writes nothing.
export function withScores(dir, run) {
  if (!fs.existsSync(dir)) return run();
  store ??= fs.mkdtempSync(path.join(os.tmpdir(), "explainer-scores-"));
  const cache = path.join(dir, ".cache", "score");
  fs.mkdirSync(cache, { recursive: true });
  for (const f of fs.readdirSync(store))
    if (!fs.existsSync(path.join(cache, f)))
      fs.copyFileSync(path.join(store, f), path.join(cache, f));
  const r = run();
  if (!fs.existsSync(cache)) return r;
  for (const f of fs.readdirSync(cache)) {
    if (!f.endsWith(".json") || fs.existsSync(path.join(store, f))) continue;
    const key = f.slice(0, -".json".length);
    const wav = path.join(cache, `${key}.wav`);
    const meta = JSON.parse(fs.readFileSync(path.join(cache, f), "utf8"));
    if (!("preset" in meta) || !fs.existsSync(wav)) continue;
    fs.copyFileSync(wav, path.join(store, `${key}.wav`));
    fs.copyFileSync(path.join(cache, f), path.join(store, f));
  }
  return r;
}

process.on("exit", () => {
  if (store) fs.rmSync(store, { recursive: true, force: true });
});
