#!/usr/bin/env bash
# Opens an issue when T3OS has a newer release than flake.nix pins, with what a port needs to know:
# T3OS's release notes, and whether our patches still fit. With --print, shows it and opens nothing.
set -euo pipefail
upstream=pingdotgg/t3os

pinned=$(sed -n "s|.*github:$upstream/\(v[0-9.]*\)\".*|\1|p" flake.nix)
latest=$(gh api "repos/$upstream/releases/latest" --jq .tag_name)
# The tag ends up in a file and in commands.
[[ $pinned =~ ^v[0-9.]+$ && $latest =~ ^v[0-9.]+$ ]] || { echo "unexpected version: '$pinned', '$latest'" >&2; exit 1; }
# T3OS can take a release back, and then the latest one is older.
[[ $pinned != "$latest" && $(printf '%s\n' "$pinned" "$latest" | sort -V | tail -n 1) == "$latest" ]] ||
  { echo "T3OS $pinned is the latest"; exit 0; }

title="Port T3OS $latest"
if [[ ${1:-} != --print ]]; then
  # Only our own, because anybody can open an issue.
  titles=$(gh issue list --author 'github-actions[bot]' --state all --limit 1000 --json title --jq '.[].title')
  ! grep -qxF "$title" <<<"$titles" || { echo "There is an issue for $latest already"; exit 0; }
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -R . "$work/repo"
sed -i "s|github:$upstream/$pinned|github:$upstream/$latest|" "$work/repo/flake.nix"
if (cd "$work/repo" && nix flake update t3os && nix build -L --no-link "path:$PWD#runtime") >"$work/log" 2>&1; then
  fit="Our patches fit. The tests have not run with it."
else
  # shellcheck disable=SC2016 # Markdown
  fit=$(printf 'Our patches do **not** fit:\n\n```text\n%s\n```' "$(tail -n 25 "$work/log")")
fi

gh api "repos/$upstream/contents/CHANGELOG.md?ref=$latest" -H 'Accept: application/vnd.github.raw' >"$work/changelog"
# Everything above the notes of the pinned version. An @name in it must not notify anybody.
awk -v pinned="## $pinned" '$0 == pinned { exit } /^## v/ { on = 1 } on' "$work/changelog" | sed 's/@/@\xe2\x80\x8b/g' >"$work/notes"
{
  echo "\`flake.nix\` pins T3OS $pinned. [What changed](https://github.com/$upstream/compare/$pinned...$latest)"
  echo
  echo "$fit"
  echo
  echo "Files from \`stick/root\` that \`nix/runtime.nix\` installs come with the new pin. For each item in the"
  echo "notes below, check whether it needs a change in \`modules/\` too."
  echo
  head -c 55000 "$work/notes" # GitHub takes 65536 characters
} >"$work/body"

if [[ ${1:-} == --print ]]; then
  printf '%s\n\n' "$title"
  cat "$work/body"
else
  gh issue create --title "$title" --body-file "$work/body"
fi
