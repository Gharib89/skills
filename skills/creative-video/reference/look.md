# Look at it

## Contents

- [A reference picture](#a-reference-picture)
- [The stills review](#the-stills-review)
- [Chapter 1's stills](#chapter-1s-stills)
- [The delivery note](#the-delivery-note)

`<skill>` and `<run>` are as in [SKILL.md](../SKILL.md), whose steps these
sections serve.

## A reference picture

A sketch, screenshot or clip the person gives to show how the video should
look or run is a **reference**: read it for layout, order and mood, not for
colours. Material that shows the person's brand goes to
[brand.md](brand.md) instead, and a picture that is both goes to both. When
nothing says which it is, it is a reference.

1. Copy each picture into `<run>/reference/`. From a clip, save stills there
   instead, one at each change of picture
   (`ffmpeg -ss <seconds> -i <clip> -frames:v 1 <run>/reference/<name>.png`).
2. Open each one with Read before you write the directions.
3. Write in `SPEC.md`, one line per picture, what the video takes from it: what
   sits where, what follows what, the mood. A drawn box or arrow is a
   placement to follow, not a style to copy.

Each chapter author opens the same pictures from `<run>/reference/`.

## The stills review

Run it on the scenes just authored: the whole video, chapter 1 of a video in
chapters, or one later chapter.

1. **Check.** `node <skill>/scripts/hf.mjs <run> check --json` until it
   reports no errors.
2. **Sheets.** `node <skill>/scripts/hf.mjs <run> snapshot --review --json`.
   For a later chapter, or a second look, add `--composition <id>` and run it
   once per scene: without it the whole film is reviewed again, and `--review`
   refuses `--range`. Copy the files each run lists in `review.sheets` to a
   folder of their own, `<run>/.cache/review/sheets/<name>/`, and use the
   copies: HyperFrames may delete an older snapshot once the project changes.
   Describe each frame as a stranger would. With a brand, hold each logo
   against `brand.json`'s file, its colours unchanged.
3. **Review.** Dispatch one subagent with `<skill>/agents/stills-reviewer.md`
   as its prompt, `{sheets}` every copied sheet, `{notes}`
   `<run>/.cache/review/stills-notes.md` (`stills-notes-ch<n>.md` for a later
   chapter), and nothing else from the run.
4. **Fix.** Hold each note, the reviewer's and your own, against the frame it
   names before you act on it:
   - A note the frame does not bear out is rejected: write it in
     `DELIVERY.md` with what the frame shows.
   - A **P0** the frame bears out is fixed. No reason in `SPEC.md` excuses it.
   - A default is fixed, unless `SPEC.md` already gave the reason it stays
     before this review. Never add the reason now to keep it.
   - A **P1** is fixed, or `DELIVERY.md` says why it stays.
5. **Second look.** With no P0 fixed, snapshot what changed, look at it
   yourself, and the review is over. After any P0 fix, run steps 1 and 2 on
   the scenes the fixes changed (every scene a kit change reaches), then
   dispatch one new subagent, never the first reviewer, with the same prompt,
   those sheets alone and a notes file of its own (`stills-notes-2.md`,
   `stills-notes-ch<n>-2.md`). Tell it nothing of the first review. Treat its
   notes as step 4 does, and check each fix on a snapshot yourself. In
   `DELIVERY.md`, list what is left as **still weak**, and each P0 fixed now
   as fixed with no fresh look after it. There is no third round.

## Chapter 1's stills

A chapter author matches chapter 1's picture, so its `{stills}` is a list of
image paths:

- **Attended:** the stills the person approved. In the approved
  `<run>/board/<n>.json`, take `stills.in`, `stills.key` and `stills.out` of
  each entry of `scenes`, each path relative to `<run>/board/`.
- **Unattended:** chapter 1's review sheets, as it stands once its review is
  over. When anything was fixed after a sheet was taken, take the sheets again
  (step 2 of the review, no reviewer) and list only the new ones: an older
  sheet still shows the fault.

## The delivery note

`<run>/DELIVERY.md` keeps what earlier steps wrote in it and says:

- the concept and why it was picked;
- any brand, with what was fetched and from where, as `CREDITS.md`'s
  `## Brand` lists it;
- what was measured, quoting the render's `changed after`, `delivery` and
  `measured loudness` lines and the gates' `warn` lines, and what was only
  looked at;
- that the sound was measured, not heard, and each effect placed on its
  event's word;
- **that nobody has watched the video move or listened to it**: every check
  read stills and measurements, so ask the person to watch it through once
  with the sound on;
- any source updated or withdrawn;
- what the stills review left still weak, the P0s fixed with no fresh look
  after, the P1s kept and the notes rejected, each with its scene and why;
- the weakest shot and what you would change.
