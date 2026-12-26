#!/usr/bin/env bash
# What happens to /etc/nixos when the owner sends a new configuration, with a stand-in for nixos-rebuild.
set -euo pipefail
script=$1 fleet=$2
cd "$(mktemp -d)"
export ETC_NIXOS=$PWD/etc/nixos SENT=$PWD/sent PATH=$PWD/bin:$PATH
mkdir -p bin etc/nixos # NixOS makes an empty /etc/nixos at the first start
# shellcheck disable=SC2016 # for the stand-in to expand
printf '#!%s\necho "$@" >>%q/rebuilds\ncat >/dev/null\n[ ! -e %q/during ] || echo "changed during the update" >"$ETC_NIXOS/shared.nix"\n[ ! -e %q/broken ]\n' "$BASH" "$PWD" "$PWD" "$PWD" >bin/nixos-rebuild
printf '#!%s\necho office\n' "$BASH" >bin/uname
chmod +x bin/*

folder() { # folder NAME SHARED LOCK
  mkdir "$1"
  echo "$2" >"$1/shared.nix"
  echo "$3" >"$1/flake.lock"
}
send() { bash -s -- office "$PWD/$1" "${@:2}" <"$script" >out 2>&1; }
is() { [[ $(cat "$1") == "$2" ]] || { echo "FAILED: $1 is '$(cat "$1")', not '$2'"; cat out; exit 1; }; }
rebuilds() { wc -l <rebuilds; }

echo "the folder of another machine: nothing happens"
folder other "other" "lock 0"
status=0
bash -s -- hetzner "$PWD/other" <"$script" >out 2>&1 || status=$?
[[ $status == 4 && ! -e rebuilds ]] || { echo "FAILED: exit $status"; cat out; exit 1; }

echo "a new machine gets the folder"
folder one "first" "lock 1"
send one
is etc/nixos/shared.nix first
is rebuilds "switch --flake path:$PWD/one#office"

echo "the daily update changed the lock file, which is no reason to stop"
echo "lock 2, from the machine" >etc/nixos/flake.lock
folder two "second" "lock 3"
send two
is etc/nixos/shared.nix second
is etc/nixos/flake.lock "lock 3"

echo "an agent changed the configuration: nothing happens, and the change is shown"
echo "second, and what the agent added" >etc/nixos/shared.nix
folder three "third" "lock 4"
before=$(rebuilds)
status=0
send three || status=$?
[[ $status == 3 ]] || { echo "FAILED: exit $status, not 3"; exit 1; }
is etc/nixos/shared.nix "second, and what the agent added"
[[ $(rebuilds) == "$before" ]]
grep -q '^+second, and what the agent added' out

echo "--force overwrites it and keeps the old folder"
send three --force
is etc/nixos/shared.nix third
is etc/nixos.old/shared.nix "second, and what the agent added"

echo "a configuration that fails to build does not become the one of the daily update"
touch broken
folder four "fourth" "lock 5"
if send four; then
  echo "FAILED: it reported success"
  exit 1
fi
is etc/nixos/shared.nix third
rm broken
send four
is etc/nixos/shared.nix fourth

echo "an agent changes the configuration while the machine builds: the change stays"
touch during
folder five "fifth" "lock 6"
status=0
send five || status=$?
[[ $status == 3 ]] || { echo "FAILED: exit $status, not 3"; exit 1; }
is etc/nixos/shared.nix "changed during the update"

echo "the connection drops while the folder is sent: the machine does not switch"
mkdir -p repo/machines
touch repo/flake.nix
printf '#!%s\ncase "$*" in *mktemp*) echo /tmp/x ;; *tar*) cat >/dev/null; exit 255 ;; *) echo "$*" >>%q/after ;; esac\n' \
  "$BASH" "$PWD" >bin/ssh
chmod +x bin/ssh
export name=office APPLY=$script
# shellcheck source=/dev/null # `apply` runs in a condition, as in update.sh
if (cd repo && . "$fleet" && { if apply agent@office; then exit 0; else exit 1; fi; }) >out 2>&1; then
  echo "FAILED: it reported success"
  exit 1
fi
[[ ! -e after ]] || { echo "FAILED: it went on with $(cat after)"; exit 1; }
echo "all passed"
