#!/usr/bin/env bash
# Starts a throwaway copy of the example machine with `t3os vm`, and checks what it can reach.
# It needs KVM, the internet and a systemd user session, so it is not one of the checks of the flake.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
# The user of the example machine.
t3os() { LOGNAME=agent python3 "$repo/bin/t3os.py" "$@"; }
name=test-$RANDOM
folder=$HOME/.cache/t3os/vm/$name
vm() { t3os ssh -n "$name" "$@"; }
work=$(mktemp -d)
server=
trap 't3os stop "$name" 2>/dev/null || true; [[ -z $server ]] || kill "$server"; rm -rf "$work"' EXIT

echo "secret of the host" >"$work/secret"
python3 -u -m http.server --bind 127.0.0.1 --directory "$work" 0 >"$work/log" 2>&1 &
server=$!
until port=$(grep -oP 'port \K[0-9]+' "$work/log"); do sleep 0.2; done
curl -fsS "localhost:$port/secret"

echo "== two agents cannot start the same one"
SECONDS=0
export SHARED_DIR=$work # NixOS would share this folder with the copy
{ sleep 3; t3os vm --flake "path:$repo#example" "$name" >"$work/second" 2>&1 || echo refused >>"$work/second"; } &
second=$!
t3os vm --memory 3 --flake "path:$repo#example" "$name"
echo "== ready after $SECONDS s"
wait "$second"
grep -A1 "Somebody else is starting $name" "$work/second" | grep -x refused

echo "== it is a T3OS machine, and its agents are root"
[[ $(vm hostname) == vm ]]
vm 'codex --version && claude --version && sudo -n id -u'
[[ $(vm "awk '/^MemTotal/ { print int(\$2 / 1048576) }' /proc/meminfo") == 2 ]] # of the 3 GB, the kernel takes some

echo "== it gets a project, and no folder of the host"
printf '#!/bin/sh\nLOGNAME=agent exec python3 %s/bin/t3os.py ssh "$@"\n' "$repo" >"$work/ssh" && chmod +x "$work/ssh"
rsync -a -e "$work/ssh" "$repo/template" "$name:Code/"
vm 'test -s Code/template/flake.nix && ! grep -r "secret of the host" /tmp/shared /tmp/xchg'

echo "== it has the internet, but not the localhost of the host"
vm 'curl -fsS -m 20 -o /dev/null https://cache.nixos.org/nix-cache-info'
# shellcheck disable=SC2016 # the copy expands it
for address in localhost '$(ip -4 route show default | cut -d" " -f3)' 10.0.2.2; do
  # 0 is success. Anything without a number is a failure of SSH.
  code=$(vm "curl -s -m 5 -o /dev/null http://$address:$port/secret; echo \$?")
  [[ $code =~ ^[1-9][0-9]*$ ]] || { echo "As $address, the host answers: $code" >&2; exit 1; }
done

echo "== what happens there stays there"
vm 'nix shell nixpkgs#hello -c hello && sudo rm -rf /home/agent /etc/nixos && echo deleted'
[[ -s $folder/key && -s $repo/flake.nix ]]
t3os ps | grep "t3os ssh $name"
! t3os vm --flake "path:$repo#example" "$name" || exit 1

t3os stop "$name"
[[ ! -e $folder ]]
echo "== a copy that does not build leaves nothing behind"
! t3os vm --flake "path:$repo#nothing" "$name" 2>/dev/null || exit 1
[[ ! -e $folder ]]
echo "all passed"
