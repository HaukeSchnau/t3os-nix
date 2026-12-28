# shellcheck shell=bash
usage="usage: nix run .#stick -- MACHINE [DISK]
       nix run .#stick -- MACHINE --wait

Makes a USB stick that installs a machine from machines/MACHINE by itself, and waits until it is ready.
DISK is the stick, such as disk4 on a Mac or sdb on Linux. Everything on it gets erased. Without DISK,
this only makes the file for the stick. With --wait, it only waits.
Files in ~/.config/t3os-nix/MACHINE/ end up in /etc/t3os-secrets on the machine. They are on the stick too."
[[ $# -ge 1 && $# -le 3 && $1 != -* ]] || { echo "$usage" >&2; exit 1; }
# shellcheck source=/dev/null
. "$FLEET"
name=$1 disk=${2:-}
[[ -d machines/$name ]] || { echo "There is no machines/$name. Copy the folder of another machine." >&2; exit 1; }
secrets=${XDG_CONFIG_HOME:-$HOME/.config}/t3os-nix/$name
folder=${XDG_CACHE_HOME:-$HOME/.cache}/t3os-nix/$name
umask 077
mkdir -p "$secrets" "$folder"

wait_for_machine() {
  [[ -s $secrets/install-id ]] || { echo "Make the stick first: nix run .#stick -- $name" >&2; exit 1; }
  echo "Put the stick into the PC and start it. This waits until $name is ready, for up to 3 hours.
If you stop it: nix run .#stick -- $name --wait"
  find_machine "$(<"$secrets/install-id")" 180 "$(address)"
  # Only the machine knows its hardware. Once, because this file can have changes after that.
  if [[ -e $folder/hardware.nix ]]; then
    # shellcheck disable=SC2154 # find_machine sets it
    remote "$target" "cat /etc/nixos/machines/$name/hardware.nix" >"$folder/hardware.new"
    local mine=machines/$name/hardware.nix old
    if ! cmp -s "$HARDWARE" "$mine" && ! cmp -s "$folder/hardware.new" "$mine"; then
      old=$mine.old
      while [[ -e $old ]]; do old+=.old; done
      cp "$mine" "$old"
      echo "The PC found its own hardware. Your $mine is in $old now."
    fi
    cp "$folder/hardware.new" "$mine"
    rm "$folder/hardware.nix"
  fi
  finish
}
[[ $disk != --wait ]] || { wait_for_machine; exit; }

nix flake lock
work=$(cd "$(mktemp -d)" && pwd -P) # Nix wants no links in a path, and macOS has them
trap 'rm -rf "$work"' EXIT
# Everything below uses this copy, because somebody can edit the folder in the meantime.
mkdir "$work/config"
pack | tar -xf - -C "$work/config"
# shellcheck disable=SC2016 # Nix expands these
machine=$(nix eval --json "path:$work/config#nixosConfigurations.$name" --apply 'm: {
  inherit (m.config.networking.networkmanager.ensureProfiles) profiles;
  environmentFiles = map toString m.config.networking.networkmanager.ensureProfiles.environmentFiles;
  inherit (m.config.users.users.${m.config.t3os.user}.openssh.authorizedKeys) keys;
  # 1400 is what an earlier stick picked.
  disk = let disk = m.options.t3os.disk.device; in if disk.isDefined && disk.highestPrio != 1400 then disk.value else "";
  system = m.pkgs.stdenv.hostPlatform.system;
}')
get() { jq -r "$@" <<<"$machine"; }
[[ $(get '.keys | length') -gt 0 ]] ||
  { echo "Nobody could log in to $name. Put your public SSH key into shared.nix first." >&2; exit 1; }

# The official image, so there is none to build or to trust. Its kernel only has to start the install.
release=nixos-26.11.3765.6aa7b2cef3e5
case $(get .system) in
  x86_64-linux) hash=sha256-X08dAQfA2BZrHwvQqyjRE8LWBEaxlohBJfi/GpZoUDs= ;;
  aarch64-linux) hash=sha256-SgFtQuux7ZMPMOsVqcojoIfZyNE0m7pMmSDW86l3xS4= ;;
esac
echo "Downloading the NixOS image (1.7 GB, only once)"
official=$(nix store prefetch-file --json --expected-hash "$hash" \
  "https://releases.nixos.org/nixos/26.11/$release/nixos-minimal-${release#nixos-}-$(get .system).iso" | jq -r .storePath)

payload=$work/payload
mkdir -p "$payload/network"
install -m 755 "$STICK_INSTALL" "$payload/install"
echo "$name" >"$payload/name"
get '.keys[]' >"$payload/authorized_keys"
get '.disk | select(. != "")' >"$payload/disk"
tar -C "$secrets" --exclude=./install-id -cf "$payload/secrets.tar" .
od -An -N16 -tx1 /dev/urandom | tr -d ' \n' >"$payload/install-id"
pack "$work/config" >"$payload/config.tar"

# The stick needs the same network as the machine. NixOS fills these profiles in from the same files.
variables=()
while read -r file; do
  file=$secrets/${file#/etc/t3os-secrets/}
  [[ -f $file ]] || { echo "The configuration of $name needs the file $file" >&2; exit 1; }
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] || continue
    key=${BASH_REMATCH[1]} value=${BASH_REMATCH[2]}
    [[ ! $value =~ ^\"(.*)\"$ && ! $value =~ ^\'(.*)\'$ ]] || value=${BASH_REMATCH[1]}
    variables+=("$key=$value")
  done <"$file"
done < <(get '.environmentFiles[]')
while IFS= read -r id; do
  # shellcheck disable=SC2016 # jq expands these
  get --arg id "$id" '.profiles[$id] | to_entries[] | "[\(.key)]", (.value | to_entries[] | "\(.key)=\(.value)")' |
    (
      [[ ${#variables[@]} == 0 ]] || export "${variables[@]}"
      envsubst -no-unset
    ) >"$payload/network/$id.nmconnection"
done < <(get '.profiles | keys[]')

# systemd.run alone does nothing on NixOS, which has its own default target.
option='systemd.unit=kernel-command-line.target systemd.run=/iso/t3os/install systemd.run_success_action=none systemd.run_failure_action=none'
# With UEFI, there are two copies of the boot menu, and it depends on the PC which one it takes: a normal
# file, and one in a small FAT image. BIOS has its own.
changes=(-map "$payload" /t3os -map "$work/efi.img" /boot/efi.img -map "$work/grub.cfg" /EFI/BOOT/grub.cfg)
xorriso -osirrox on -indev "$official" -extract /boot/efi.img "$work/efi.img" 2>/dev/null
chmod u+w "$work/efi.img"
mcopy -n -i "$work/efi.img" ::/EFI/BOOT/grub.cfg "$work/grub.cfg"
add_option() {
  sed "s|init=/nix/store/[^ ]*/init|& $option|" "$1" >"$1.new"
  grep -q "$option" "$1.new" || { echo "The boot menu of the NixOS image looks different than expected." >&2; exit 1; }
  mv "$1.new" "$1"
}
add_option "$work/grub.cfg"
mcopy -o -i "$work/efi.img" "$work/grub.cfg" ::/EFI/BOOT/grub.cfg
if xorriso -osirrox on -indev "$official" -extract /isolinux/isolinux.cfg "$work/isolinux.cfg" 2>/dev/null; then
  chmod u+w "$work/isolinux.cfg"
  add_option "$work/isolinux.cfg"
  changes+=(-map "$work/isolinux.cfg" /isolinux/isolinux.cfg)
fi
rm -f "$folder/stick.iso"
xorriso -indev "$official" -outdev "$folder/stick.iso" -boot_image any replay "${changes[@]}" 2>"$work/log" ||
  { cat "$work/log" >&2; exit 1; }

# From here on, --wait means this stick and not the one before it.
this_stick() {
  cp "$payload/install-id" "$secrets/install-id"
  cp "$work/config/machines/$name/hardware.nix" "$folder/hardware.nix"
}
if [[ -z $disk ]]; then
  this_stick
  echo "The file for the stick is $folder/stick.iso
It has the secrets of $name in it. To write it to a USB stick: nix run .#stick -- $name DISK"
  exit
fi
# T3OS's own script. It refuses everything that is not a USB disk, and it checks what it wrote.
rm -f "$folder/flash.sh"
cp "$FLASH" "$folder/flash.sh"
T3OS_MACHINE=$name ISO=$folder/stick.iso bash "$folder/flash.sh" "${disk#/dev/}" "${@:3}"
rm -f "$folder/stick.iso"
this_stick
wait_for_machine
