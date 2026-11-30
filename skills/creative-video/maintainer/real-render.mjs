// Maintainer only: render short fixtures through the skill's own claims, timing,
// gates and render stages with real HyperFrames, and prove what the fake backend
// cannot: the delivered MP4 has exactly the frame grid's frames, three renders
// match frame for frame, two chapters rendered apart and joined by the chapter
// join have the sum of their frames and a chapter mark each, a plan of chapters
// rendered by the render stage from its chapter folders has the grid's
// frames, and eight hard
// gates (determinism, layout, caption band, anchors, script errors, must and
// avoid, sounds, joins) each fail a fixture built to fail them and pass the
// same fixture without the defect: layout also on a clip held at the key or
// the out sample only, script errors beside a timeline no element carries,
// must and avoid on a word a module script writes, sounds on a start a script
// moves, its passing twin a sound the script creates, which renders where the
// gates placed it, as does one a kit script loaded by src creates, joins on an
// Arabic word split into a box per letter in IBM Plex Sans Arabic. A digit run
// split the same way on a right-to-left line reaches the critic's checks.
// Contrast and reading have no real-render fixture.
//
//   node maintainer/real-render.mjs
//
// Needs the npm-packages, chrome and font:ibm-plex-sans-arabic rows installed
// (`node scripts/setup.mjs install`) and the ffmpeg row. The fixtures are run folders
// (real-render-lib.mjs) voiced by tones of whole frames. The whole's 122
// frames are 4.0666... s, which a grid writing its times rounded to the voice
// stage's 3 places instead of truncated would render as 123.
// stdout: `creative-real-render <check>: pass|fail: <detail>` per check, `gate
//         <name>` for each gate's fixture pair
// exit:   0 every check passed · 1 a check failed, or a stage or tool failed
//         with `creative-real-render: <why>` on stderr · 2 a tool row is
//         missing
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { HOLD } from "../scripts/lib/length.mjs";
import { stage } from "../scripts/lib/stage.mjs";
import { loadBackend, skill } from "../scripts/lib/tools.mjs";
import { chapterCheck, joinChapters } from "../scripts/render/chapters.mjs";
import { FPS, gridScenes } from "../scripts/render/grid.mjs";
import {
  authored,
  capture,
  differing,
  gatesPass,
  missingRows,
  runFolder,
  runStage,
  tone,
} from "./real-render-lib.mjs";

const NAME = "creative-real-render";
stage(NAME);
const WHOLE = [
  { id: "open", frames: 50 },
  { id: "close", frames: 42 },
];
const CHAPTERS = [
  { title: "First", scenes: [{ id: "first", frames: 41 }] },
  { title: "Second", scenes: [{ id: "second", frames: 34 }] },
];

let failed = 0;
const check = (name, ok, detail) => {
  if (!ok) failed++;
  console.log(`${NAME} ${name}: ${ok ? "pass" : "fail"}: ${detail}`);
};
const missing = missingRows();
if (missing.length) {
  console.error(
    `${NAME}: ${missing.join(", ")} not installed: run /creative-video setup`,
  );
  process.exit(2);
}

const work = fs.mkdtempSync(path.join(os.tmpdir(), `${NAME}-`));
process.on("exit", () => fs.rmSync(work, { recursive: true, force: true }));

const count = (file) =>
  +capture("ffprobe", [
    ...["-v", "error", "-count_frames", "-select_streams", "v:0"],
    ...["-show_entries", "stream=nb_read_frames", "-of", "csv=p=0", file],
  ]).trim();
const hashes = (file) =>
  capture("ffmpeg", [
    ...["-v", "error", "-i", file, "-map", "0:v", "-f", "framemd5", "-"],
  ])
    .split("\n")
    .filter((l) => l && !l.startsWith("#"))
    .map((l) => l.split(",").at(-1).trim());
const grid = (scenes) =>
  gridScenes(
    scenes.map((s) => s.frames / FPS),
    HOLD,
  ).total;

// The whole: its frame count against the grid, then two more renders against
// the first, frame for frame.
const whole = runFolder(work, "whole", WHOLE);
runStage("render/timing.mjs", whole);
gatesPass(whole);
const mp4 = runStage("render/render.mjs", whole);
const frames = count(mp4);
const want = grid(WHOLE);
check("frame count", frames === want, `${frames} frames vs the grid's ${want}`);
const first = hashes(mp4);
const diffs = [2, 3].flatMap((k) => {
  const d = differing(first, hashes(runStage("render/render.mjs", whole)));
  return d.length
    ? [
        `render ${k} differs at frame(s) ${d.slice(0, 10).join(", ")}${d.length > 10 ? ` and ${d.length - 10} more` : ""}`,
      ]
    : [];
});
if (first.length !== frames)
  diffs.unshift(`render 1 hashed ${first.length} of its ${frames} frames`);
check(
  "determinism",
  !diffs.length,
  diffs.join("; ") || `3 renders, ${first.length} frames each, identical`,
);

// Each chapter rendered on its own, the renders joined by the chapter join with
// one narration over the whole and a mark at each chapter's first frame.
const parts = CHAPTERS.map((c, k) => {
  const run = runFolder(work, `chapter-${k + 1}`, c.scenes);
  runStage("render/timing.mjs", run);
  gatesPass(run);
  return runStage("render/render.mjs", run);
});
const sizes = parts.map(count);
const sum = sizes.reduce((a, n) => a + n, 0);
let at = 0;
const chapters = CHAPTERS.map((c, k) => {
  const start = at / FPS;
  at += sizes[k];
  return { start, end: at / FPS, title: c.title };
});
const audio = path.join(work, "narration.wav");
fs.writeFileSync(audio, tone(sum));
const output = path.join(work, "chapters.mp4");
const backend = await loadBackend();
await joinChapters(backend, {
  parts,
  joined: path.join(work, "joined.mp4"),
  audio,
  chapters,
  output,
});
const joined = count(output);
check(
  "chapter join",
  joined === sum,
  `${joined} frames vs the parts' ${sizes.join(" + ")} = ${sum}`,
);
const [, got, wanted, marked] = chapterCheck(
  chapters,
  (await backend.ffprobe(output)).chapters,
);
check("chapter marks", marked, `${got} vs ${wanted}`);

// A plan of chapters rendered by the render stage itself, which renders each
// chapter from its own project folder (render/chapter-project.mjs), the path
// the separate runs above never take. A lone chapter may be under 2 minutes;
// its first scene draws its title, as the chapter titles gate asks.
const planned = runFolder(work, "planned", [
  {
    ...WHOLE[0],
    html: authored(
      WHOLE[0].id,
      '<div style="position:absolute;left:200px;top:200px;font:700 80px Inter,sans-serif;color:#fff">All</div>',
    ),
  },
  ...WHOLE.slice(1),
]);
const plan = path.join(planned, "script.json");
fs.writeFileSync(
  plan,
  JSON.stringify({
    ...JSON.parse(fs.readFileSync(plan, "utf8")),
    chapters: [
      { title: "All", focus: "the whole", scenes: WHOLE.map((s) => s.id) },
    ],
  }),
);
runStage("render/timing.mjs", planned);
gatesPass(planned);
const inChapters = count(runStage("render/render.mjs", planned));
check(
  "chaptered render",
  inChapters === want,
  `${inChapters} frames vs the grid's ${want}`,
);

// Six gates, each on a one-scene fixture built to fail it and the same fixture
// without the defect, layout twice more on a clip seen at one sample only and
// once on a full-width heading. A fixture's optional third part writes its
// files beside the scene. The gate line is read from the stage's stdout, since
// a red gate exits 1.
// Determinism's failing twin reads the wall clock.
const BOX =
  '<div id="b" style="position:absolute;left:160px;top:600px;width:200px;height:200px;background:#7cc"></div>';
const slide = (x) => `tl.to("#b", { x: ${x}, duration: 3, ease: "none" }, 0);`;
const line = (top, width = 1200) =>
  `<div id="l" style="position:absolute;left:200px;top:${top}px;width:${width}px;overflow:hidden;white-space:nowrap;font:700 60px Inter,sans-serif;color:#fff"><span>A line the viewer reads</span></div>`;
// The line clipped from `from` to `to` s only: the 4 s scene's key sample is
// at 2 s, its out at 3.967 s.
// A block heading spans the frame's width, its text where `align` puts it: the
// margin judges the glyphs, not the box.
const heading = (align) =>
  `<h1 style="margin:300px 0 0;text-align:${align};font:700 60px Inter,sans-serif;color:#fff">A heading the viewer reads</h1>`;
const clipped = (from, to) =>
  `tl.set("#l", { width: 200 }, ${from});` +
  (to ? ` tl.set("#l", { width: 1200 }, ${to});` : "");
// A module script that writes `word` into the line, the brief asking for
// "quantum": the probe must serve .mjs as JavaScript or the module never runs.
const MODULE = '<script type="module" src="kit/m.mjs"></script>';
const moduled = (word) => (run) => {
  fs.mkdirSync(path.join(run, "project", "kit"), { recursive: true });
  fs.writeFileSync(
    path.join(run, "project", "kit", "m.mjs"),
    `document.querySelector("#l span").textContent = "${word} line";\n`,
  );
  fs.writeFileSync(
    path.join(run, "brief.json"),
    JSON.stringify({ length: 0.2, must: ["quantum"] }),
  );
};
// Arabic text in the caption face an Arabic run's timing stage copies in, on a
// right-to-left line: `parts` each in a box of its own when `split`.
const rtl = (parts, split) =>
  `<section dir="rtl" style="position:absolute;left:200px;right:200px;top:300px;font:600 80px 'IBM Plex Sans Arabic';line-height:1.7;color:#fff"><p>${
    split
      ? parts
          .map((c) => `<span style="display:inline-block">${c}</span>`)
          .join("")
      : parts.join("")
  }</p></section>`;
// A code frame holding Arabic after an Arabic line, its own `dir` set by
// `attrs`.
const codeFrame = (attrs) =>
  rtl(["كتب"], false).replace("</p>", `</p><div${attrs}>print("مرحبا")</div>`);
// Scene one narrated "Scene scene.", so its first word is said twice. Written
// in the order the stages write them, so support.json and voice.json stay
// newer than the script.
const twice = (run) => {
  for (const [file, edit] of [
    ["script.json", (j) => (j.scenes[0].narration = ["Scene scene."])],
    ["support.json", (j) => (j.sentences[0].text = "Scene scene.")],
    ["voice.json", (j) => (j.scenes[0].words[1].text = "scene.")],
  ]) {
    const p = path.join(run, file);
    const j = JSON.parse(fs.readFileSync(p, "utf8"));
    edit(j);
    fs.writeFileSync(p, JSON.stringify(j));
  }
};
// A named timeline no element carries, which the probe must skip.
const EXTRA = 'window.__timelines["extra"] = gsap.timeline({ paused: true });';
const pairs = [
  {
    gate: "determinism",
    bad: [BOX, slide("Date.now() % 600")],
    good: [BOX, slide(600)],
    warn: "clock",
  },
  { gate: "layout", bad: [line(300, 200)], good: [line(300)] },
  {
    gate: "layout",
    name: "layout at key only",
    bad: [line(300), clipped(1.8, 2.2)],
    good: [line(300)],
  },
  {
    gate: "layout",
    name: "layout at out only",
    bad: [line(300), clipped(3.6)],
    good: [line(300)],
  },
  {
    gate: "layout",
    name: "layout on a full-width heading",
    bad: [heading("left")],
    good: [heading("center")],
  },
  { gate: "caption band", bad: [line(900)], good: [line(300)] },
  {
    gate: "anchors",
    bad: [BOX + line(300), 'tl.to("#b", { x: 300 }, at("one", "nosuchword"));'],
    good: [BOX + line(300), 'tl.to("#b", { x: 300 }, at("one", "Scene"));'],
  },
  {
    gate: "anchors",
    name: "anchors on a repeated word",
    bad: [
      BOX + line(300),
      'tl.to("#b", { x: 300 }, at("one", "Scene"));',
      twice,
    ],
    good: [
      BOX + line(300),
      'tl.to("#b", { x: 300 }, at("one", "Scene", 2));',
      twice,
    ],
    names: /repeated word, name its nth: "Scene" at 0\.00 s, \d+\.\d\d s vs /,
  },
  {
    gate: "script errors",
    bad: [line(300), 'throw new Error("no such element");'],
    good: [line(300)],
  },
  {
    gate: "script errors",
    name: "script errors beside an extra timeline",
    bad: [line(300), `${EXTRA} throw new Error("no such element");`],
    good: [line(300), EXTRA],
  },
  {
    gate: "must and avoid",
    name: "must and avoid in a module script",
    bad: [line(300) + MODULE, "", moduled("plain")],
    good: [line(300) + MODULE, "", moduled("quantum")],
  },
  {
    gate: "joins",
    language: "ar",
    bad: [rtl(["ك", "ت", "ب"], true)],
    good: [rtl(["ك", "ت", "ب"], false)],
    names: /"كتب" breaks its joins in IBM Plex Sans Arabic/,
  },
  {
    gate: "layout",
    name: "layout on a code frame in an Arabic run",
    language: "ar",
    bad: [codeFrame("")],
    good: [codeFrame(' dir="ltr"')],
    names: /Latin run not isolated in "print\("مرحبا"\)"/,
  },
];
let fixture = 0;
function gateOf(gate, [body, js, setup], language) {
  const run = runFolder(
    work,
    `gate-${++fixture}`,
    [{ id: "one", frames: 90, html: authored("one", body, js) }],
    language,
  );
  setup?.(run);
  runStage("render/timing.mjs", run);
  return { ...judged(gate, run), run };
}
function judged(gate, run) {
  const r = spawnSync(
    process.execPath,
    [path.join(skill, "scripts", "gates", "gates.mjs"), run],
    { encoding: "utf8", maxBuffer: 1 << 26 },
  );
  const m = r.stdout.match(
    new RegExp(`^gate ${gate}: (pass|fail): (.*)$`, "m"),
  );
  if (!m)
    throw new Error(
      `gates.mjs ${gate}: ${r.stdout.trim()}\n${r.stderr.trim()}`,
    );
  return { status: m[1], measured: m[2], out: r.stdout };
}
for (const { gate, name = gate, bad, good, warn, language, names } of pairs) {
  const [b, g] = [gateOf(gate, bad, language), gateOf(gate, good, language)];
  const warned = (r) => new RegExp(`^warn ${warn}:`, "m").test(r.out);
  check(
    `gate ${name}`,
    b.status === "fail" &&
      g.status === "pass" &&
      (!warn || (warned(b) && !warned(g))) &&
      (!names || names.test(b.measured)),
    `failing twin: ${b.measured}; passing twin: ${g.measured}`,
  );
}

// A digit run split into a box per digit on a right-to-left line reads right
// to left, which shaping cannot judge: it reaches the critic's checks.
const reversed = gateOf("joins", [rtl(["2", "0", "2", "6"], true)], "ar");
const stills = JSON.parse(
  fs.readFileSync(path.join(reversed.run, "gates.json"), "utf8"),
).gates.critic.stills;
const asked = JSON.parse(
  fs.readFileSync(path.join(reversed.run, stills, "checks.json"), "utf8"),
).one;
check(
  "critic checks",
  reversed.status === "pass" &&
    asked?.includes(
      '"2026": a Latin or digit run split into boxes, read right to left',
    ),
  `joins ${reversed.status}; checks: ${JSON.stringify(asked ?? [])}`,
);

// The sounds gate on a scene that starts 1.5 s in: a 2 kHz beep written at
// 0.3 s that the script moves to 1 s fails it, since the render plays 0.3 s;
// the beep the script creates at the scene's start plus 1 s passes every gate
// and renders there, its onset read from the MP4 above 1.5 kHz, where the
// 220 Hz narration is silent. So does the same beep created by a kit script
// the root loads by src, `kit` its text, which HyperFrames never scans (#1067).
// The beeps play at volume 0.1: at full volume a 2 kHz tone is louder than the
// narration and fails `effect level`.
function sounded(name, body, js, kit) {
  const run = runFolder(work, name, [
    { id: "lead", frames: 45 },
    {
      id: "two",
      frames: 90,
      html: authored(
        "two",
        BOX + body,
        `tl.to("#b", { x: 300, duration: 0.3 }, 1); ${js}`,
      ),
    },
  ]);
  fs.mkdirSync(path.join(run, "project", "assets"), { recursive: true });
  fs.writeFileSync(
    path.join(run, "project", "assets", "beep.wav"),
    tone(9, 2000),
  );
  // The beep's licence record, which the licence gate asks of every sound.
  fs.mkdirSync(path.join(run, "project", "kit"), { recursive: true });
  fs.writeFileSync(
    path.join(run, "project", "kit", "sound.json"),
    JSON.stringify({
      palette: [
        {
          event: "ding",
          query: "beep",
          source: "fixture",
          file: "assets/beep.wav",
          licence: "CC0-1.0",
        },
      ],
    }),
  );
  if (kit)
    fs.writeFileSync(path.join(run, "project", "kit", "20-beep.js"), kit);
  runStage("render/timing.mjs", run);
  return run;
}
const moved = judged(
  "sounds",
  sounded(
    "sounds-moved",
    '<audio id="ding" src="assets/beep.wav" data-start="0.3" data-duration="0.3"></audio>',
    'document.querySelector("#ding").dataset.start = 1;',
  ),
);
// A created beep reusing the written one's id, at the same 1 s, is the
// created one the render never plays.
const reused = judged(
  "sounds",
  sounded(
    "sounds-reused",
    '<audio id="ding" src="assets/beep.wav" data-start="1" data-duration="0.3"></audio>',
    `const ding = document.createElement("audio");
    ding.id = "ding";
    ding.src = "assets/beep.wav";
    ding.dataset.start = 1;
    document.querySelector('[data-composition-id="two"]').append(ding);`,
  ),
);
const created = sounded(
  "sounds-created",
  "",
  `const ding = document.createElement("audio");
    ding.id = "ding";
    ding.src = "assets/beep.wav";
    ding.dataset.start = window.TIMING.scenes.two.start + 1;
    ding.dataset.duration = 0.3;
    ding.dataset.volume = 0.1;
    document.querySelector('[data-composition-id="two"]').append(ding);`,
);
const kitted = sounded(
  "sounds-kit",
  "",
  'window.beep("two", "ding", window.TIMING.scenes.two.start + 1);',
  `window.beep = (scene, id, start) => {
  const ding = document.createElement("audio");
  ding.id = id;
  ding.src = "assets/beep.wav";
  ding.dataset.start = start;
  ding.dataset.duration = 0.3;
  ding.dataset.volume = 0.1;
  document.querySelector('[data-composition-id="' + scene + '"]').append(ding);
};
`,
);
// The beep's onset in a run's MP4, once every gate passed. Two high-passes
// bring the 220 Hz narration under -40 dB, one does not, so the first sound
// left is the 2 kHz beep.
function onset(run) {
  gatesPass(run);
  return spawnSync(
    "ffmpeg",
    [
      ...["-hide_banner", "-i", runStage("render/render.mjs", run)],
      ...[
        "-af",
        "highpass=f=1500,highpass=f=1500,silencedetect=n=-40dB:d=0.05",
      ],
      ...["-f", "null", "-"],
    ],
    { encoding: "utf8" },
  ).stderr.match(/silence_end: ([\d.]+)/)?.[1];
}
const placed =
  JSON.parse(fs.readFileSync(path.join(created, "timeline.json"))).scenes[1]
    .start + 1;
check(
  "gate sounds",
  moved.status === "fail" &&
    /starts at 0.3 s in its scene file and 1 s after its script ran/.test(
      moved.measured,
    ),
  `failing twin: ${moved.measured}; passing twin: every gate passes`,
);
check(
  "gate sounds on a reused id",
  reused.status === "fail" &&
    /is created by its script with an id another <audio> carries/.test(
      reused.measured,
    ),
  reused.measured,
);
for (const [name, run, beep] of [
  ["sound onset", created, "the created beep"],
  ["kit sound onset", kitted, "the beep a kit script created"],
]) {
  const heard = onset(run);
  check(
    name,
    heard !== undefined && Math.abs(+heard - placed) <= 1 / FPS,
    `${beep} starts at ${heard ?? "no"} s in the MP4 vs ${placed} s placed`,
  );
}
process.exit(failed ? 1 : 0);
