#!/usr/bin/env bash
# screenshots: the PNGs a `Screenshots:` Verification wrote are hosted on the
# orphan branch `ship-screenshots` under `<pr>/<head>/`, never on the PR branch,
# and the section the PR body shows is rendered from them (#1610). Driven
# against a local bare origin whose path names GitHub, so host detection runs.
# Turn check: names screenshots.sh, lib/screenshots.sh and _lib.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

mech=$PWD/skills/ship-run/scripts/screenshots.sh
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
origin=$t/github.com/acme/app.git
git init -q --bare -b main "$origin"
git init -q -b main "$t/w"
git -C "$t/w" remote add origin "$origin"
git -C "$t/w" commit -q --allow-empty -m base
git -C "$t/w" push -q origin main
H1=1111111111111111111111111111111111111111
H2=2222222222222222222222222222222222222222

shots() { # <dir> <name>...: one distinct PNG-named file per name
  local d=$1 n; shift; mkdir -p "$d"
  for n in "$@"; do printf 'png %s\n' "$n" > "$d/$n.png"; done
}
run() { (cd "$t/w" && bash "$mech" "$@"); }
tree() { git -C "$origin" ls-tree -r --name-only ship-screenshots 2>/dev/null; }

out=$(run 7 push 2>&1); rc=$?
check_rc "push without a dir is a usage error" 2 "$rc"
check "and names its usage line" true "$(grep -qF 'usage: screenshots <pr> push <dir> --head <sha> --lead <text> | screenshots <pr> prune' <<<"$out" && echo true)"
out=$(run 7 push "$t/s" --head nothex --lead x 2>&1); rc=$?
check_rc "a head that is not a full sha is a usage error" 2 "$rc"

# 1. The first set creates the orphan branch, carrying only the PNGs.
shots "$t/s1" home
out=$(run 7 push "$t/s1" --head "$H1" --lead "The home page." 2>/dev/null); rc=$?
check_rc "the first push succeeds" 0 "$rc"
check "the set lands under <pr>/<head>/" "7/$H1/home.png" "$(tree)"
check "the branch is an orphan: one commit, no parent" 1 "$(git -C "$origin" rev-list --count ship-screenshots)"
check "main is untouched" "$(git -C "$t/w" rev-parse main)" "$(git -C "$origin" rev-parse main)"
commit=$(git -C "$origin" rev-parse ship-screenshots)
check "the answer names the commit" "$commit" "$(jq -r .commit <<<"$out")"
url="https://github.com/acme/app/blob/$commit/7/$H1/home.png?raw=true"
check "each image's URL is pinned to that commit" "$url" "$(jq -r '.images[0].url' <<<"$out")"
section=$(jq -r .section_file <<<"$out")
check "the section leads with the line's text, then the captioned image" \
  "$(printf 'The home page.\n\n**home.png**\n\n![home.png](%s)' "$url")" "$(cat "$section")"
check "a hosted set has no not_taken" null "$(jq -r .not_taken <<<"$out")"

# 2. A second PR's set lands beside the first, on top of it.
shots "$t/s8" a
run 8 push "$t/s8" --head "$H1" --lead x >/dev/null 2>&1
check "a second PR's set is added beside the first" "$(printf '7/%s/home.png\n8/%s/a.png' "$H1" "$H1")" "$(tree)"
check "on top of the previous commit, not over it" 2 "$(git -C "$origin" rev-list --count ship-screenshots)"

# 3. A newer head's set, past three images, folds into one <details> block.
shots "$t/s2" a b c d
out=$(run 7 push "$t/s2" --head "$H2" --lead "Four views." 2>/dev/null)
s=$(cat "$(jq -r .section_file <<<"$out")")
check "past three images the lead stays first" "Four views." "$(head -1 <<<"$s")"
check "and the images fold into one column-0 <details> block" "1 1" \
  "$(grep -c '^<details>' <<<"$s") $(grep -c '^</details>' <<<"$s")"
check "its summary counts them" true "$(grep -qF '<summary>4 screenshots</summary>' <<<"$s" && echo true)"

# 4. No PNG written: nothing is pushed, and the section says why.
before=$(git -C "$origin" rev-parse ship-screenshots)
mkdir -p "$t/empty"
out=$(run 7 push "$t/empty" --head "$H2" --lead x 2>/dev/null); rc=$?
check_rc "an empty dir is an answer, not a failure" 0 "$rc"
check "it names why" "no PNG written" "$(jq -r .not_taken <<<"$out")"
check "the section reads Not taken" "Not taken: no PNG written." "$(cat "$(jq -r .section_file <<<"$out")")"
check "and nothing was pushed" "$before" "$(git -C "$origin" rev-parse ship-screenshots)"

# 5. A push that loses a race to another run's push retries on the new tip.
racer=$t/racer
git init -q -b x "$racer" && git -C "$racer" remote add origin "$origin"
git -C "$racer" fetch -q origin ship-screenshots
git -C "$racer" checkout -q -b r FETCH_HEAD
mkdir -p "$racer/9" && echo r > "$racer/9/r.png" && git -C "$racer" add 9 && git -C "$racer" commit -q -m race
# A pre-push hook fires once, after this push read the tip and before it lands.
printf '#!/usr/bin/env bash\ncat >/dev/null\n[ -e %q ] && exit 0; touch %q; git -C %q push -q origin r:ship-screenshots\n' \
  "$t/fired" "$t/fired" "$racer" > "$t/w/.git/hooks/pre-push"
chmod +x "$t/w/.git/hooks/pre-push"
shots "$t/s3" late
out=$(run 10 push "$t/s3" --head "$H1" --lead x 2>/dev/null); rc=$?
check "the race happened" true "$([ -e "$t/fired" ] && echo true)"
check_rc "a push that lost a race succeeds on retry" 0 "$rc"
paths=$(tree)
check "the racer's set survives" true "$(grep -qx '9/r.png' <<<"$paths" && echo true)"
check "and so does this one" true "$(grep -qx "10/$H1/late.png" <<<"$paths" && echo true)"

# 6. Prune keeps the newest head's set for the PR and drops the rest.
out=$(run 7 prune 2>/dev/null); rc=$?
check_rc "prune succeeds" 0 "$rc"
check "it keeps the newest head pushed for the PR" "$H2" "$(jq -r .kept <<<"$out")"
check "it names what it dropped" "[\"$H1\"]" "$(jq -c .pruned <<<"$out")"
check "the superseded set is gone, the newest and other PRs' remain" \
  "$(printf '10/%s/late.png\n7/%s/a.png\n7/%s/b.png\n7/%s/c.png\n7/%s/d.png\n8/%s/a.png\n9/r.png' "$H1" "$H2" "$H2" "$H2" "$H2" "$H1")" "$(tree)"
check "the old link's commit still holds the old set" "png home" \
  "$(git -C "$origin" show "$commit:7/$H1/home.png")"
out=$(run 7 prune 2>/dev/null); rc=$?
check_rc "a second prune is a no-op" 0 "$rc"
check "with nothing dropped" "[]" "$(jq -c .pruned <<<"$out")"
out=$(run 99 prune 2>/dev/null); rc=$?
check_rc "a PR with no set prunes nothing" 0 "$rc"
check "and keeps nothing" null "$(jq -r .kept <<<"$out")"

# 6b. A commit under <pr>/ that Ship did not write is no answer: every set stays.
git -C "$racer" fetch -q origin ship-screenshots && git -C "$racer" checkout -q -B r FETCH_HEAD
mkdir -p "$racer/7/notes" && echo n > "$racer/7/notes/n.png" && git -C "$racer" add 7 \
  && git -C "$racer" commit -q -m "tidy the notes" && git -C "$racer" push -q origin r:ship-screenshots
before=$(tree)
out=$(run 7 prune 2>/dev/null); rc=$?
check_rc "prune after a foreign commit succeeds" 0 "$rc"
check "and drops nothing" "[]" "$(jq -c .pruned <<<"$out")"
check "every set stays" "$before" "$(tree)"

# 7. No branch at all: prune is a no-op.
git init -q --bare -b main "$t/github.com/acme/none.git"
git init -q -b main "$t/n" && git -C "$t/n" remote add origin "$t/github.com/acme/none.git"
out=$(cd "$t/n" && bash "$mech" 7 prune 2>/dev/null); rc=$?
check_rc "prune with no ship-screenshots branch succeeds" 0 "$rc"
check "and drops nothing" "[]" "$(jq -c .pruned <<<"$out")"

# 8. An Azure DevOps host has no image hosting: nothing pushed, the section says so.
ado=$t/dev.azure.com/org/proj/_git/app
mkdir -p "$(dirname "$ado")" && git init -q --bare -b main "$ado"
git init -q -b main "$t/a" && git -C "$t/a" remote add origin "https://dev.azure.com/org/proj/_git/app"
out=$(cd "$t/a" && bash "$mech" 7 push "$t/s1" --head "$H1" --lead x 2>/dev/null); rc=$?
check_rc "an ADO push is an answer, not a failure" 0 "$rc"
check "it names why" "host has no image hosting" "$(jq -r .not_taken <<<"$out")"
check "the section reads Not taken" "Not taken: host has no image hosting." "$(cat "$(jq -r .section_file <<<"$out")")"
out=$(cd "$t/a" && bash "$mech" 7 prune 2>/dev/null); rc=$?
check_rc "an ADO prune is a no-op" 0 "$rc"

# 9. The fold boundary: three images stay plain, a fourth folds (case 3).
shots "$t/s5" a b c
out=$(run 12 push "$t/s5" --head "$H1" --lead x 2>/dev/null)
check "three images stay plain" 0 "$(grep -c '<details>' "$(jq -r .section_file <<<"$out")")"

# 10. A push refused for a reason other than a lost race is not retried.
printf '#!/usr/bin/env bash\necho "denied by policy" >&2; exit 1\n' > "$t/w/.git/hooks/pre-push"
shots "$t/s6" z
err=$(run 13 push "$t/s6" --head "$H1" --lead x 2>&1 >/dev/null); rc=$?
check_rc "a refused push exits 1" 1 "$rc"
check "with git's own reason" true "$(grep -qF 'denied by policy' <<<"$err" && echo true)"
check "and no retry" false "$(grep -qF 'retrying' <<<"$err" && echo true || echo false)"

# 11. A refused push whose tip can no longer be read is a refusal, not a race.
printf '#!/usr/bin/env bash\nmv %q %q.gone; echo "refused then gone" >&2; exit 1\n' "$origin" "$origin" > "$t/w/.git/hooks/pre-push"
shots "$t/s7" y
err=$(run 14 push "$t/s7" --head "$H1" --lead x 2>&1 >/dev/null); rc=$?
mv "$origin.gone" "$origin"
check_rc "a refused push with an unreadable tip exits 1" 1 "$rc"
check "with git's own reason" true "$(grep -qF 'refused then gone' <<<"$err" && echo true)"
check "and no retry" false "$(grep -qF 'retrying' <<<"$err" && echo true || echo false)"

finish
