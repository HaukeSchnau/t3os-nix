#!/run/current-system/sw/bin/bash
# Installs a machine on the PC that started from the stick. stick.sh puts this file on the official NixOS
# image and adds a kernel option, so systemd runs it as root. All it needs is in /iso/t3os.
set -euo pipefail
shopt -s nullglob
export PATH=/run/wrappers/bin:/run/current-system/sw/bin
src=/iso/t3os
name=$(<$src/name)
log=/run/t3os-install.log
config=/root/t3os-config

exec </dev/tty1 > >(tee -a "$log" >/dev/tty1) 2>&1

say() { printf '\n\033[1;35m== %s\033[0m\n' "$*"; }
stop() {
  printf '\n\033[1;33m%s\033[0m\n' "$@"
  exit 1
}
on_exit() {
  local status=$?
  [[ $status != 0 ]] || return
  say "$name is not installed."
  echo "Show your agent a photo of this screen. The agent can also look at this PC itself:"
  ip -4 -br address show scope global | awk '{ sub("/.*", "", $3); print "  ssh root@" $3 }'
  echo "The log is in $log. To try again, restart the PC with Ctrl+Alt+Del."
}
trap on_exit EXIT

# This screen belongs to the script. Alt+F2 still has a shell.
systemctl mask --runtime --now getty@tty1.service autovt@tty1.service
chvt 1
dmesg -n 1
kill -s RTMIN+21 1 # systemd stops printing what it starts
printf '\033[H\033[2J' # `clear` needs TERM, which a service does not have

describe() { echo "/dev/$1 ($(lsblk -dno SIZE,MODEL "/dev/$1" | awk '{ $1 = $1; print }'))"; }

# /iso can be a partition of the stick, or a device on top of it.
stick=$(readlink -f "/sys/dev/block/$(findmnt -no MAJ:MIN /iso | tr -d ' ')")
while slaves=("$stick"/slaves/*) && [[ ${#slaves[@]} -gt 0 ]]; do stick=$(readlink -f "${slaves[0]}"); done
[[ ! -e $stick/partition ]] || stick=$(dirname "$stick")
stick=$(basename "$stick")
[[ -e /sys/block/$stick ]] || stop "This cannot find the stick that it runs from, so it cannot be sure to leave it alone."

# The ID gets on the disk as the last step, so a disk that has it is finished.
is_installed() {
  local part found=1
  while read -r part; do
    mount -o ro,norecovery "/dev/$part" /mnt 2>/dev/null || continue
    if cmp -s $src/install-id /mnt/etc/t3os-secrets/install-id; then found=0; fi
    umount /mnt
  done < <(lsblk -nro NAME,PARTLABEL | awk '$2 == "disk-main-root" { print $1 }')
  return $found
}

# The programs on the stick are gone when somebody pulls it out, so this uses only Bash.
restart_without_stick() {
  say "$name is installed. Pull out the stick. Then this PC restarts."
  exec {never}<> <(:)
  sync
  while [[ -e /sys/block/$stick ]]; do read -rt 1 -u "$never" || true; done
  echo b >/proc/sysrq-trigger
}

# No partitions, and only zeros at the beginning and at the end, where file systems, RAID and LVM have their
# signatures. In doubt, a disk is not blank.
is_blank() {
  local size names
  size=$(lsblk -dbnro SIZE "/dev/$1") && names=$(lsblk -nro NAME "/dev/$1") && [[ $names == "$1" ]] &&
    cmp -s -n 16777216 "/dev/$1" /dev/zero &&
    cmp -s -n 16777216 -i "$((size - 16777216)):0" "/dev/$1" /dev/zero
}

pick_disk() {
  local disks others other used=() device answer
  # Under 100 MB, it is a floppy drive or an empty card reader.
  disks=$(lsblk -dbnro NAME,TYPE,SIZE,ROTA,TRAN) || stop "This cannot list the disks of this PC."
  disks=$(awk -v stick="$stick" '$2 == "disk" && $1 != stick && $1 !~ /^zram/ && $3 >= 1e8' <<<"$disks")
  if [[ -s $src/disk ]]; then
    device=$(<$src/disk)
    [[ -b $device ]] || stop "This PC has no disk $device. Its disks:" "$(ls -l /dev/disk/by-id)"
    disk=$(basename "$(readlink -f "$device")")
  else
    # The largest SSD, or else the largest disk. No USB drives and no SD cards.
    disk=$(while read -r disk _ size rota tran; do
      [[ $tran != usb && $size -ge 64000000000 && $(cat "/sys/block/$disk/device/type" 2>/dev/null) != SD ]] || continue
      echo "$rota $size $disk"
    done <<<"$disks" | sort -k1,1n -k2,2nr | awk 'NR == 1 { print $3 }')
    [[ -n $disk ]] || stop "This PC has no internal disk of 64 GB or more that this can use." \
      "If it has one, set the storage mode to AHCI in the firmware setup, not RAID or RST."
  fi
  [[ $disk != "$stick" ]] || stop "The configuration says to install on the stick itself."

  # Another disk can belong to a RAID, LVM or ZFS group with this one, and then both lose their data. Or it has
  # an older t3os-nix with the same names for its partitions.
  mapfile -t others < <(awk -v disk="$disk" '$1 != disk { print $1 }' <<<"$disks")
  for other in "${others[@]}"; do
    is_blank "$other" || used+=("$(describe "$other")")
  done
  [[ ${#used[@]} == 0 ]] || stop "$name would go on $(describe "$disk"). But there is something on another disk:" \
    "${used[@]}" "Turn this PC off, disconnect every disk that you want to keep, and start again."

  sequence=$(cat "/sys/block/$disk/diskseq")
  say "$name goes on the disk $(describe "$disk")"
  lsblk -o NAME,SIZE,FSTYPE,LABEL,PARTLABEL "/dev/$disk"
  printf '\nThis deletes everything on this disk. To go on, type ERASE and press Enter.\nTo stop, turn this PC off.\n\n> '
  while read -r answer || stop "Nothing was deleted, because this cannot read the keyboard."; do
    [[ $answer != ERASE ]] || break
    printf 'Nothing was deleted. Type ERASE, or turn this PC off.\n> '
  done
}

# A name that always means this disk. The first letters are the kind of name: a readable one comes first.
disk_id() {
  local link
  for link in /dev/disk/by-id/{nvme-[!en],ata-,mmc-,scsi-S,virtio-,nvme-,scsi-,wwn-}*; do
    [[ $(readlink -f "$link") != "/dev/$disk" ]] || { echo "$link"; return; }
  done
  echo "/dev/$disk"
}

write_hardware() {
  local file=$config/machines/$name/hardware.nix size device total free
  if [[ -s $src/disk ]]; then device=$(<$src/disk); else device=$(disk_id); fi
  size=$(lsblk -dbnro SIZE "/dev/$disk")
  {
    nixos-generate-config --show-hardware-config --no-filesystems | sed '$d'
    echo
    echo "  t3os.disk.device = lib.mkOverride 1400 \"$device\"; # stick.sh knows from 1400 that nobody chose it"
    echo "  t3os.disk.firmware = lib.mkForce \"$([[ -d /sys/firmware/efi ]] && echo uefi || echo bios)\";"
    # Without room for a boot entry in the firmware, the install would stop, and by then the disk is erased. The
    # PC also starts without one. Firmware that does not say how much is free has a total of 0.
    read -r total free < <(stat -f -c '%b %a' /sys/firmware/efi/efivars 2>/dev/null) || true
    if [[ ${total:-0} -gt 0 && $free -lt 4096 ]]; then
      echo "  boot.loader.efi.canTouchEfiVariables = lib.mkForce false; # this PC has no room for a boot entry"
    fi
    if [[ $size -lt 100000000000 ]]; then
      echo '  t3os.disk.swapSize = lib.mkForce "12G";'
      echo '  t3os.disk.t3Size = lib.mkForce "8G";'
    fi
    echo "}"
  } >"$file.new"
  mv "$file.new" "$file"
}

wait_for_internet() {
  local try
  for ((try = 1; ; try++)); do
    ! curl -fsS -m 10 -o /dev/null https://cache.nixos.org/nix-cache-info 2>/dev/null || return 0
    ((try % 6)) || echo "Still no internet. Check the cable, or the name and the password of the Wi-Fi."
    sleep 3
  done
}

say "This stick installs $name"
install -D -m 600 $src/authorized_keys /root/.ssh/authorized_keys
for profile in "$src"/network/*; do install -D -m 600 -t /etc/NetworkManager/system-connections "$profile"; done
rfkill unblock wlan || true
systemctl start multi-user.target
udevadm settle -t 30 || true

! is_installed || restart_without_stick

pick_disk
mkdir -p "$config"
tar -xf $src/config.tar -C "$config" --no-same-owner
write_hardware

say "Waiting for the internet"
wait_for_internet

export NIX_CONFIG="extra-experimental-features = nix-command flakes
extra-substituters = https://cache.numtide.com
extra-trusted-public-keys = niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="

say "Preparing the disk"
prepare=$(nix build --no-link --print-out-paths "path:$config#nixosConfigurations.$name.config.system.build.diskoScript")
# The last moment before the disk is erased.
targets=$(nix eval --raw "path:$config#nixosConfigurations.$name.config.disko.devices.disk" \
  --apply 'disks: builtins.concatStringsSep "\n" (map (disk: disk.device) (builtins.attrValues disks))')
[[ $(readlink -f "$targets") == "/dev/$disk" ]] ||
  stop "The configuration of $name would erase other disks than /dev/$disk:" "$targets"
[[ $(cat "/sys/block/$disk/diskseq") == "$sequence" ]] || stop "Somebody changed the disks. Start again."
"$prepare"

say "Downloading and installing. This takes 10 to 40 minutes, depending on your internet."
nixos-install --root /mnt --no-root-passwd --no-channel-copy --flake "path:$config#$name"

mkdir -p /mnt/etc/nixos /mnt/var/lib/t3os/sent
cp -rT "$config" /mnt/etc/nixos
cp -rT "$config" /mnt/var/lib/t3os/sent # for apply.sh
install -d -m 700 /mnt/etc/t3os-secrets
(umask 077 && tar -xf $src/secrets.tar -C /mnt/etc/t3os-secrets --no-same-owner --no-same-permissions)
sync
install -m 600 $src/install-id /mnt/etc/t3os-secrets/install-id
umount -R /mnt

say "$name is installed. This PC restarts now. You can pull out the stick."
systemctl reboot
