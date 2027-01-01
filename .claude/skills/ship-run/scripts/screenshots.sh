#!/usr/bin/env bash
# Host the PNGs a `Screenshots:` Verification wrote, and render the PR body's
# `## Screenshots` section from them (#1610, ADR 0026), led by the screenshot
# baselines the PR changed where the block carries `Baselines:` (#1630).
#
#   screenshots <pr> push <dir> --head <sha> --lead <text> [--baselines <globs>]
#       push every `*.png` in <dir> to the orphan branch `ship-screenshots` as
#       `<pr>/<head>/<name>.png`, <head> the commit the Verification ran on and
#       <text> its `Screenshots:` line, and write the section beside <dir>.
#       <globs> is the block's `Baselines:` line, comma-separated git `:(glob)`
#       pathspecs: the files they match that differ between <head> and its
#       merge base with the base branch lead the section as the changed screens
#   screenshots <pr> prune
#       drop every `<pr>/<head>/` set but the newest head's; `merge` runs the
#       same step after the merge
#
# The section leads with <text>, then each image under its file name, linked as
# `https://github.com/<owner>/<repo>/blob/<commit>/<path>?raw=true`, the one form
# measured to render inline in a private repo's PR body (#1610); a link pinned
# to the commit survives a later prune. Past three images they fold into one
# column-0 `<details>` block, so a rewrite of the section passes
# `--drop-records`. No PNG in <dir> (or no <dir>), or a host other than GitHub,
# pushes nothing and writes `Not taken: <why>.` instead: an answer, exit 0.
#
# With --baselines the section reads: <text>; a count line and the changed
# baselines in path order (an added one as its head picture, a modified one as
# a before and after table pinned to the base and head commits, a deleted one
# by name), or `No screenshot baseline changed.`; then the run's set, always in
# its own `<details>`, or `Not taken: <why>.`. Past three changed baselines they
# fold into one `<details>` per folder. Baselines are linked in place on their
# commits, never re-hosted; a host other than GitHub names them without
# pictures.
#
# A section over 192 KiB would not fit a PR body (262,144 bytes on GitHub) beside
# the other sections, so it gives up pictures until it fits: the run's set becomes
# one link to its folder on `ship-screenshots`; if that is not enough, the
# changed baselines are named without pictures instead; then both. Where the
# names alone are too many, only their count line is left.
#
# stdout: push: {pr, head, commit, images: [{name, url}], not_taken, section_file,
#           baselines}
#           commit null and images [] when nothing was pushed; not_taken null
#           when it was; baselines null without --baselines, else
#           {base, added[], modified[], deleted[]}, base the merge base
#         prune: {pr, kept, pruned}  kept null when the PR has no set, or when
#           the latest commit under <pr>/ is not Ship's and every set is kept;
#           pruned the heads dropped, [] when none
# exit: 0 · 1 origin unreadable, a push refused, three pushes lost to others,
#   or with --baselines a head or base this clone cannot diff · 2 usage
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
usage='usage: screenshots <pr> push <dir> --head <sha> --lead <text> [--baselines <globs>] | screenshots <pr> prune'
ship_help "$usage" "$@"
ship_args "$usage" pr "$@"
pr=$1; verb=${2:-}; shift 2 2>/dev/null || ship_tooling "$usage"

case $verb in
  prune)
    [ $# -eq 0 ] || ship_tooling "$usage"
    ship_detect_host || ship_tooling "no origin remote a host can be read from"
    ship_screenshots_prune "$pr" || ship_fail "cannot prune ship-screenshots for PR $pr"
    jq -cn --argjson p "$pr" --arg k "$SHIP_SCREENSHOTS_KEPT" --argjson d "$SHIP_SCREENSHOTS_PRUNED" \
      '{pr: $p, kept: (if $k == "" then null else $k end), pruned: $d}'
    exit 0 ;;
  push) ;;
  *) ship_tooling "$usage" ;;
esac

dir=${1:-}; head=""; lead=""; globs=""
case $dir in ''|-*) ship_tooling "$usage" ;; esac
shift
while [ $# -gt 0 ]; do
  case $1 in
    --head) ship_flag_value "$usage" "${2:-}"; head=$2; shift 2 ;;
    --lead) ship_flag_value "$usage" "${2:-}"; lead=$2; shift 2 ;;
    --baselines) ship_flag_value "$usage" "${2:-}"; globs=$2; shift 2 ;;
    *) ship_tooling "$usage" ;;
  esac
done
[[ $head =~ ^[0-9a-f]{40}$ ]] || ship_tooling "$usage"
[ -n "$lead" ] || ship_tooling "$usage"
dir=${dir%/}
section=$dir.section.md
section_max=196608
ship_detect_host || ship_tooling "no origin remote a host can be read from"

baselines=null
if [ -n "$globs" ]; then
  specs=()
  while IFS= read -r s; do specs+=("$s"); done < <(ship_glob_specs top,glob "$globs")
  [ ${#specs[@]} -gt 0 ] || ship_tooling "$usage"
  base_ref=$(ship_base_ref) || ship_fail "cannot find the base branch"
  # Fetched first, so a base that moved since the branch merged it in does not
  # count the base's own baseline changes as the PR's. Best effort: a host this
  # clone cannot fetch from still has its last-fetched base to diff against.
  git fetch -q origin "${base_ref#origin/}" 2>/dev/null \
    || printf 'screenshots: cannot fetch %s; diffing against its last fetch\n' "$base_ref" >&2
  base=$(git merge-base "$base_ref" "$head" 2>/dev/null) \
    || ship_fail "cannot find the merge base of $head on the base branch"
  # Piped, not captured: a shell variable cannot hold the NUL separators.
  baselines=$(git -c core.quotepath=off diff -z --no-renames --name-status "$base" "$head" -- "${specs[@]}" \
    | jq -Rsc --arg b "$base" '
      split("\u0000") | [range(0; length - 1; 2) as $i | {k: .[$i], p: .[$i + 1]}]
      | {base: $b, added: map(select(.k == "A") | .p), modified: map(select(.k == "M" or .k == "T") | .p),
         deleted: map(select(.k == "D") | .p)}') || ship_fail "cannot diff $base...$head"
fi

# The two lists go in on stdin: Linux refuses a single argument over 128 KiB,
# which a few hundred pictures pass (#1747).
answer() { # <commit> <images-json> <not-taken>
  printf '%s\n' "$2" "$baselines" | jq -cn --argjson p "$pr" --arg h "$head" --arg c "$1" --arg n "$3" --arg s "$section" \
    'input as $i | input as $bl
    | {pr: $p, head: $h, commit: (if $c == "" then null else $c end), images: $i,
      not_taken: (if $n == "" then null else $n end), section_file: $s, baselines: $bl}'
}

section_fits() { [ "$(wc -c < "$section")" -le "$section_max" ]; }

# The changed-screens part: a count line and each changed baseline, or one line
# when none changed. <detail> is `pictures` where the host renders the links,
# `names`, or `count` for the count line alone.
changed_part() { # <detail>
  jq -r --arg slug "${SHIP_REPO_SLUG:-}" --arg head "$head" --arg detail "$1" '
    def url($sha; $p): "https://github.com/\($slug)/blob/\($sha)/" + ($p | split("/") | map(@uri) | join("/")) + "?raw=true";
    def dir: if test("/") then sub("/[^/]*$"; "") else "." end;
    ($detail == "pictures") as $pics | .base as $base
    | def entry:
        if .k == "added" then "`\(.p)`, added" + (if $pics then "\n\n![\(.p | split("/") | last)](\(url($head; .p)))" else "" end)
        elif .k == "modified" then "`\(.p)`, modified" + (if $pics then
          "\n\n| Before | After |\n| --- | --- |\n| ![before](\(url($base; .p))) | ![after](\(url($head; .p))) |" else "" end)
        else "`\(.p)`, deleted" end;
      ([(.added[] | {k: "added", p: .}), (.modified[] | {k: "modified", p: .}), (.deleted[] | {k: "deleted", p: .})]
        | sort_by(.p)) as $all
    | if ($all | length) == 0 then "No screenshot baseline changed."
      else "Changed screens: \(.added | length) added, \(.modified | length) modified, \(.deleted | length) deleted."
        + (if $detail == "count" then " Too many to name here: see the changed files of the PR." else "\n\n" end)
        + (if $detail == "count" then ""
           elif ($all | length) <= 3 then $all | map(entry) | join("\n\n")
           else $all | group_by(.p | dir)
             | map("<details>\n<summary>\(.[0].p | dir)/: \(length) changed</summary>\n\n" + (map(entry) | join("\n\n")) + "\n\n</details>")
             | join("\n\n") end)
      end' <<<"$baselines"
}

not_taken() { # <why>
  local detail
  if [ "$baselines" = null ]; then
    printf 'Not taken: %s.\n' "$1" > "$section" || ship_tooling "cannot write $section"
  else
    for detail in pictures names count; do
      [ "$SHIP_HOST" = github ] || [ "$detail" != pictures ] || continue
      { printf '%s\n\n' "$lead"; changed_part "$detail"; printf '\nNot taken: %s.\n' "$1"; } > "$section" \
        || ship_tooling "cannot write $section"
      ! section_fits || break
    done
  fi
  answer "" '[]' "$1"; exit 0
}

[ "$SHIP_HOST" = github ] || not_taken "host has no image hosting"
shopt -s nullglob
pngs=("$dir"/*.png)
shopt -u nullglob
[ ${#pngs[@]} -gt 0 ] || not_taken "no PNG written"

_add_pngs() { # index edit: this head's set, replacing any earlier push of it
  local f blob
  git rm -r -q --cached --ignore-unmatch -- "$pr/$head" || return 1
  for f in "${pngs[@]}"; do
    blob=$(git hash-object -w -- "$f") || return 1
    git update-index --add --cacheinfo "100644,$blob,$pr/$head/${f##*/}" || return 1
  done
}
ship_screenshots_publish "ship-screenshots: $pr $head" _add_pngs \
  || ship_fail "cannot push the screenshots to $SHIP_SCREENSHOTS_BRANCH"

images=$(for f in "${pngs[@]}"; do printf '%s\n' "${f##*/}"; done | jq -Rsc \
  --arg base "https://github.com/$SHIP_REPO_SLUG/blob/$SHIP_SCREENSHOTS_COMMIT/$pr/$head/" \
  'split("\n") | map(select(. != "") | {name: ., url: ($base + @uri "\(.)" + "?raw=true")})')
fold=true
[ "$baselines" != null ] || [ ${#pngs[@]} -gt 3 ] || fold=false
render() { # <run-pictures: true|false> <baseline-detail>
  printf '%s\n\n' "$lead"
  [ "$baselines" = null ] || { changed_part "$2"; printf '\n'; }
  if [ "$1" = false ]; then
    printf '%s screenshots from the run, too many to show here: [open the folder](https://github.com/%s/tree/%s/%s/%s).\n' \
      "${#pngs[@]}" "$SHIP_REPO_SLUG" "$SHIP_SCREENSHOTS_COMMIT" "$pr" "$head"
    return
  fi
  if [ "$baselines" = null ]; then
    ! $fold || printf '<details>\n<summary>%s screenshots</summary>\n\n' "${#pngs[@]}"
  else
    printf '<details>\n<summary>Screenshots from the run: %s</summary>\n\n' "${#pngs[@]}"
  fi
  jq -r '.[] | "**\(.name)**\n\n![\(.name)](\(.url))\n"' <<<"$images" | sed '$d'
  ! $fold || printf '\n</details>\n'
}
for level in "true pictures" "false pictures" "true names" "false names" "true count" "false count"; do
  render "${level% *}" "${level#* }" > "$section" || ship_tooling "cannot write $section"
  ! section_fits || break
done
answer "$SHIP_SCREENSHOTS_COMMIT" "$images" ""
