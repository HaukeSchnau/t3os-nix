#!/usr/bin/env bash
# Which disk the stick takes, and when it asks or stops: stick-disk.sh lib/stick-install.sh
# The disks are real files, and only the list of disks is made up: NAME SIZE-IN-GB ROTA TRAN.
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# The functions of the script, with the files in the place of /dev.
functions=$(sed -n '/^\(say\|describe\)() {.*}$/p; /^\(stop\|is_blank\|pick_disk\|write_hardware\)() {$/,/^}$/p' "$1" |
  sed "s|/dev/\(\\\$[1d]\)|$work/\1|g; s|/sys/block/|$work/sys/|g")
src=$work/src
mkdir "$src" "$work/sys"

# shellcheck disable=SC2329 # the functions of the script call this
lsblk() {
  local disk=${*: -1}
  disk=${disk##*/}
  case "$1 $2" in
    "-dbnro NAME,TYPE,SIZE,ROTA,TRAN") [[ -z ${no_list:-} ]] && awk '{ print $1, "disk", $2 * 1e9, $3, $4 }' <<<"$table" ;;
    "-dbnro SIZE") stat -c %s "$work/$disk" ;;
    "-nro NAME") echo "$disk${parts:+ $parts}" | tr " " "\n" ;;
    *) echo "($*)" ;;
  esac
}

failed=0
t() { # NAME EXPECTED-TEXT [ANSWER]
  local out
  # shellcheck disable=SC2034,SC2154 # the functions of the script use and set them
  out=$(stick=usb name=office && eval "$functions" && pick_disk <<<"${3:-}" 2>&1 && echo "takes $disk") || true
  out=$(sed 's/\x1b\[[0-9;]*m//g; /^$/d' <<<"$out")
  if [[ $out == *"$2"* ]]; then echo "ok    $1"; else
    failed=1
    printf 'WRONG %s\n%s\n' "$1" "$out"
  fi
}
file() { truncate -s 0 "$work/$1" && truncate -s 80G "$work/$1"; }
write() { printf 'some data' | dd of="$work/$1" bs=1 seek="$2" conv=notrunc status=none; }
for disk in sda sdb nvme0n1; do file "$disk"; done

for disk in sda sdb nvme0n1; do mkdir "$work/sys/$disk" && echo 7 >"$work/sys/$disk/diskseq"; done

usb='usb 16 0 usb'
table="$usb
sda 80 0 sata"
t "one disk: asks, and takes it after ERASE" "takes sda" ERASE
t "one disk: anything else is a no" "Nothing was deleted" yes
t "one disk: no keyboard is a no" "cannot read the keyboard"
no_list=1 t "a list of disks that fails" "cannot list the disks" ERASE

table="$usb
sda 80 0 sata
sdb 4000 1 sata
nvme0n1 500 0 nvme"
t "the largest SSD, not the largest disk, if the others are blank" "takes nvme0n1" ERASE
write sda 65536
t "data at the beginning of another disk" "something on another disk" ERASE
file sda
write sda $((80 * 1024 ** 3 - 4096))
t "data at the end of another disk, such as a RAID of Intel" "something on another disk" ERASE
file sda
parts=sda1 t "a partition on another disk" "something on another disk" ERASE
rm "$work/sda"
t "another disk that it cannot read" "something on another disk" ERASE
file sda
write nvme0n1 0
t "data on the disk that it takes" "takes nvme0n1" ERASE
write sdb 0
table="$usb
sda 80 0 sata
sdb 80 1 usb"
t "data on another USB drive" "something on another disk" ERASE
echo "$work/sdb" >"$src/disk"
t "a disk from the configuration that is not there" "has no disk" ERASE
: >"$src/disk"
table="$usb
sda 32 0 sata
fd0 0.000004 1 "
t "a disk that is too small" "no internal disk of 64 GB" ERASE

# shellcheck disable=SC2034,SC2329 # write_hardware uses and calls these
hardware() { # NAME ROOM YES-OR-NO
  local out
  out=$(
    nixos-generate-config() { printf '{\n}\n'; }
    disk_id() { echo /dev/disk/by-id/test; }
    stat() { if [[ $1 != -f ]]; then command stat "$@"; else [[ -n $room ]] && echo "$room"; fi; }
    room=$2 disk=sda name=office config=$work/config
    mkdir -p "$config/machines/office"
    eval "$functions" && write_hardware
    grep -q "canTouchEfiVariables = lib.mkForce false" "$config/machines/office/hardware.nix" && echo no || echo yes
  )
  if [[ $out == "$3" ]]; then echo "ok    $1"; else
    failed=1
    printf 'WRONG %s\n%s\n' "$1" "$out"
  fi
}
hardware "firmware with room gets a boot entry" "262144 90000" yes
hardware "firmware without room gets none" "262144 4095" no
hardware "firmware that does not say how much is free gets a boot entry" "0 0" yes
hardware "a PC with BIOS" "" yes
exit "$failed"
