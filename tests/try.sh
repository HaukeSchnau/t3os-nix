#!/usr/bin/env bash
# Starts the machine of `nix run .#try` twice, from files that nobody has published yet. Needs KVM or a Mac.
# usage: tests/try.sh FOLDER, which `nix build .#try-image` made
# shellcheck disable=SC2016 # the machine expands what is in single quotes
set -euo pipefail
files=$(realpath "$1")
cd "$(dirname "$0")/.."
XDG_CACHE_HOME=$(mktemp -d "${TMPDIR:-/tmp}/with space.XXXX")
export XDG_CACHE_HOME T3OS_TRY_FILES=file://$files
folder=$XDG_CACHE_HOME/t3os-nix-try log=$XDG_CACHE_HOME/log
command=$(nix build .#try --no-link --print-out-paths)/bin/try

fail() { echo "FAILED: $1"; tail -n 20 "$log" "$folder/console.log"; exit 1; }
# With the command that the user gets.
in_machine() { eval "$(sed -n 's/^ *Terminal *//p' "$log") \"\$@\""; }
cleanup() {
  kill -INT -- "-$try" 2>/dev/null || true
  for _ in {1..90}; do kill -0 "$try" 2>/dev/null || break; sleep 1; done
  kill -KILL -- "-$try" 2>/dev/null || true
  # It has a process group of its own. QEMU removes this file when it ends.
  [[ ! -e $folder/qemu.pid ]] || kill -KILL "$(<"$folder/qemu.pid")" || true
  rm -rf "$XDG_CACHE_HOME"
}
start() {
  SECONDS=0
  # Its own process group, to press Ctrl+C there.
  set -m
  "$command" >"$log" 2>&1 </dev/null &
  try=$!
  set +m
  trap cleanup EXIT
  until grep -q "T3OS runs" "$log"; do
    kill -0 "$try" 2>/dev/null || fail "it ended"
    [[ $SECONDS -lt 900 ]] || fail "it does not get ready"
    sleep 1
  done
  echo "== ready after $SECONDS seconds"
  sed "s/token=.*/token=.../; s/Password: .*/Password: .../" "$log"
}
stop() {
  kill -INT -- "-$try"
  SECONDS=0
  while kill -0 "$try" 2>/dev/null; do
    [[ $SECONDS -lt 60 ]] || fail "Ctrl+C does not end it"
    sleep 1
  done
  grep -q "Power down" "$folder/console.log" || fail "the machine did not shut down properly"
  echo "== off after $SECONDS seconds"
}

start
link=$(grep -o 'http[^ ]*pair#token=[^ ]\+' "$log") || fail "there is no link with a token"
# What the page behind the link does.
curl -fsS -o /dev/null -H "content-type: application/json" -d "{\"credential\":\"${link#*token=}\"}" \
  "${link%/pair*}/api/auth/browser-session" || fail "the link does not pair"
[[ $(timeout 5 bash -c 'exec 3<>/dev/tcp/127.0.0.1/15999; head -c 3 <&3') == RFB ]] || fail "no screen at port 15999"
[[ $(in_machine 'cat ~/.config/t3os/vnc-password') == "$(sed -n 's/.*Password: //p' "$log")" ]] || fail "wrong password"
{ "$command" 2>&1 || true; } | grep "It runs already" || fail "it starts twice"
in_machine '
  set -e
  failed=$(systemctl --failed --plain --no-legend && systemctl --user --failed --plain --no-legend)
  [[ -z $failed ]] || { echo "$failed"; exit 1; }
  # The image is read-only. Nix has to know what is in it, and has to put new things beside it.
  nix-store --query --requisites /run/current-system >/dev/null
  echo hello >hello
  nix-store --add hello >stored
  claude --version && codex --version
' || fail "the machine is not complete"
in_machine t3os-doctor || fail "the doctor found something"
stop

start
in_machine 'cmp hello "$(cat stored)" && nix-store --query --hash "$(cat stored)"' || fail "it forgot what I did"
stop
echo "PASSED"
