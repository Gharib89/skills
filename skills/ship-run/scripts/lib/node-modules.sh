#!/usr/bin/env bash
# The checkout's installed node_modules, in revert-red's temp worktree. Sourced
# by ../revert-red.sh, never run. Reads its globals: root (the checkout), wt (the
# temp worktree) and tmp (its folder), each a physical path.
#
# The folders are copied and never linked: a link would let a run write into the
# checkout's, and a package read through one would resolve a workspace package to
# the checkout's unreverted source. A relative workspace link holds in the copy
# as it is; a link that still leaves the worktree for the checkout, or a `.bin`
# script naming the checkout, is rewritten to the worktree.
# shellcheck disable=SC2154 # root, wt and tmp are revert-red.sh's

# The copies; the links in them that leave the worktree for somewhere other than
# the checkout; and each path to rewrite, old_paths[i] to new_paths[i].
trees=() strays=() old_paths=() new_paths=()

# link_target <link>: where the link lands, as a physical path in $target; empty
# for one that dangles. Forks nothing for a folder, since a store holds thousands.
link_target() {
  local t
  target=""
  if [ -d "$1" ]; then
    cd -P "$1" 2>/dev/null && target=$PWD
  elif [ -e "$1" ]; then
    t=$(readlink "$1")
    case $t in /*) ;; *) t=${1%/*}/$t ;; esac
    cd -P "${t%/*}/" 2>/dev/null && target=${PWD%/}/${t##*/}
  fi
  cd "$root" || ship_tooling "cannot enter $root"
}

# rewrite_link <link> <target>: the link to the worktree's own copy of <target>
# where it lies in the checkout, else recorded in strays.
rewrite_link() {
  local i old
  for i in "${!old_paths[@]}"; do
    old=${old_paths[i]}
    case $2 in
      "$old" | "$old"/*)
        ln -sfn "${new_paths[i]}${2#"$old"}" "$1" || ship_tooling "cannot rewrite the link $1"
        return ;;
    esac
  done
  strays+=("$1")
}

# copy_node_modules: the top's node_modules and each committed folder's, into the
# worktree at the same place. A folder the worktree lacks, such as another
# worktree inside the checkout, is not HEAD's and is never looked at; one that
# commits its own node_modules keeps what it commits.
copy_node_modules() {
  local dirs d src dst real list f i body old new target
  dirs=$(git ls-tree -r -d -z --name-only HEAD | tr '\0' '\n') || ship_tooling "cannot list the folders at HEAD"
  while IFS= read -r d; do
    d=${d:+$d/}
    src=$root/${d}node_modules dst=$wt/${d}node_modules
    if [ ! -d "$src" ] || [ ! -d "$wt/$d" ] || [ -e "$dst" ] || [ -L "$dst" ]; then continue; fi
    { mkdir "$dst" && cp -RPp "$src/." "$dst/"; } \
      || ship_tooling "cannot copy $src into the temp worktree under $tmp: point TMPDIR at a disk with room for it"
    trees+=("$dst")
    # The checkout may itself link its node_modules elsewhere, often to another
    # checkout's: a path naming that folder, or that checkout, is this one's too.
    real=$(cd -P "$src" && pwd) || ship_tooling "cannot enter $src"
    case $real in
      "$root"/*) ;;
      *)
        old_paths+=("$real") new_paths+=("$dst")
        case $real in */"${d}node_modules") old_paths+=("${real%"/${d}node_modules"}") new_paths+=("$wt") ;; esac ;;
    esac
  done <<<$'\n'"$dirs"
  [ ${#trees[@]} -gt 0 ] || return 0
  old_paths+=("$root") new_paths+=("$wt")

  # A folder copied read-only could not be removed with the worktree.
  find "${trees[@]}" -type d ! -perm -200 -exec chmod u+w {} + || ship_tooling "cannot make the copied node_modules writable"

  list=$(find "${trees[@]}" -type l) || ship_tooling "cannot list the links in the copied node_modules"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    link_target "$f"
    case $target in '' | "$wt"/* | "$wt") ;; *) rewrite_link "$f" "$target" ;; esac
  done <<<"$list"

  # pnpm before 12 writes the checkout's absolute path into each script's
  # NODE_PATH.
  list=$(find "${trees[@]}" -path '*/.bin/*' -type f) || ship_tooling "cannot list the scripts in the copied node_modules"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    for i in "${!old_paths[@]}"; do
      old=${old_paths[i]}/ new=${new_paths[i]}/
      grep -qIF -- "$old" "$f" || continue
      # An assignment with both sides quoted: Bash 3.2 keeps the quotes inside a
      # quoted word, and Bash 5.2 reads a bare `&` as the match.
      body=$(cat "$f") || ship_tooling "cannot read $f"
      body=${body//"$old"/"$new"}
      printf '%s\n' "$body" > "$f" || ship_tooling "cannot rewrite $f"
    done
  done <<<"$list"
}

# second_copy <path>: sets $copy to an installed copy of the package that holds
# <path>, empty where there is none. A test may read that copy, still at HEAD's
# code, in place of the worktree's own: an injected or `file:` dependency, under
# any folder name, or a link that leaves the repo.
second_copy() {
  local d=$1 name="" list f
  copy=""
  [ ${#trees[@]} -gt 0 ] || return 0
  while [ -z "$name" ] && [ -n "$d" ]; do
    case $d in */*) d=${d%/*} ;; *) d="" ;; esac
    name=$(git show "HEAD:${d:+$d/}package.json" 2>/dev/null | jq -r '.name // empty' 2>/dev/null)
  done
  [ -n "$name" ] || return 0
  find "${trees[@]}" -name package.json -type f > "$tmp/packages" || ship_tooling "cannot list the packages in the copied node_modules"
  # grep narrows the list before jq reads each one left.
  list=$({ tr '\n' '\0' < "$tmp/packages" | xargs -0 grep -lF -- "\"$name\"" /dev/null
    for f in ${strays[@]+"${strays[@]}"}; do printf '%s\n' "$f/package.json"; done; })
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    [ "$(jq -r '.name // empty' "$f" 2>/dev/null)" = "$name" ] || continue
    copy=${f%/package.json} copy=${copy#"$wt"/}
    return 0
  done <<<"$list"
}
