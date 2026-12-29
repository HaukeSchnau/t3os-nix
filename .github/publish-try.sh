#!/usr/bin/env bash
# Puts a machine for `nix run .#try` into the release "try": publish-try.sh FOLDER
set -euo pipefail
cd "$1"
system=$(echo *-linux)
gh release view try >/dev/null 2>&1 ||
  gh release create try --prerelease --target "$GITHUB_SHA" --title "The machine of nix run .#try" \
    --notes "Do not download this by hand: \`nix run github:$GITHUB_REPOSITORY#try\`. It gets replaced every week."
before=
published=$(gh release view try --json assets --jq '.assets[].name')
if grep -qx "$system" <<<"$published"; then
  before=$(gh release download try --pattern "$system" --output -)
fi
[[ $before != "$(<"$system")" ]] || { echo "Nothing new"; exit; }

mapfile -t files < <(cut -d " " -f 3 "$system")
gh release upload try --clobber "${files[@]}"
# The list comes last, because from then on everybody gets the new files. Without one, nobody can start, so try again.
for attempt in 1 2 3 4 5; do
  ! gh release upload try --clobber "$system" || break
  [[ $attempt != 5 ]] || exit 1
  sleep 10
done
[[ -n $before ]] || exit 0
# The files before these stay for a week, for downloads that are not finished yet.
gh release view try --json assets --jq '.assets[].name' | grep "^$system-" |
  grep -vxF -f <(printf '%s\n' "${files[@]}"; cut -d " " -f 3 <<<"$before") |
  while read -r old; do gh release delete-asset try "$old" --yes; done || true
