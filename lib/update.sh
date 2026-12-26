# shellcheck shell=bash
usage="usage: nix run .#update -- [--force] [MACHINE...]

Gets the newest versions of all inputs, sends this folder to each machine, and switches it. Without
names, all machines. --force also overwrites changes that were made on a machine, and renames it."
force=() names=()
for arg; do
  case $arg in
    --force) force=(--force) ;;
    -*) echo "$usage" >&2; exit 1 ;;
    *) names+=("$arg") ;;
  esac
done
# shellcheck source=/dev/null
. "$FLEET"
[[ ${#names[@]} -gt 0 ]] || mapfile -t names < <(cd machines && printf '%s\n' */ | tr -d /)

nix flake update
failed=()
for name in "${names[@]}"; do
  echo "== $name"
  if ! target=$(address); then
    failed+=("$name: its configuration has an error, or there is no machines/$name")
  elif ! remote "$target" true; then
    failed+=("$name: does not answer. Run this again when it is on")
  elif ! apply "$target" "${force[@]}"; then
    failed+=("$name: the update stopped, see above. If that was after the build, it can already run the new version")
  fi
done
[[ ${#failed[@]} -eq 0 ]] || { printf '\n'; printf '%s\n' "${failed[@]}"; exit 1; } >&2
