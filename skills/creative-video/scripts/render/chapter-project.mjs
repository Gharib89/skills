// A chapter's own HyperFrames project, <run>/.cache/render/chapter-<n>/, which
// the render stage renders to that chapter's video: the root of only that
// chapter's scene hosts and its caption cues with every time counted from the
// chapter's first frame, no narration and no over.html (the one audio pass of
// the whole project carries every sound), a timing.js of that chapter's scenes
// on the same clock, a captions.html of its shifted cues, and hard links to the
// project's scene files and every file of its kit/ and assets/, so a scene's
// own script runs as it does in the whole.
import fs from "node:fs";
import path from "node:path";
import { hashFiles, walk } from "../gates/inputs.mjs";
import { readJson } from "../lib/json.mjs";
import { lockHash } from "../lib/tools.mjs";
import { FPS, written } from "./grid.mjs";
import { captionsHtml, r3, timingJs, timingScenes } from "./project.mjs";
import { captionsHost, host, rootHtml } from "./root.mjs";

export const chapterDir = (run, n) =>
  path.join(path.resolve(run), ".cache", "render", `chapter-${n}`);

// Writes chapter `n`'s folder afresh from the run's `timeline` and `voice` and
// returns `{ dir, seconds, key }`: `seconds` is the chapter's length on the
// grid, `key` the 16 hex digits of a hash over every file the folder loads (its
// index.html, timing.js, captions.html, its scene files, kit/ and the assets it
// uses, chapterKey), so a chapter render from it is reusable exactly while
// nothing it loads changed.
// The narration WAV and the HyperFrames CLI's own state are no input of a
// video-only render, and the lockfile hash stands for the HyperFrames engine.
export function writeChapter(run, { timeline, voice }, n) {
  const ch = timeline.chapters[n - 1];
  const { language } = readJson(run, "script.json");
  const proj = path.join(path.resolve(run), "project");
  const dir = chapterDir(run, n);
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(path.join(dir, "compositions"), { recursive: true });
  const frame = (t) => Math.round(t * FPS);
  const by = frame(ch.start);
  const seconds = written(frame(ch.end) - by);
  const scenes = timeline.scenes.filter((s) => ch.scenes.includes(s.id));
  // A cue joins the chapter by its frame: its start is rounded to the
  // millisecond, a chapter's start is not.
  const cues = timeline.cues
    .filter((c) => frame(c.start) >= by && frame(c.start) < frame(ch.end))
    .map((c) => ({
      ...c,
      start: r3(c.start - ch.start),
      end: r3(c.end - ch.start),
    }));

  // Hard links, never symlinks: HyperFrames 0.10 refuses a scene file a
  // symlink leads outside the project and serves no file through a linked
  // folder. A link is made to the file a project symlink points at, and a file
  // on another filesystem, where no hard link reaches, is copied.
  const link = (f) => {
    const to = path.join(dir, path.relative(proj, f));
    fs.mkdirSync(path.dirname(to), { recursive: true });
    try {
      fs.linkSync(fs.realpathSync(f), to);
    } catch (e) {
      if (e.code !== "EXDEV") throw e;
      fs.copyFileSync(f, to);
    }
  };
  for (const s of scenes) link(path.join(proj, "compositions", `${s.id}.html`));
  for (const folder of ["assets", "kit"])
    if (fs.existsSync(path.join(proj, folder)))
      walk(path.join(proj, folder)).forEach(link);
  fs.writeFileSync(
    path.join(dir, "timing.js"),
    timingJs(
      seconds,
      timingScenes(scenes, voice, (s) => written(frame(s.start) - by)),
    ),
  );
  fs.writeFileSync(
    path.join(dir, "compositions", "captions.html"),
    captionsHtml(cues, language),
  );
  fs.writeFileSync(
    path.join(dir, "index.html"),
    rootHtml({
      proj: dir,
      title: `${path.basename(path.resolve(run))} chapter ${n}`,
      language,
      total: seconds,
      hosts: [
        ...scenes.map((s) =>
          host(s.id, written(frame(s.start) - by), s.duration, 1, "graphics"),
        ),
        captionsHost(seconds),
      ],
      narration: false,
    }),
  );
  return { dir, seconds, key: chapterKey(dir, proj) };
}

// The 16 hex digits of the hash over the files a chapter folder loads. An asset
// counts for the chapters whose files name its path (`assets/<file>`), so a new
// one costs only the chapters that use it; one no file of the project names (a
// name a script builds at run time) counts for every chapter, since which
// chapter loads it cannot be read. The kit's sound.json is no input: the bed it
// names plays in the whole project's root alone, and a palette sound counts by
// the scene file naming it.
function chapterKey(dir, proj) {
  const outside = (root) => (f) =>
    !["assets", ".hyperframes"].includes(
      path.relative(root, f).split(path.sep)[0],
    ) && path.relative(root, f) !== path.join("kit", "sound.json");
  const names = (files) => {
    const text = files.map((f) => fs.readFileSync(f, "utf8")).join("\n");
    return (a) =>
      text.includes(path.posix.join("assets", ...a.split(path.sep)));
  };
  const own = walk(dir).filter(outside(dir));
  const inChapter = names(own);
  const inProject = names(walk(proj).filter(outside(proj)));
  const assets = path.join(dir, "assets");
  const used = fs.existsSync(assets)
    ? walk(assets).filter((f) => {
        const a = path.relative(assets, f);
        return a !== "narration.wav" && (inChapter(a) || !inProject(a));
      })
    : [];
  return hashFiles(dir, [...own, ...used].sort(), lockHash);
}
