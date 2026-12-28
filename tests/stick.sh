#!/usr/bin/env bash
# Makes a stick from the template, starts an empty virtual PC from it, and waits until the machine is ready.
# It needs KVM and the internet, so it is not one of the checks of the flake: tests/stick.sh [uefi|bios] [nvme|sata]
set -euo pipefail
firmware=${1:-uefi} disk=${2:-nvme}
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/t3os-stick.XXXXXX")
port=$((20000 + RANDOM % 10000))
tool() { nix build --no-link --print-out-paths --inputs-from "$repo" "nixpkgs#$1"; }
PATH=$(tool qemu_kvm.out)/bin:$(tool socat.out)/bin:$PATH

pc=
trap '[[ -z $pc ]] || { screenshot end; kill "$pc"; }; rm -rf "$work"' EXIT
monitor() { echo "$1" | socat - "UNIX-CONNECT:$work/monitor" >/dev/null; }
screens=${SCREENS:-$work}
screenshot() { monitor "screendump $screens/$1.ppm" && sleep 1; }

ssh-keygen -q -t ed25519 -N '' -f "$work/key"
export XDG_CONFIG_HOME=$work/config XDG_CACHE_HOME=$work/cache NIX_SSHOPTS="-p $port -i $work/key -o UserKnownHostsFile=$work/known_hosts"
cp -r --no-preserve=mode "$repo/template" "$work/agents"
# Inside the folder, because the PC needs it too.
mkdir "$work/agents/t3os-nix"
tar -C "$repo" --exclude=.git --exclude=.jj -cf - . | tar -C "$work/agents/t3os-nix" -xf -
cd "$work/agents"
sed -i "s|github:HaukeSchnau/t3os-nix|path:./t3os-nix|" flake.nix
sed -i "s|# \"ssh-ed25519 AAAA.*|\"$(cat "$work/key.pub")\"|" shared.nix
sed -i 's|^  system.stateVersion|  t3os.address = "localhost";\n&|' machines/office/default.nix
mkdir -p "$work/config/t3os-nix/office"
printf 'a secret' >"$work/config/t3os-nix/office/token"
chmod -R a+rX "$work/config"
nix run .#stick -- office
nix run .#stick -- office # again, as after a stick that could not be written

flags=()
if [[ $firmware == uefi ]]; then
  ovmf=$(tool OVMF.fd)/FV
  install -m 600 "$ovmf/OVMF_VARS.fd" "$work/vars.fd"
  flags=(-drive "if=pflash,format=raw,readonly=on,file=$ovmf/OVMF_CODE.fd" -drive "if=pflash,format=raw,file=$work/vars.fd")
fi
case $disk in
  nvme) flags+=(-device "nvme,drive=disk,serial=TEST,bootindex=2") id=nvme-QEMU_NVMe_Ctrl_TEST ;;
  sata) flags+=(-device "ahci,id=ahci" -device "ide-hd,bus=ahci.0,drive=disk,serial=TEST,bootindex=2") id=ata-QEMU_HARDDISK_TEST ;;
esac
truncate -s 80G "$work/disk"
# An old PC has something on its disk.
[[ $disk != sata ]] || printf 'label: gpt\nsize=1G, name=EFI\nname=Windows\n' | sfdisk -q "$work/disk"
# The stick always comes first, as on a PC that prefers USB. The machine must not install itself again.
qemu-system-x86_64 -enable-kvm -cpu host -smp "$(nproc)" -m 6144 -display none -vga std \
  -monitor "unix:$work/monitor,server,nowait" -device qemu-xhci \
  -drive "file=$work/cache/t3os-nix/office/stick.iso,format=raw,if=none,id=stick-file,readonly=on" \
  -device usb-storage,drive=stick-file,id=stick,removable=on,bootindex=1 \
  -drive "file=$work/disk,format=raw,if=none,id=disk,cache=unsafe,discard=unmap" \
  -nic "user,model=virtio,hostfwd=tcp:127.0.0.1:$port-:22" "${flags[@]}" &
pc=$!

# shellcheck disable=SC2086 # several options
stick() { ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5 $NIX_SSHOPTS root@localhost "$@"; }
seen=0
until text=$(stick cat /run/t3os-install.log 2>/dev/null) && [[ $text == *"Pull out the stick. Then"* ]]; do
  kill -0 "$pc"
  if [[ -n $text ]]; then
    ((${#text} >= seen)) || seen=0
    printf '%s' "${text:seen}" | tr '\r' '\n' | grep -vE "^(copying path|  /nix/store)" || true
    seen=${#text}
    [[ $text != *"is not installed."* ]]
    if [[ $text == *"type ERASE and press Enter"* && -z ${typed:-} ]]; then
      screenshot erase
      for key in shift-e shift-r shift-a shift-s shift-e ret; do monitor "sendkey $key" && sleep 0.3; done
      typed=1
    fi
  fi
  ((SECONDS < 600 || seen)) || { echo "The stick did not start its script in 10 minutes" >&2; exit 1; }
  ((SECONDS < 5400)) || { echo "The install did not finish in 90 minutes" >&2; exit 1; }
  sleep 10
done
echo "== The PC started from the stick again and did not install again. Pulling out the stick"
screenshot stick
monitor "device_del stick"

timeout 900 nix run .#stick -- office --wait
grep "/dev/disk/by-id/$id" machines/office/hardware.nix
[[ -n ${typed:-} ]]
# shellcheck disable=SC2086 # several options
ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null $NIX_SSHOPTS agent@localhost '
  cat /etc/nixos/*.nix /etc/nixos/machines/office/*.nix >/dev/null && ! cat /etc/t3os-secrets/token 2>/dev/null && [[ $(sudo stat -c %a /etc/t3os-secrets) == 700 && $(sudo cat /etc/t3os-secrets/token) == "a secret" ]]'
echo "# my own change" >>machines/office/hardware.nix
nix run .#stick -- office --wait
grep -x "# my own change" machines/office/hardware.nix
nix run .#update -- office
echo "all passed ($firmware, $disk, $((SECONDS / 60)) minutes)"
