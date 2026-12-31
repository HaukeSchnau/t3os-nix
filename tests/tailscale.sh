#!/usr/bin/env bash
# Tailscale for the test machine, which has no internet. The machine has another name there, and its forwards
# are the lines of a file: PORT TARGET.
set -euo pipefail
file=$HOME/forwards
case "$*" in
  "status --json --peers=false") echo '{"BackendState": "'"${STATE:-Running}"'", "Self": {"DNSName": "box-1.example.ts.net."}}' ;;
  "serve status --json") jq -Rn '{TCP: ([inputs | split(" ") | {(.[0]): {TCPForward: .[1]}}] | add)}' "$file" ;;
  "serve --bg --tcp "*) sed -i "/^$4 /d" "$file" && echo "$4 ${5#tcp://}" >>"$file" ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
