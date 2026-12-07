# The days `scorecard row` counts and the card it writes them to, sourced by it.
# `card_days` sets $days and $days_given: `--day`, else every day after the
# latest row through yesterday (yesterday alone with no row yet), printing an
# empty answer and exiting when none is left. `card_write` replaces each counted
# day's row, or appends it (rows that do not parse are never dropped), and prints
# the answer. `last_full_week` prints the Monday of the week `$now` falls in,
# less 7 days: the week `review` reads by default. They read the caller's $card,
# $day, $dir, $now, $rows, $row, $counted and $skipped.

# shellcheck disable=SC2154,SC2034  # card, day, dir, now, rows, row, counted and skipped come from scorecard.sh; days is read there
card_days() {
  [ ! -f "$card" ] || jq -s . "$card" >/dev/null 2>&1 || sa_tooling "$card: not JSON lines"
  days_given=$day
  if [ -n "$day" ]; then days=("$day"); return; fi
  local latest d
  latest=$([ ! -f "$card" ] || jq -rs '[.[].day? | strings] | max // empty' "$card")
  days=()
  while IFS= read -r d; do days+=("$d"); done < <(jq -rn --argjson n "$now" --arg l "$latest" '($n - 86400 | strftime("%Y-%m-%d")) as $y
    | if $l == "" then $y else range(($l | strptime("%Y-%m-%d") | mktime) + 86400; ($y | strptime("%Y-%m-%d") | mktime) + 1; 86400)
        | strftime("%Y-%m-%d") end')
  [ ${#days[@]} -gt 0 ] || { jq -cn --arg f "$card" '{counted: [], skipped: [], file: $f}'; exit 0; }
}

json_list() { printf '%s\n' "$@" | jq -Rsc 'split("\n") | map(select(length > 0))'; }

card_write() {
  local c s tmp
  c=$(json_list ${counted[@]+"${counted[@]}"})
  s=$(json_list ${skipped[@]+"${skipped[@]}"})
  mkdir -p "$dir" || sa_tooling "cannot create $dir"
  trap 'rm -f "${tmp:-}"; trap - RETURN' RETURN
  tmp=$(mktemp "$dir/.scorecard.XXXXXX") || sa_tooling "cannot write in $dir"
  { [ -f "$card" ] && jq -c --argjson c "$c" 'select(.day | IN($c[]) | not)' "$card"
    printf '%s' "$rows"; } > "$tmp" && mv "$tmp" "$card" || { rm -f "$tmp"; sa_tooling "cannot write $card"; }
  if [ -n "$days_given" ]; then jq -cn --argjson r "$row" --arg f "$card" '{row: $r, file: $f}'
  else jq -cn --argjson c "$c" --argjson s "$s" --arg f "$card" '{counted: $c, skipped: [$s[] | {day: ., why: "no transcript"}], file: $f}'
  fi
}

last_full_week() { jq -rn --argjson n "$now" '($n - ($n | strftime("%u") | tonumber) * 86400 - 6 * 86400) | strftime("%Y-%m-%d")'; }
