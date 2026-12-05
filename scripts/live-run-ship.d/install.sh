#!/usr/bin/env bash
# The fixture clone's installs, for scripts/live-run-ship.sh, which sources this
# file and calls install_fixture once, after the clone. Reads src, base, tmp,
# runtime and skills_agent; any failure is `unavailable`.
# shellcheck disable=SC2154 # variables the sourcing script sets and reads

install_fixture() {
  local composes reason left dirty
  # Install ship, then each skill on ship's `composes` line that the seed lacks or
  # holds at another ref, installed at its pin with the line preflight prints, so a
  # pin move needs no re-seed. A reason left after the installs (one with no
  # install line, or an install that missed its pin) would stop Ship at preflight,
  # so it is unavailable here, before any paid run. The installs edit tracked files
  # (skills-lock.json, the composed skills) and add untracked ones. Ship's in-place
  # isolation refuses a dirty tree and its switch to origin/HEAD must not put the
  # seed's versions back, so mark the edited tracked files skip-worktree and
  # exclude the new untracked ones, locally: the tree reads clean, the switch
  # keeps the files, and Ship's commits leave them out.
  # The check reads the skill folder of the runtime the scenarios run on, not the
  # one this script runs in. On codex, ship installs the way its own repair line
  # does: .agents/skills linked to .claude/skills first, then for both agents.
  local -a agents=(claude-code)
  if [ "$runtime" = codex ]; then
    agents+=(codex)
    (cd "$base" && bash -c "$(ship_skills_link_step)") || unavailable "cannot link .agents/skills to .claude/skills"
  fi
  (cd "$base" && npx -y skills@1.8.1 add "$src" --skill ship-run --agent "${agents[@]}" -y) >"$tmp/install.log" 2>&1 \
    || { tail -n 40 "$tmp/install.log" >&2; unavailable "ship install from $src failed"; }
  # Codex runs the repo's hooks from .codex/hooks.json, a tracked file of the
  # source that the skills CLI does not install; excluded below like the installs.
  if [ "$runtime" = codex ]; then
    [ -f "$src/.codex/hooks.json" ] || unavailable "$src has no .codex/hooks.json"
    mkdir -p "$base/.codex" && cp "$src/.codex/hooks.json" "$base/.codex/hooks.json" \
      || unavailable "cannot copy $src/.codex/hooks.json"
  fi
  composes=$(ship_frontmatter "$src/skills/ship-run/SKILL.md" composes)
  while IFS= read -r reason; do
    case $reason in *'; run '*) ;; *) continue ;; esac
    # The repair line is a shell line (a link step chained before the install), so
    # it runs through bash -c. stdin from /dev/null: the reasons stream is the
    # loop's, not the install's.
    (cd "$base" && bash -c "${reason##*; run }") </dev/null >"$tmp/install.log" 2>&1 \
      || { tail -n 40 "$tmp/install.log" >&2; unavailable "composed skill install failed: ${reason%%; run *}"; }
  done < <(ship_missing_skill_reasons "$base" "$composes" "$skills_agent")
  left=$(ship_missing_skill_reasons "$base" "$composes" "$skills_agent") \
    || unavailable "ship's skill check could not run on the fixture clone"
  [ -z "$left" ] || unavailable "fixture clone fails ship's skill check: $(head -n 1 <<<"$left")"
  git -C "$base" ls-files -m -z | (cd "$base" && xargs -0r git update-index --skip-worktree --)
  # --untracked-files=normal: a status.showUntrackedFiles=no config would hide the
  # new skill directories from both reads.
  git -C "$base" status --porcelain --untracked-files=normal | sed -n 's/^?? //p' >> "$base/.git/info/exclude"
  # Either write can fail (a locked index, a full disk), and Ship would then meet
  # a dirty clone and refuse it as a check failure on a paid run.
  dirty=$(git -C "$base" status --porcelain --untracked-files=normal) && [ -z "$dirty" ] \
    || unavailable "the fixture clone is not clean after the installs"
}
