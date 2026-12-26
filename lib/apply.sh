#!/usr/bin/env bash
# apply.sh NAME FOLDER [--force] : runs as root on a machine and switches it to a new configuration.
#
# Agents on the machine may change /etc/nixos. $sent is what the last call put there, so a difference
# is a change that the owner's repo doesn't have. The daily update changes only flake.lock.
set -euo pipefail
name=$1 new=$2 force=${3:-}
current=${ETC_NIXOS:-/etc/nixos} sent=${SENT:-/var/lib/t3os/sent}

stop_if_changed() { # stop_if_changed WHAT-HAPPENED
  local base=$sent changes
  # NixOS makes an empty folder at the first start.
  [[ $force != --force && -n $(ls -A "$current" 2>/dev/null) ]] || return 0
  [[ -d $sent ]] || base=$new
  if ! changes=$(diff -r -u --exclude flake.lock "$base" "$current"); then
    printf '%s\n\n' "$changes"
    echo "$name: /etc/nixos on this machine has changes that your repo does not have, see above. $1"
    echo "Copy what you want to keep into your repo. Then run the command again with --force."
    exit 3
  fi
}

# Someone who copies the folder of a machine can forget to change its address.
if [[ $(uname -n) != "$name" && $force != --force ]]; then
  echo "This machine is $(uname -n), not $name. Nothing was updated. Check t3os.address in machines/$name/default.nix."
  echo "If you gave the machine a new name, run the command again with --force."
  exit 4
fi
stop_if_changed "Nothing was updated."
# This script arrives on standard input, so nothing here may read from it.
nixos-rebuild switch --flake "path:$new#$name" </dev/null
stop_if_changed "They were made during the update. The machine runs the new version, but /etc/nixos is not replaced."

# Copy first, so that a full disk stops this before anything moves.
rm -rf "$current.new" "$sent.new"
mkdir -p "$(dirname "$sent")"
cp -r "$new" "$current.new"
cp -r "$new" "$sent.new"
rm -rf "$current.old"
[[ ! -d $current ]] || mv "$current" "$current.old"
mv "$current.new" "$current"
rm -rf "$sent" "$new"
mv "$sent.new" "$sent"
